// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Darwin

/// Where the skull is in a view, in points from the top left.
struct SkullPlace: Equatable {
    /// The view.
    var width = 0.0, height = 0.0
    /// The area that the map covers.
    var areaX = 0.0, areaY = 0.0, areaWidth = 0.0, areaHeight = 0.0

    var cellHeight: Double { areaHeight / Skull.rowsInMap }
    var cellWidth: Double { cellHeight * Skull.cellAspect }
    /// Top left corner of the grid, whose columns are centred on the map.
    var originX: Double { areaX + areaWidth / 2 - Double(Skull.columns) / 2 * cellWidth }
    var originY: Double { areaY }
}

/// The skull that comes out of the rain: a fine grid of characters, lit through a turning mask.
/// The grid stands still while the mask turns, so the picture seems to move through the characters.
/// Everything here is counted in cells, so a view of any size, or one that changes its size, shows the same thing.
struct Skull {
    /// One character. Its brightness follows from two moments, so nothing has to be updated while the skull stands.
    /// The GPU reads this as it is; see RainShaders.
    struct Cell {
        /// When it lights up and when it goes, in seconds since the skull began to form.
        var lit: Float
        var out: Float
        /// Strength of the white flash with which it lights up.
        var flash: Float
        var glyph: UInt32
    }

    static let cellAspect = 0.62
    static let rowsInMap = 0.82 * 112
    /// Columns and rows beyond the map leave room for slices that slide sideways and for characters that fall down.
    private static let margin = 8
    static let columns = Int((SkullMap.aspect * rowsInMap / cellAspect).rounded(.up)) + 2 * margin
    static let rows = Int(rowsInMap.rounded(.up)) + 16
    /// Seconds at the end of forming and dissolving in which the cells that no drop has hit follow at random.
    private static let fillTime = 1.2
    private static let mostParticles = 8000
    /// How often a character changes, per cell per second.
    private static let mutationRate = 0.3
    private static let never: Float = 1e9

    let appearance: Int
    let seed: UInt64
    let style: SkullStyle
    let settings: SkullSettings
    let map: SkullMap
    var place = SkullPlace()
    /// Row by row.
    private(set) var cells: [Cell]
    /// Row by row; all the same unless the style is the hologram.
    private(set) var rowLooks = [SkullRow](repeating: SkullRow(), count: rows)
    /// Only the swarm has any.
    private(set) var particles: [SkullParticle] = []
    /// Seconds since it began to form.
    private(set) var now: Float = 0
    private(set) var yaw = 0.0
    private let glyphCount: Int
    private var pendingMutations = 0.0
    private var random: SplitMix64

    /// Whether characters fall when they go, instead of only fading.
    var falls: Bool { style == .swarm }

    /// Decides for every cell when it lights up and goes out. All of it follows from the seed and nothing else, so that
    /// several displays show the same skull.
    init(appearance: Int, style: SkullStyle, settings: SkullSettings, map: SkullMap, glyphCount: Int, seed: UInt64) {
        self.appearance = appearance
        self.seed = seed
        self.style = style
        self.settings = settings
        self.map = map
        self.glyphCount = glyphCount
        random = SplitMix64(state: seed)
        let end = settings.forming + settings.held
        var random = random
        cells = (0..<Self.columns * Self.rows).map { index in
            let noise = Self.noise(index)
            var cell = Cell(lit: -1, out: Self.never, flash: 0, glyph: UInt32.random(in: 0..<UInt32(glyphCount), using: &random))
            switch style {
            case .forceField:
                cell.lit = Float(settings.forming - Self.fillTime * (1 - noise))
                // The last ones need time to fade before the end.
                cell.out = Float(end + settings.dissolving - Self.fillTime + (Self.fillTime - 0.5) * noise)
                cell.flash = 0.5
            case .hologram: break
            case .swarm:
                cell.lit = Float(settings.forming - 0.9 * (1 - noise))
                cell.out = Float(end + noise * 1.4 + (1 - map.v(row: index / Self.columns)) * 0.9)
                cell.flash = 0.5
            }
            return cell
        }
        self.random = random
        if style == .swarm { makeParticles() }
    }

