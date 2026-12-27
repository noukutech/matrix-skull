// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// The colour cycle and the skull show. Run by RainSimulationTests.
import Foundation

@MainActor
enum SkullTests {
    static let settings = RainSettings.standard
    static let map = BundledFiles.read("skull.map", in: URL(fileURLWithPath: "Resources")).flatMap(SkullMap.init(data:))

    static func expect(_ condition: Bool, _ message: String, line: Int = #line) {
        RainSimulationTests.expect(condition, message, line: line)
    }

    /// Eight fonts of different widths, whose ink does not start where the text does.
    static let shapes = (0..<8).map { CaptionShape(advance: 14 + Double($0) * 2, left: 0.1, bottom: -0.2, width: 13.5 + Double($0) * 2, height: 0.9) }

    static func makeScene(
        options: RainOptions? = nil, settings: RainSettings? = nil, width: Double = 1920, height: Double = 1080, seed: UInt64 = 5,
        style: SkullStyle = .forceField, shapes: [CaptionShape] = shapes
    ) -> RainScene {
        // The first skull has the wanted style with this seed.
        let styleSeed = (0..<100).first { SkullStyle.style(appearance: 0, seed: $0) == style }!
        var scene = RainScene(
            settings: settings ?? options?.settings ?? Self.settings, glyphCount: 10, seed: seed, styleSeed: styleSeed, skull: map,
            captionShapes: shapes)
        scene.showsSkull = true
        scene.resize(width: width, height: height)
        return scene
    }

    static func skip(_ scene: inout RainScene, to time: Double) {
        while scene.time < time { scene.step(by: 1.0 / 30) }
    }

    static func run() {
        greenDominates()
        everyColorAppearsAndFadesSlowly()
        phasesFollowTheTimings()
        mapIsComplete()
        mapTurns()
        skullFormsHoldsAndLeaves()
        dropsRevealTheSkull()
        lateDisplaysCatchUp()
        displaysShareTheFont()
        rainIsDimmedOnlyOverTheSkull()
        rainHurriesOnlyWhileForming()
        captionDecodesAndDropsOut()
        fontNeverRepeats()
        styleOrderIsFair()
        everyStyleFormsHoldsAndLeaves()
        stylesDoNotDependOnFrameRate()
        hologramScansAndGlitches()
        swarmFliesInAndFallsDown()
        showIsCentred()
        previewAndMissingMapShowNoSkull()
        resizingKeepsTheShowGoing()
        hiddenSkullIsForgotten()
        slowFramesKeepTheTimings()
        extremeSizesAreSafe()
    }

    static func resizingKeepsTheShowGoing() {
        for style in SkullStyle.allCases {
            for time in [57.0, 80, 91, 94.9] {
                var scene = makeScene(style: style)
                skip(&scene, to: time)
                let before = light(scene), font = scene.caption?.font
                scene.resize(width: 0, height: 0)
                scene.step(by: 0.001)
                scene.resize(width: 1512, height: 982)
                scene.step(by: 0.001)
                let after = light(scene)
                expect(abs(after.cells - before.cells) <= 5 + before.cells / 10,
                       "\(style) at \(time) s: a resize should not change the skull, \(before.cells) became \(after.cells)")
                expect(scene.caption?.font == font, "\(style) at \(time) s: the caption should keep its font")
            }
        }
    }

    static func slowFramesKeepTheTimings() {
        var scene = makeScene()
        for _ in 0..<800 { scene.step(by: 0.25) }
        expect(abs(scene.time - 200) < 0.01 && scene.skull != nil, "200 s at 4 frames per second became \(scene.time) s")
        // The rain itself moves on by no more than 100 ms, so that drops do not jump.
        var long = RainScene(settings: settings, glyphCount: 10, seed: 3), short = long
        long.resize(width: 1920, height: 1080)
        short.resize(width: 1920, height: 1080)
        long.step(by: 0.25)
        short.step(by: 0.1)
        for (one, other) in zip(long.layers, short.layers) {
            expect((0..<one.rain.columns).allSatisfy { one.rain.headRow(column: $0) == other.rain.headRow(column: $0) }
                && one.rain.glyphs == other.rain.glyphs, "a slow frame should move the rain by 100 ms only")
        }
        let before = scene.time
        scene.step(by: 3600)
        expect(scene.time - before <= 1, "waking from sleep should not jump ahead in the show")
    }

