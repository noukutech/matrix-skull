// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Darwin

func sine(_ angle: Double) -> Double { sin(angle) }

/// Several sheets of rain at different depths, listed from back to front, sized for one view.
/// Now and then a skull and a caption come out of the rain.
struct RainScene {
    struct Layer {
        /// Character size relative to the front layer.
        let scale: Double
        let brightness: Double
        let density: Double
        /// Shifts the columns so that layers do not line up; a fraction of a column.
        let offset: Double
        /// How far the whole sheet is moved to the left and up, in cells.
        fileprivate(set) var shift = (x: 0.0, y: 0.0)
        fileprivate(set) var cellWidth = 0.0
        fileprivate(set) var cellHeight = 0.0
        fileprivate(set) var rain: RainSimulation

        /// Centre of a cell in points, measured from the top left of the view.
        func center(column: Int, row: Int) -> (x: Double, y: Double) {
            ((Double(column) + 0.5 - offset - shift.x) * cellWidth, (Double(row) + 0.5 - shift.y) * cellHeight)
        }
    }

    /// Characters smaller than this are only noise, so the small preview leaves those layers out.
    private static let smallestCell = 6.0
    /// Half-width characters are about half as wide as tall; the rest is space between columns.
    private static let cellAspect = 0.62

    let settings: RainSettings
    private(set) var width = 0.0
    private(set) var height = 0.0
    /// Seconds of the show so far. Pauses do not count.
    private(set) var time = 0.0
    private(set) var palette: Palette
    /// Off by default, because a small preview has too few characters for a skull.
    var showsSkull = false
    private(set) var skull: Skull?
    private(set) var caption: Caption?
    private let glyphCount: Int
    private let skullMap: SkullMap?
    private var fonts: FontPicker
    private let captionShapes: [CaptionShape]
    private var captionFont = 0
    /// Up to which appearance the fonts have been chosen.
    private var fontAppearance = -1
    private var captionSize = 0.0
    private var captionX = 0.0
    private var captionY = 0.0
    private var captionIsFinished = false
    /// Decides the order of the styles and fonts, the places and the cells of the skull. All displays share it.
    private var styleSeed: UInt64
    private var allLayers: [Layer]

    var layers: [Layer] { hidesRain ? [] : allLayers.filter { $0.rain.columns > 0 } }
    private var hidesRain = false

    /// `captionShapes` has one entry for each font of the caption. `seed` is for the rain, which differs between displays.
    init(
        settings: RainSettings, glyphCount: Int, seed: UInt64, styleSeed: UInt64 = 0, skull: SkullMap? = nil,
        captionShapes: [CaptionShape] = [CaptionShape()]
    ) {
        self.settings = settings
        self.glyphCount = glyphCount
        skullMap = skull
        self.styleSeed = styleSeed
        self.captionShapes = captionShapes
        fonts = Self.fontPicker(count: captionShapes.count, styleSeed: styleSeed)
        palette = settings.palette(at: 0)
        allLayers = [(0.46, 0.30, 0.75, 0.6), (0.68, 0.55, 0.65, 0.3), (1.0, 1.0, 0.8, 0.0)].enumerated().map {
            let (scale, brightness, density, offset) = $0.element
            return Layer(
                scale: scale, brightness: brightness, density: density * settings.density, offset: offset,
                rain: RainSimulation(
                    columns: 0, rows: 0, glyphCount: glyphCount,
                    seed: seed &+ UInt64($0.offset) &* 0x9E37_79B9, density: density * settings.density
                )
            )
        }
    }

    mutating func resize(width newWidth: Double, height newHeight: Double) {
        guard newWidth != width || newHeight != height else { return }
        width = newWidth
        height = newHeight
        placeShow()
        let frontCell = max(9, height / 42) * settings.characterSize
        // The sheets may move by one cell.
        let spare = settings.protection == nil ? 0.0 : 1
        for index in allLayers.indices {
            let cellHeight = frontCell * allLayers[index].scale
            let cellWidth = cellHeight * Self.cellAspect
            let isVisible = width > 0 && height > 0 && cellHeight >= Self.smallestCell
            allLayers[index].cellHeight = cellHeight
            allLayers[index].cellWidth = cellWidth
            allLayers[index].rain.resize(
                columns: isVisible ? Int((width / cellWidth + allLayers[index].offset + spare).rounded(.up)) : 0,
                rows: isVisible ? Int((height / cellHeight + spare).rounded(.up)) : 0
            )
        }
    }

