// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// Decides which timer callbacks draw a frame, so the average never exceeds a chosen rate however often they come.
struct FrameLimiter {
    private var nextFrame: Double?

    mutating func allowsFrame(at now: Double, framesPerSecond: Double) -> Bool {
        let interval = 1 / framesPerSecond
        guard let due = nextFrame else {
            nextFrame = now + interval
            return true
        }
        // Timers fire a little early or late; without this slack an early one would cost a whole frame.
        guard now >= due - interval / 4 else { return false }
        // Keep to the original rhythm, but do not catch up on frames missed during a pause.
        nextFrame = now > due + interval ? now + interval : due + interval
        return true
    }
}