    /// Characters that fly to random places of the skull. Places where the map is dark get none, so fewer may be made than tried.
    private mutating func makeParticles() {
        let view = map.view(yaw: 0), box = map.silhouette
        let first = SIMD2(box.left * Double(SkullMap.gridColumns), box.top * Self.rowsInMap)
        let last = SIMD2(box.right * Double(SkullMap.gridColumns), box.bottom * Self.rowsInMap)
        let size = last - first, count = min(Self.mostParticles, Int(size.x * size.y * 0.75))
        for _ in 0..<count {
            let x = first.x + size.x * Double.random(in: 0..<1, using: &random)
            let y = first.y + size.y * Double.random(in: 0..<1, using: &random)
            let column = Int(x) + Self.margin, row = Int(y)
            guard view.value(column: Float(column), row: Float(row)) >= 0.05 else { continue }
            let angle = Double.random(in: 0..<2 * .pi, using: &random), radius = Double.random(in: 0.55...1.25, using: &random)
            let particle = SkullParticle(
                start: SIMD2(Float(cos(angle) * radius * 0.8), Float(sin(angle) * radius)),
                target: SIMD2(Float(column) + 0.5, Float(row) + 0.5),
                delay: Float(Double.random(in: 0...max(0, settings.forming - 2.4), using: &random)),
                flight: Float(Double.random(in: 1.5...2.4, using: &random)), spin: Bool.random(using: &random) ? 1 : -1,
                glyph: UInt32.random(in: 0..<UInt32(glyphCount), using: &random))
            particles.append(particle)
            // It lights the cells around its place when it lands.
            for row in max(0, row - 1)...min(Self.rows - 1, row + 1) {
                for column in max(0, column - 1)...min(Self.columns - 1, column + 1)
                where cells[row * Self.columns + column].lit > particle.landing {
                    cells[row * Self.columns + column].lit = particle.landing
                    cells[row * Self.columns + column].flash = 1
                }
            }
        }
    }

    /// `time` is that of the show and sets the pose; `seconds` only changes characters. So a skipped frame never shifts the skull.
    mutating func step(by seconds: Double, phase: SkullSettings.Phase, time: Double) {
        yaw = settings.turn * sine(time * settings.turnSpeed)
        now = Float(settings.elapsed(in: phase))
        if style == .hologram {
            for row in 0..<Self.rows {
                rowLooks[row] = .hologram(row: row, v: map.v(row: row), phase: phase, time: time, settings: settings)
            }
        }
        pendingMutations += Double(cells.count) * Self.mutationRate * seconds
        for _ in 0..<min(cells.count, Int(pendingMutations)) {
            cells[Int.random(in: 0..<cells.count, using: &random)].glyph = UInt32.random(in: 0..<UInt32(glyphCount), using: &random)
        }
        pendingMutations -= pendingMutations.rounded(.down)
    }

    /// A drop has passed over part of the view, in points: light the cells there, or put them out.
    mutating func drop(x: Range<Double>, y: Range<Double>, lights: Bool) {
        guard style == .forceField, place.cellHeight > 0 else { return }
        // A cell belongs to the drop that covers its centre.
        func range(_ range: Range<Double>, _ origin: Double, _ cell: Double, _ count: Int) -> Range<Int> {
            let first = min(count, max(0, Int(((range.lowerBound - origin) / cell - 0.5).rounded(.up))))
            return first..<max(first, min(count, Int(((range.upperBound - origin) / cell - 0.5).rounded(.up))))
        }
        for row in range(y, place.originY, place.cellHeight, Self.rows) {
            for column in range(x, place.originX, place.cellWidth, Self.columns) {
                let index = row * Self.columns + column
                if lights, cells[index].lit > now {
                    cells[index].lit = now
                    cells[index].flash = 1
                } else if !lights {
                    cells[index].out = min(cells[index].out, now)
                }
            }
        }
    }

    /// The rows that can show anything now.
    var visibleRows: Int { falls && Double(now) > settings.forming + settings.held ? Self.rows : Int(Self.rowsInMap.rounded(.up)) }

