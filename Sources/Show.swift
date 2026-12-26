// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// One run of the show. All displays that take part share it, so they have the same clock and the same order of styles.
final class Show {
    let styleSeed: UInt64
    /// Seconds so far. Sleep does not count.
    private(set) var time: Double
    private var last: Double?

    init(styleSeed: UInt64, time: Double = 0) {
        self.styleSeed = styleSeed
        self.time = time
    }

    /// Called for every frame of every display, with a clock that stands still while the Mac sleeps.
    /// Keeps to it even when frames come slowly.
    func advance(to now: Double) {
        if let last { time += max(0, now - last) }
        last = max(now, last ?? now)
    }

    /// While only the displays sleep, the clock goes on.
    func pause() { last = nil }
}