    /// Moves everything on by real elapsed time, so the speed is the same at any frame rate.
    /// `showTime` is the time that all displays share.
    mutating func step(by seconds: Double, to showTime: Double? = nil) {
        guard seconds.isFinite, seconds > 0 else { return }
        let elapsed = min(seconds, RainSimulation.maximumStep)
        hidesRain = false
        let earlier = time, known = skull?.appearance
        time = showTime ?? time + min(seconds, 1)
        palette = settings.palette(at: time)
        let (phase, appearance) = settings.skull.phase(at: time)
        if settings.protection != nil {
            let shift = BurnInProtection.rain(time: time)
            for index in allLayers.indices { allLayers[index].shift = shift }
            placeShow()
        }
        prepareSkull(phase: phase, appearance: appearance)
        // The drops of this frame have to know the time if it jumped, or if a late display begins in the middle.
        if time - earlier > RainSimulation.maximumStep || skull?.appearance != known {
            catchUp(phase: phase, from: skull?.appearance == known ? earlier : 0, to: time - elapsed)
            skull?.step(by: 0, phase: phase, time: time)
        }
        rain(by: elapsed, phase: phase)
        skull?.step(by: elapsed, phase: phase, time: time)
        updateCaption(phase: phase)
    }

    /// What the drops did to the skull in the part of this phase that this display missed. Which cells they have hit cannot
    /// be told from the time alone, so let them fall again; otherwise a display that joins late shows an earlier stage.
    private mutating func catchUp(phase: SkullSettings.Phase, from earlier: Double, to end: Double) {
        guard skull?.style == .forceField else { return }
        let seconds: Double
        switch phase {
        case .forming(let now), .dissolving(let now): seconds = now
        case .rain, .held: return
        }
        var moment = max(earlier, time - seconds)
        while moment < end {
            let step = min(1.0 / 30, end - moment)
            moment += step
            let phase = settings.skull.phase(at: moment).phase
            skull?.step(by: 0, phase: phase, time: moment)
            rain(by: step, phase: phase)
        }
    }

    /// Lets the rain fall, faster over a skull that it lights or washes away.
    private mutating func rain(by elapsed: Double, phase: SkullSettings.Phase) {
        // Taken out of the scene while the drops change it, because they belong to the scene as well.
        var skull = self.skull
        self.skull = nil
        for index in allLayers.indices {
            let layer = allLayers[index]
            guard skull?.style == .forceField, let place = skull?.place, let (factor, lights) = hurry(phase) else {
                allLayers[index].rain.step(by: elapsed * settings.speed)
                continue
            }
            let moved = layer.offset + layer.shift.x
            let first = max(0, Int(place.areaX / layer.cellWidth + moved))
            let last = max(first, Int((place.areaX + place.areaWidth) / layer.cellWidth + moved) + 1)
            allLayers[index].rain.step(by: elapsed * settings.speed, hurry: first..<last, factor: factor) { column, rows in
                let left = (Double(column) - moved) * layer.cellWidth, top = (Double(rows.lowerBound) - layer.shift.y) * layer.cellHeight
                skull?.drop(
                    x: left..<left + layer.cellWidth,
                    y: top..<top + Double(rows.count) * layer.cellHeight, lights: lights)
            }
        }
        self.skull = skull
    }

    /// Makes a skull when its time comes and drops it afterwards, so that plain rain costs no memory for it.
    private mutating func prepareSkull(phase: SkullSettings.Phase, appearance: Int) {
        guard phase != .rain, showsSkull, let skullMap else {
            skull = nil
            return
        }
        guard skull?.appearance != appearance else { return }
        skull = Skull(
            appearance: appearance, style: .style(appearance: appearance, seed: styleSeed, of: settings.skull.styles), settings: settings.skull,
            map: skullMap, glyphCount: glyphCount, seed: styleSeed &+ UInt64(appearance + 1) &* 0x2545_F491)
        // The size of the words depends on their font, so choose it before placing the two.
        // One for each appearance, also those that this display has missed, so that all displays have the same.
        while fontAppearance < appearance {
            captionFont = fonts.next()
            fontAppearance += 1
        }
        captionIsFinished = false
        placeShow()
    }

