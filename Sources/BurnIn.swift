// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// Keeps things from standing in the same place for hours, which could leave a ghost on an OLED screen.
/// Depends only on the seed and the time of the show, so that all displays agree.
struct BurnInProtection {
    /// The furthest that skull and caption get from the middle, as a part of the shorter side of the view.
    var range = 0.01
    /// Brightness of the caption once there was time to read it.
    var restingCaption = 0.75
    /// Seconds from the last decoded letter until the caption gets darker, and how long that takes.
    var reading = 10.0
    var settling = 8.0

    /// Where skull and caption are, never further than 1 from the middle. Every second appearance is opposite the one
    /// before, so the middle of all is the middle of the view. The slow drift takes minutes from one side to the other.
    static func place(appearance: Int, seed: UInt64, time: Double) -> (x: Double, y: Double) {
        var random = SplitMix64(state: seed)
        let pair = Double(appearance / 2), side = appearance % 2 == 0 ? 1.0 : -1.0
        // Steps of these sizes fill a square evenly, however many there are. The square then becomes a disc.
        func spread(_ step: Double) -> Double {
            let value = Double(random.next() >> 11) / Double(1 << 53) + pair * step
            return value - value.rounded(.down)
        }
        let distance = 0.8 * side * spread(0.7548776662466927).squareRoot(), angle = 2 * .pi * spread(0.5698402909980532)
        return (distance * sine(angle) + 0.14 * sine(time * 0.0091), distance * sine(angle + .pi / 2) + 0.14 * sine(time * 0.0067 + 1))
    }

    /// How far the sheets of rain are moved, in cells from 0 to 1. Goes back and forth over exactly one cell at an
    /// even speed, so that the columns and the space between them get the same light.
    static func rain(time: Double) -> (x: Double, y: Double) {
        func sweep(_ seconds: Double) -> Double {
            let turn = (time / (2 * seconds)).truncatingRemainder(dividingBy: 1)
            return 1 - abs(1 - 2 * turn)
        }
        return (sweep(607), sweep(1009))
    }

    /// Brightness of the caption, `now` seconds after the first letter.
    func captionLight(at now: Double, decoding: Double) -> Double {
        let part = min(1, max(0, (now - decoding - reading) / settling))
        return 1 - (1 - restingCaption) * part * part * (3 - 2 * part)
    }
}