    /// A fixed random number from 0 to 1 for each cell.
    private static func noise(_ index: Int) -> Double {
        var random = SplitMix64(state: UInt64(index))
        return Double(random.next() >> 11) / Double(1 << 53)
    }
}

/// The skull at one moment as the CPU sees it, for the fallback and the tests. RainShaders does the same on the GPU.
struct SkullPicture {
    private let skull: Skull
    private let view: SkullMap.View

    init(_ skull: Skull) {
        self.skull = skull
        view = skull.map.view(yaw: skull.yaw)
    }

    /// How far a cell is on, its flash, and from how many rows above it takes its part of the picture.
    @inline(__always)
    private func state(_ cell: Skull.Cell) -> (level: Float, flash: Float, fall: Float) {
        let age = skull.now - cell.lit, gone = max(0, skull.now - cell.out)
        guard age > 0 else { return (0, 0, 0) }
        var level = min(1, age / 0.15), fall: Float = 0
        if skull.falls {
            let e = min(1, gone / 1.7)
            level *= 1 - e * e * (3 - 2 * e)
            // Rows fallen after `gone` seconds, faster and faster. RainShaders has the same numbers; change both.
            fall = gone * gone * 34
        } else {
            level *= max(0, 1 - gone / 0.35)
        }
        return (level, max(0, cell.flash - age / 0.3), fall)
    }

    /// `lead` is 1 for a white character. Positions are in points from the top left of the view.
    @inline(__always)
    func forEachLitCell(_ body: (_ center: (x: Double, y: Double), _ glyph: Int, _ brightness: Double, _ lead: Double) -> Void) {
        let place = skull.place
        for row in 0..<skull.visibleRows {
            let look = skull.rowLooks[row]
            guard look.gain > 0 || look.line > 0 else { continue }
            for column in 0..<Skull.columns {
                let cell = skull.cells[row * Skull.columns + column]
                let (level, flash, fall) = state(cell)
                let mask = view.value(column: Float(column) - look.shift, row: Float(row) - fall)
                var light: Float = 0, lead: Float = 0
                if mask > 0.02 {
                    // Flashes stay weaker in the hollows, so that the face is readable from the start.
                    // More contrast than the map has, because thin characters show only part of the light.
                    light = min(1, mask * (0.55 + 0.95 * mask)) * level * look.gain
                    lead = flash * min(1, mask + 0.2)
                }
                if look.line > 0, (4..<Skull.columns - 4).contains(column) {
                    light = max(0.5, light)
                    lead = 0.8
                }
                guard light > 0 else { continue }
                let center = (place.originX + (Double(column) + 0.5) * place.cellWidth, place.originY + (Double(row) + 0.5) * place.cellHeight)
                body(center, Int(cell.glyph), Double(light), Double(lead))
            }
        }
    }

    /// The characters that are still flying.
    @inline(__always)
    func forEachParticle(_ body: (_ center: (x: Double, y: Double), _ glyph: Int, _ brightness: Double, _ lead: Double) -> Void) {
        for particle in skull.particles {
            guard let look = particle.look(now: skull.now, place: skull.place) else { continue }
            body((look.x, look.y), Int(particle.glyph), look.brightness, look.lead)
        }
    }

    /// Strength of the rain at a point: 1 beside the skull and less in front of it.
    @inline(__always)
    func rainLight(x: Double, y: Double) -> Double {
        let place = skull.place
        let column = (x - place.originX) / place.cellWidth, row = (y - place.originY) / place.cellHeight
        guard column >= 0, row >= 0, column < Double(Skull.columns), row < Double(Skull.rows) else { return 1 }
        let look = skull.rowLooks[Int(row)]
        let (level, _, fall) = state(skull.cells[Int(row) * Skull.columns + Int(column)])
        guard look.gain > 0, level > 0 else { return 1 }
        let mask = view.value(column: Float(column) - 0.5 - look.shift, row: Float(row) - 0.5 - fall)
        // The darkest parts of the skull are about 0.03, and those cover the rain too.
        return 1 - (1 - skull.settings.rainOverSkull) * Double(min(1, mask * 34) * level)
    }
}