    /// What is remembered over a resize belongs to one appearance only.
    static func hiddenSkullIsForgotten() {
        var scene = makeScene()
        skip(&scene, to: 80)
        scene.resize(width: 0, height: 0)
        skip(&scene, to: 125.1)
        scene.resize(width: 1920, height: 1080)
        scene.step(by: 1.0 / 60)
        expect(light(scene).total < 200, "the next skull should start empty, not at \(light(scene).total)")
    }

    static func extremeSizesAreSafe() {
        for (width, height) in [(3840.0, 1.0), (1, 3840), (1, 1), (20_000, 300), (0.5, 0.5)] {
            var scene = makeScene(width: width, height: height)
            skip(&scene, to: 61)
            let place = scene.skull?.place
            expect(place.map { $0.cellHeight > 0 && $0.originX.isFinite } == true, "\(width)x\(height): \(String(describing: place))")
        }
        for (width, height) in [(3440.0, 1440.0), (5120, 1440), (1080, 1920)] {
            var scene = makeScene(width: width, height: height)
            skip(&scene, to: 61)
            expect(scene.skull != nil, "\(width)x\(height) is a usual screen and should show the skull")
        }
    }

    static func greenDominates() {
        let green = settings.colors[0]
        let samples = stride(from: 0.0, to: 3000, by: 0.5).map { settings.palette(at: $0).trail }
        let share = Double(samples.filter { $0 == green }.count) / Double(samples.count)
        expect(abs(share - 0.8) < 0.02, "green should be on for 80% of the time, not \(share)")
        expect(settings.palette(at: 0).trail == green, "the show should start green")
    }

    static func everyColorAppearsAndFadesSlowly() {
        var seen = Set<Int>(), last = settings.palette(at: 0).trail, biggest: Float = 0
        for step in 1...Int(settings.colorPeriod * 3 * 60) {
            let trail = settings.palette(at: Double(step) / 60).trail
            if let index = settings.colors.firstIndex(of: trail) { seen.insert(index) }
            let change = trail - last
            biggest = max(biggest, abs(change.x), abs(change.y), abs(change.z))
            last = trail
        }
        expect(seen == Set(settings.colors.indices), "every colour should appear in full, saw \(seen)")
        expect(biggest < 0.01, "colours should fade, but one frame changed by \(biggest)")
        var single = settings
        single.colors = [settings.colors[0]]
        expect(single.palette(at: 95).trail == settings.colors[0], "a single colour should be allowed")
    }

    static func phasesFollowTheTimings() {
        func name(_ time: Double) -> String {
            let (phase, appearance) = settings.skull.phase(at: time)
            switch phase {
            case .rain: return "rain"
            case .forming: return "forming \(appearance)"
            case .held: return "held \(appearance)"
            case .dissolving: return "dissolving \(appearance)"
            }
        }
        for (time, expected) in [
            (0.0, "rain"), (53.9, "rain"), (54.1, "forming 0"), (59.9, "forming 0"), (60.1, "held 0"), (89.9, "held 0"),
            (90.1, "dissolving 0"), (95.1, "rain"), (124.9, "rain"), (125.1, "forming 1"), (131.1, "held 1"), (161.1, "dissolving 1"),
            (166.1, "rain"), (195.9, "rain"), (196.1, "forming 2"), (202.1, "held 2"), (232.1, "dissolving 2"), (237.1, "rain"),
            // All three have had their turn, so a longer break follows.
            (267.1, "rain"), (296.9, "rain"), (297.1, "forming 3"), (303.1, "held 3"), (368.1, "forming 4"), (439.1, "forming 5"),
            (539.9, "rain"), (540.1, "forming 6"), (54 + 243 * 1000 + 71.1, "forming 3001"),
        ] { expect(name(time) == expected, "at \(time) s expected \(expected), got \(name(time))") }
    }

