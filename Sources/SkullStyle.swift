// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// The ways in which the skull can form and go away.
enum SkullStyle: Int, CaseIterable {
    /// Falling drops light it up and wash it away.
    case forceField
    /// A bright line scans it in from the top and out from the bottom.
    case hologram
    /// Characters fly together from all sides, and in the end it falls apart.
    case swarm

    /// All given styles in a shuffled order, then all in another order, never the same one twice in a row if there are more.
    /// Depends on nothing but its arguments, so that several displays agree without talking to each other.
    static func style(appearance: Int, seed: UInt64, of styles: [SkullStyle] = allCases) -> SkullStyle {
        guard styles.count > 1 else { return styles.first ?? .forceField }
        var random = SplitMix64(state: seed), order = styles.shuffled(using: &random)
        for _ in 0..<max(0, appearance) / styles.count {
            let last = order.last
            order.shuffle(using: &random)
            if order.first == last { order.swapAt(0, Int.random(in: 1..<order.count, using: &random)) }
        }
        return order[max(0, appearance) % styles.count]
    }
}

/// How the hologram shows one row of characters.
struct SkullRow: Equatable {
    /// How far the picture is moved to the right, in cells.
    var shift: Float = 0
    /// 0 hides the row.
    var gain: Float = 1
    /// 1 where the scanning line is.
    var line: Float = 0

    /// - Parameters:
    ///   - v: 0 at the top of the skull and 1 at the bottom.
    ///   - time: seconds of the show, for the flicker.
    static func hologram(row: Int, v: Double, phase: SkullSettings.Phase, time: Double, settings: SkullSettings) -> SkullRow {
        let r = Double(row), scan: Double
        var result = SkullRow()
        switch phase {
        case .forming(let now):
            scan = now / max(0.1, settings.forming - 1) * 1.12 - 0.06
            let above = scan - v
            if above > 0, above < 0.22 {
                // Slices settle into place shortly after the line has passed.
                result.shift = Float(sine(r * 12.9 + (time * 24).rounded(.down) * 3.1) * 6 * (1 - above / 0.22))
            }
        case .dissolving(let now): scan = 1.06 - now / max(0.1, settings.dissolving - 1.5) * 1.15
        case .held:
            scan = .infinity
            let isGlitch = (time * 0.37).truncatingRemainder(dividingBy: 1) < 0.035
            if isGlitch, sine(r * 0.9 + (time * 30).rounded(.down)) > 0.55 {
                result.shift = Float(sine(r * 7.3 + (time * 22).rounded(.down)) * 7)
            }
        case .rain: scan = -.infinity
        }
        result.gain = v < scan ? Float(0.86 + 0.14 * sine(r * 2.1 - time * 9)) : 0
        result.line = (-0.06...1.06).contains(scan) && abs(v - scan) < 0.012 ? 1 : 0
        return result
    }
}

/// One character that flies to its place in the skull. The GPU reads this as it is; see RainShaders.
struct SkullParticle {
    /// Where it starts, from the middle of the view, in view widths and heights.
    var start: SIMD2<Float>
    /// Where it lands, in cells of the skull's grid.
    var target: SIMD2<Float>
    /// In seconds.
    var delay: Float
    var flight: Float
    /// 1 or -1.
    var spin: Float
    var glyph: UInt32

    var landing: Float { delay + flight }

    /// Position in points, brightness and whiteness, or nil while it is not flying. `now` is in seconds since the start.
    func look(now: Float, place: SkullPlace) -> (x: Double, y: Double, brightness: Double, lead: Double)? {
        let e = (now - delay) / flight
        guard e > 0, e < 1 else { return nil }
        let q = Double(e * e * (3 - 2 * e)), swirl = (1 - q) * q * 9 * Double(spin) * 0.06
        let from = (x: (0.5 + Double(start.x)) * place.width, y: (0.5 + Double(start.y)) * place.height)
        let to = (x: place.originX + Double(target.x) * place.cellWidth, y: place.originY + Double(target.y) * place.cellHeight)
        // Sideways to the way it has to go. Cells are narrower than tall, which cancels out in points.
        let way = (x: to.x - from.x, y: to.y - from.y)
        return (from.x + way.x * q - way.y * swirl, from.y + way.y * q + way.x * swirl, (90 + 130 * q) / 255, q > 0.9 ? 1 : 0)
    }
}
