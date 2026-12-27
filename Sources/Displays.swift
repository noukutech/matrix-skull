// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import AppKit

/// Finds the display that a window is on and asks whether it sleeps.
@MainActor
enum Displays {
    /// macOS does not always name the screen of a window on a further display, so look at its place then.
    static func number(under window: NSWindow?) -> CGDirectDisplayID? {
        guard let window else { return nil }
        let middle = NSPoint(x: window.frame.midX, y: window.frame.midY)
        return (window.screen ?? NSScreen.screens.first { $0.frame.contains(middle) }).flatMap(number)
    }

    /// If it is not known which one is meant, all of them have to sleep.
    static func sleeps(_ number: CGDirectDisplayID?) -> Bool {
        if let number { return CGDisplayIsAsleep(number) != 0 }
        let all = NSScreen.screens.compactMap(self.number)
        return (all.isEmpty ? [CGMainDisplayID()] : all).allSatisfy { CGDisplayIsAsleep($0) != 0 }
    }

    private static func number(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