    static func mapIsComplete() {
        guard let map else { return expect(false, "Resources/skull.map should load") }
        let front = map.view(yaw: 0)
        let lit = Double(front.values.filter { $0 > 0 }.count) / Double(front.values.count)
        expect((0.35...0.6).contains(lit), "the skull should fill about half of its map, not \(lit)")
        expect(front.value(x: 0, y: 0) == 0 && front.value(x: 1, y: 1) == 0, "the corners should be empty")
        // Fractions of the map: forehead, one eye socket, teeth.
        let forehead = front.value(x: 0.4, y: 0.25), socket = front.value(x: 0.36, y: 0.5), teeth = front.value(x: 0.53, y: 0.74)
        expect(forehead > 0.4 && socket < forehead * 0.55 && teeth > socket,
               "sockets should be dark: forehead \(forehead), socket \(socket), teeth \(teeth)")
        expect(front.value(x: -0.5, y: 0.5) == 0 && front.value(x: 2, y: 0.5) == 0, "outside the map is empty")
        expect(SkullMap(data: Data(count: 10)) == nil, "a damaged map should be refused")
    }

    static func mapTurns() {
        guard let map else { return }
        let left = map.view(yaw: -0.5), right = map.view(yaw: 0.5), beyond = map.view(yaw: 9), widest = map.view(yaw: 0.62)
        expect(left.values != right.values, "turning should change the picture")
        expect(beyond.values == widest.values, "a yaw beyond the last map should be clamped")
    }

    /// Lit skull cells and their total brightness.
    static func light(_ scene: RainScene) -> (cells: Int, total: Double) {
        var cells = 0, total = 0.0
        scene.skull.map(SkullPicture.init)?.forEachLitCell { _, _, brightness, _ in
            cells += 1
            total += brightness
        }
        return (cells, total)
    }

    static func skullFormsHoldsAndLeaves() {
        var scene = makeScene()
        skip(&scene, to: 53)
        expect(light(scene).cells == 0, "there should be no skull before its time")
        skip(&scene, to: 55.5)
        let early = light(scene).cells
        skip(&scene, to: 61)
        let held = light(scene)
        expect(early > 0 && early < held.cells * 9 / 10, "the skull should build up: \(early) of \(held.cells)")
        expect(held.cells > 3000, "the held skull should be complete, has \(held.cells)")
        skip(&scene, to: 93)
        expect(light(scene).cells < held.cells * 3 / 4, "the rain should wash the skull away")
        skip(&scene, to: 96)
        expect(light(scene).cells == 0 && scene.caption == nil, "nothing should be left afterwards")
        skip(&scene, to: 134)
        expect(light(scene).cells > 3000, "the skull should come back")
    }

    static func dropsRevealTheSkull() {
        var scene = makeScene()
        skip(&scene, to: 55.5)
        var flashes = 0
        scene.skull.map(SkullPicture.init)?.forEachLitCell { _, _, _, flash in if flash > 0.3 { flashes += 1 } }
        skip(&scene, to: 58.7)  // Just before the cells that no drop has hit are filled in.
        let byDrops = light(scene).cells
        skip(&scene, to: 61)
        expect(byDrops > light(scene).cells * 6 / 10, "drops should reveal most of it, but did \(byDrops)")
        expect(flashes > 20, "newly hit cells should flash")
        var after = 0
        scene.skull.map(SkullPicture.init)?.forEachLitCell { _, _, _, flash in if flash > 0.3 { after += 1 } }
        expect(after == 0, "flashes should be brief")
    }

    /// Held, the skull has some 6000 cells. A display that is connected, or wakes, while the drops are at work shows the same stage as the others.
    static func lateDisplaysCatchUp() {
        for time in [54.5, 57, 58.5, 91, 93] {
            var scene = makeScene(), woken = makeScene(seed: 9), late = makeScene(seed: 7)
            skip(&woken, to: 56)
            skip(&scene, to: time)
            late.step(by: 1.0 / 60, to: scene.time)
            if woken.time < scene.time { woken.step(by: 1.0 / 60, to: scene.time) }
            let cells = light(scene).cells
            expect(late.skull?.place == scene.skull?.place && late.caption?.font == scene.caption?.font, "at \(time) s all displays show the same")
            for (name, other) in [("new", late), ("woken", woken)] where other.time == scene.time {
                expect(abs(light(other).cells - cells) < 900, "at \(time) s a \(name) display has \(light(other).cells) cells, not \(cells)")
            }
        }
    }