    /// Puts the skull and the caption, seen as one thing, exactly in the middle of the view, or near it to spare the screen.
    private mutating func placeShow() {
        guard let box = skullMap?.silhouette else { return }
        let shape = captionShapes[captionFont % captionShapes.count]
        var place = SkullPlace(width: width, height: height)
        place.areaHeight = min(0.82 * height, 0.92 * width / SkullMap.aspect)
        place.areaWidth = place.areaHeight * SkullMap.aspect
        let captionWidth = max(min(0.62 * width, 1.9 * place.areaWidth), min(0.86 * width, place.areaWidth))
        // Whichever limit is reached first counts: long words are limited by the width, short ones by the height.
        let captionHeight = settings.skull.caption.isEmpty ? 0 : min(0.06 * height, 0.075 * place.areaHeight)
        captionSize = min(captionWidth / max(0.1, shape.advance), captionHeight)
        let gap = 1.1 * captionHeight, skullHeight = (box.bottom - box.top) * place.areaHeight
        let top = (height - skullHeight - gap - shape.height * captionSize) / 2
        var shift = (x: 0.0, y: 0.0)
        if let protection = settings.protection, let skull {
            let range = protection.range * min(width, height)
            let place = BurnInProtection.place(appearance: skull.appearance, seed: styleSeed, time: time)
            shift = (range * place.x, range * place.y)
        }
        captionX = width / 2 + shift.x
        captionY = height - top - shape.height * captionSize / 2 + shift.y
        place.areaX = captionX - (box.left + box.right) / 2 * place.areaWidth
        place.areaY = top - box.top * place.areaHeight + shift.y
        skull?.place = place
        caption?.centerX = captionX
        caption?.centerY = captionY
        caption?.size = captionSize
    }

    private static func fontPicker(count: Int, styleSeed: UInt64) -> FontPicker {
        FontPicker(count: count, seed: styleSeed &+ 0x9E37_79B9_7F4A_7C15)
    }

    /// Back to plain rain in the main colour. The rain itself goes on.
    mutating func restartShow(styleSeed: UInt64) {
        time = 0
        palette = settings.palette(at: 0)
        skull = nil
        caption = nil
        self.styleSeed = styleSeed
        fonts = Self.fontPicker(count: captionShapes.count, styleSeed: styleSeed)
        fontAppearance = -1
    }

    /// For the tests: goes on from a later time without the steps in between.
    mutating func jump(to time: Double) { self.time = max(self.time, time) }

    /// For the test host: the same moment without its caption. The next step brings the caption back.
    mutating func removeCaption() { caption = nil }
    /// The same without the rain.
    mutating func removeRain() { hidesRain = true }

    /// How much faster the drops over the skull fall, and whether they light it or put it out.
    private func hurry(_ phase: SkullSettings.Phase) -> (factor: Double, lights: Bool)? {
        let now: Double, length: Double, lights: Bool
        switch phase {
        case .forming(let seconds): (now, length, lights) = (seconds, settings.skull.forming, true)
        case .dissolving(let seconds): (now, length, lights) = (seconds, settings.skull.dissolving, false)
        case .rain, .held: return nil
        }
        // Speeds up and slows down within half a second instead of jumping.
        let share = min(1, max(0, min(now, length - now) / 0.5))
        return (1 + (settings.skull.rainHurry - 1) * share, lights)
    }

    private mutating func updateCaption(phase: SkullSettings.Phase) {
        guard skull != nil else { return caption = nil }
        let light = settings.protection?.captionLight(
            at: settings.skull.elapsed(in: phase) - settings.skull.forming, decoding: settings.skull.captionDecoding) ?? 1
        caption?.light = light
        // Nothing changes between the last decoded letter and the first that goes.
        var isFinished = false
        if case .held(let now) = phase { isFinished = now > settings.skull.captionDecoding + 0.5 }
        if isFinished, captionIsFinished, caption != nil { return }
        captionIsFinished = isFinished
        caption = Caption(phase: phase, font: captionFont, settings: settings.skull)
        caption?.light = light
        caption?.centerX = captionX
        caption?.centerY = captionY
        caption?.size = captionSize
    }
}