    /// The font moves the skull up or down, so displays side by side must not choose for themselves.
    static func displaysShareTheFont() {
        var first = makeScene(seed: 1), second = makeScene(seed: 2), fonts = Set<Int>()
        for appearance in 0..<6 {
            let time = 60 + 243 * Double(appearance / 3) + 71 * Double(appearance % 3)
            var late = makeScene(seed: 3)
            for _ in 0..<2 { first.step(by: 1, to: time); second.step(by: 1, to: time); late.step(by: 1, to: time) }
            fonts.insert(first.caption?.font ?? -1)
            for other in [second, late] {
                expect(first.skull != nil && other.caption?.font == first.caption?.font && other.skull?.place == first.skull?.place
                    && other.skull?.cells.map(\.lit) == first.skull?.cells.map(\.lit), "displays differ at appearance \(appearance)")
            }
        }
        expect(fonts.count > 2 && !fonts.contains(-1), "fonts should still take turns, but were \(fonts)")
    }

    static func rainIsDimmedOnlyOverTheSkull() {
        var scene = makeScene()
        skip(&scene, to: 64)
        guard let skull = scene.skull else { return expect(false, "a held skull was expected") }
        let picture = SkullPicture(skull), place = skull.place
        let inside = picture.rainLight(x: place.areaX + place.areaWidth * 0.45, y: place.areaY + place.areaHeight * 0.25)
        expect(abs(inside - settings.skull.rainOverSkull) < 0.05, "rain over the skull should be dim, is \(inside)")
        expect(picture.rainLight(x: 5, y: 500) == 1, "rain beside the skull should stay bright")
    }

    static func rainHurriesOnlyWhileForming() {
        func rows(_ hurry: Range<Int>?) -> [Int] {
            var rain = RainSimulation(columns: 40, rows: 4000, glyphCount: 10, seed: 3)
            var passed = [Int](repeating: 0, count: 40)
            for _ in 0..<60 {
                rain.step(by: 1.0 / 60, hurry: hurry, factor: 2) { column, rows in passed[column] += rows.count }
            }
            return passed
        }
        let normal = rows(nil), hurried = rows(10..<20)
        for column in 0..<40 where normal[column] > 5 {
            let ratio = Double(hurried[column]) / Double(normal[column])
            let expected = (10..<20).contains(column) ? 2.0 : 1.0
            expect(abs(ratio - expected) < 0.25, "column \(column) should fall \(expected) times as fast, not \(ratio)")
        }
    }

    static func captionDecodesAndDropsOut() {
        var scene = makeScene()
        let text = settings.skull.caption
        skip(&scene, to: 61)
        let early = scene.caption?.slots.map(\.character) ?? []
        expect(early.count == text.count && early != Array(text), "the caption should start scrambled")
        skip(&scene, to: 63)
        expect(scene.caption?.slots.map(\.character) == Array(text), "the caption should be decoded after 2.6 s")
        expect(scene.caption?.slots.allSatisfy { $0.strength == Caption.fullStrength } == true, "and fully lit")
        let steady = scene.caption?.slots
        skip(&scene, to: 88)
        expect(scene.caption?.slots == steady, "a held caption should not change, so it is drawn only once")
        skip(&scene, to: 92)
        let left = scene.caption?.slots.filter { $0.strength > 0 }.count ?? 0
        expect(left > 0 && left < text.count, "letters should drop out one by one, \(left) left")
    }

    static func fontNeverRepeats() {
        for seed in 0..<20 as Range<UInt64> {
            var picker = FontPicker(count: 8, seed: seed), last = -1, seen = Set<Int>()
            for _ in 0..<100 {
                let next = picker.next()
                expect(next != last && (0..<8).contains(next), "font \(next) after \(last)")
                last = next
                seen.insert(next)
            }
            expect(seen.count == 8, "all fonts should be used")
        }
        var single = FontPicker(count: 1, seed: 1)
        expect(single.next() == 0 && single.next() == 0, "a single font should be allowed")
    }

    static func styleOrderIsFair() {
        var starts = Set<SkullStyle>()
        for seed in 0..<200 as Range<UInt64> {
            let order = (0..<30).map { SkullStyle.style(appearance: $0, seed: seed) }
            starts.insert(order[0])
            for round in 0..<10 { expect(Set(order[round * 3..<round * 3 + 3]).count == 3, "seed \(seed): all three in each round, \(order)") }
            expect(zip(order, order.dropFirst()).allSatisfy { $0 != $1 }, "seed \(seed): never the same twice in a row, \(order)")
        }
        expect(starts.count == 3, "any style should be able to come first")
        // Two displays with rain of their own show the same styles, also after a restart.
        var one = RainScene(settings: settings, glyphCount: 10, seed: 1, styleSeed: 9, skull: map, captionShapes: shapes)
        var two = RainScene(settings: settings, glyphCount: 10, seed: 2, styleSeed: 9, skull: map, captionShapes: shapes)
        for _ in 0..<3 {
            for time in [55.0, 126, 197] {
                for scene in [one, two].indices {
                    if scene == 0 { one.showsSkull = true; one.resize(width: 800, height: 600); skip(&one, to: time) }
                    else { two.showsSkull = true; two.resize(width: 1920, height: 1080); skip(&two, to: time) }
                }
                expect(one.skull != nil && one.skull?.style == two.skull?.style, "displays should agree on the style")
            }
            one.restartShow(styleSeed: 11)
            two.restartShow(styleSeed: 11)
        }
    }

    static func everyStyleFormsHoldsAndLeaves() {
        for style in SkullStyle.allCases {
            var scene = makeScene(style: style)
            skip(&scene, to: 54.2)
            expect(scene.skull?.style == style && light(scene).cells < 600, "\(style): should start almost empty, \(light(scene).cells)")
            skip(&scene, to: 57)
            let half = light(scene).cells
            skip(&scene, to: 61)
            let held = light(scene).cells
            expect(half > held / 20 && half < held * 98 / 100, "\(style): should build up, \(half) of \(held) after 3 s")
            expect(held > 3000, "\(style): the held skull should be complete, has \(held)")
            skip(&scene, to: 92.5)
            let leaving = light(scene).cells
            expect(leaving > 0 && leaving < held * 9 / 10, "\(style): should be going, \(leaving) of \(held)")
            skip(&scene, to: 94.95)
            expect(light(scene).cells == 0, "\(style): should be gone at the end, \(light(scene).cells) left")
        }
    }

    static func stylesDoNotDependOnFrameRate() {
        for style in [SkullStyle.hologram, .swarm] {
            for time in [56.5, 58.5, 74, 92] {
                var slow = makeScene(style: style), fast = makeScene(style: style)
                while slow.time < time - 0.001 { slow.step(by: 0.1) }
                while fast.time < time - 0.001 { fast.step(by: 0.0125) }
                slow.step(by: time + 0.05 - slow.time)
                fast.step(by: time + 0.05 - fast.time)
                let (a, b) = (light(slow), light(fast))
                expect(abs(a.cells - b.cells) <= 2 && abs(a.total - b.total) < 1, "\(style) at \(time) s: \(a) at 10 fps and \(b) at 80")
            }
        }
    }

    static func hologramScansAndGlitches() {
        var scene = makeScene(style: .hologram)
        skip(&scene, to: 56.5)
        guard let map, let rows = scene.skull?.rowLooks else { return expect(false, "a hologram was expected") }
        for (row, look) in rows.enumerated() {
            let v = map.v(row: row), scan = 2.5 / 5 * 1.12 - 0.06
            if v < scan - 0.03 { expect(look.gain > 0.7, "row \(row) above the line should show") }
            if v > scan + 0.03 { expect(look.gain == 0 && look.line == 0, "row \(row) below the line should be dark") }
        }
        expect(rows.contains { $0.line == 1 }, "the line should be there")
        expect(rows.contains { abs($0.shift) > 1 } && rows.allSatisfy { abs($0.shift) <= 6 }, "slices should slide into place")
        var moments = 0, glitches = 0
        skip(&scene, to: 64)
        while scene.time < 89 {
            scene.step(by: 1.0 / 60)
            moments += 1
            if scene.skull?.rowLooks.contains(where: { $0.shift != 0 }) == true { glitches += 1 }
            expect(scene.skull?.rowLooks.allSatisfy { $0.line == 0 && $0.gain > 0.7 } == true, "a held hologram should stay whole")
        }
        expect(glitches > 10 && glitches < moments / 20, "glitches should be rare: \(glitches) of \(moments) frames")
    }

    static func swarmFliesInAndFallsDown() {
        var scene = makeScene(style: .swarm)
        func flying() -> [(x: Double, y: Double)] {
            var found: [(x: Double, y: Double)] = []
            scene.skull.map(SkullPicture.init)?.forEachParticle { center, _, _, _ in found.append(center) }
            return found
        }
        skip(&scene, to: 54.3)
        let early = flying(), beside = early.filter { abs($0.x - 960) > 500 || abs($0.y - 540) > 500 }
        expect(early.count > 100 && beside.count > early.count / 2, "they should come from outside: \(beside.count) of \(early.count)")
        guard let skull = scene.skull else { return }
        expect((2000...8000).contains(skull.particles.count), "\(skull.particles.count) particles")
        for particle in skull.particles {
            guard let look = particle.look(now: particle.landing - 0.001, place: skull.place) else { return expect(false, "still flying") }
            let x = skull.place.originX + Double(particle.target.x) * skull.place.cellWidth
            expect(abs(look.x - x) < 1 && look.lead == 1, "each should land on its place, \(look.x) instead of \(x)")
        }
        skip(&scene, to: 60.1)
        expect(flying().isEmpty, "all should have landed")
        func middle() -> Double {
            var sum = 0.0, total = 0.0
            scene.skull.map(SkullPicture.init)?.forEachLitCell { center, _, brightness, _ in
                sum += center.y * brightness
                total += brightness
            }
            return sum / total
        }
        // The jaw goes first and what is left moves down, so look at where the lowest light is.
        func lowest() -> Double {
            var result = 0.0
            scene.skull.map(SkullPicture.init)?.forEachLitCell { center, _, _, _ in result = max(result, center.y) }
            return result
        }
        skip(&scene, to: 89)
        let before = lowest(), height = middle()
        skip(&scene, to: 91.2)
        expect(lowest() > before + 20, "characters should fall below the chin, \(lowest()) after \(before)")
        expect(height > 0, "the held skull has light")
    }

    /// Skull and caption together sit exactly in the middle, on every kind of screen and with every font.
    static func showIsCentred() {
        for (width, height) in [(1920.0, 1080.0), (1512, 982), (3440, 1440), (5120, 1440), (1080, 1920), (1024, 768)] {
            for seed in 1...8 as ClosedRange<UInt64> {
                var scene = makeScene(width: width, height: height, seed: seed)
                skip(&scene, to: 74)
                let name = "\(Int(width))x\(Int(height)), font \(scene.caption?.font ?? -1)"
                guard let skull = scene.skull, let caption = scene.caption, let box = map?.silhouette else {
                    expect(false, "\(name): skull and caption expected")
                    continue
                }
                let shape = shapes[caption.font], place = skull.place
                let left = place.areaX + box.left * place.areaWidth, right = place.areaX + box.right * place.areaWidth
                let top = place.areaY + box.top * place.areaHeight, chin = place.areaY + box.bottom * place.areaHeight
                let bottom = caption.centerY + shape.height * caption.size / 2
                expect(abs((left + right) / 2 - width / 2) < 0.01, "\(name): skull from \(left) to \(right)")
                expect(abs(caption.centerX - width / 2) < 0.01, "\(name): caption at \(caption.centerX)")
                expect(abs((top + bottom) / 2 - height / 2) < 0.01, "\(name): both from \(top) to \(bottom)")
                expect(left > 0 && top > 0 && shape.width * caption.size < width * 0.95, "\(name): should fit")
                expect(chin < caption.centerY - shape.height * caption.size / 2, "\(name): the caption should be below the skull")
                skip(&scene, to: 88)
                expect(scene.skull?.place == place && scene.caption == caption, "\(name): nothing should drift")
            }
        }
    }

    static func previewAndMissingMapShowNoSkull() {
        for time in [63.0, 80] {
            var shrunk = makeScene()
            skip(&shrunk, to: time)
            expect(shrunk.caption != nil, "a held skull has a caption at \(time) s")
            shrunk.showsSkull = false
            shrunk.step(by: 0.01)
            expect(shrunk.skull == nil && shrunk.caption == nil, "at \(time) s the caption should go with the skull")
            shrunk.showsSkull = true
            shrunk.step(by: 0.01)
            expect(shrunk.skull != nil && shrunk.caption != nil, "at \(time) s both should come back")
        }
        var preview = RainScene(settings: settings, glyphCount: 10, seed: 1, skull: map, captionShapes: shapes)
        preview.resize(width: 296, height: 184)
        skip(&preview, to: 64)
        expect(light(preview).cells == 0 && preview.caption == nil, "the preview should only rain")
        var bare = RainScene(settings: settings, glyphCount: 10, seed: 1)
        bare.showsSkull = true
        bare.resize(width: 1920, height: 1080)
        skip(&bare, to: 64)
        expect(light(bare).cells == 0, "a missing map should only mean no skull")
    }
}
