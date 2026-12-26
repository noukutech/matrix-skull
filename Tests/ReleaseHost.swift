// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// The saver that people get: it has no doors for tests, and it does not follow every message at once.
import ScreenSaver

extension BundleHost {
    static let switches = ["MATRIXSKULL_SEED", "MATRIXSKULL_OPTIONS_NAME", "MATRIXSKULL_METAL_FAULT"]

    static func releases(_ viewClass: ScreenSaverView.Type, bundle: Bundle) throws {
        let hooks = [
            "isAlwaysFullScreen", "testDisplay", "testDisplaySleeps", "metalPictureWithScale:", "skipToTime:", "captionText",
            "removeCaption", "removeRain", "renderStatistics", "setIsAlwaysFullScreen:", "setTestDisplay:", "setTestDisplaySleeps:",
        ]
        let found = hooks.filter { viewClass.instancesRespond(to: NSSelectorFromString($0)) }
        check(found.isEmpty, "release: no test hooks, \(found)")
        let program = try Data(contentsOf: bundle.executableURL!)
        check(switches.allSatisfy { program.range(of: Data($0.utf8)) == nil }, "release: knows no switches in the environment")

        // Metal's pictures cannot be read here, but its first frames come from Core Text through the same scene.
        let window = makeWindow(size: NSSize(width: 640, height: 480))
        guard let view = viewClass.init(frame: NSRect(x: 0, y: 0, width: 640, height: 480), isPreview: false) else {
            return check(false, "release: view instantiates")
        }
        window.contentView?.addSubview(view)
        view.startAnimation()
        for _ in 0..<30 { run(for: 0.1) }
        check(view.isAnimating, "release: runs")
        view.stopAnimation()
        run(for: 2.5)
        view.display()
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        view.cacheDisplay(in: view.bounds, to: image)
        let result = measure(image)
        check(result.black > 20 && result.black < 99.5, "release: draws rain on black, \(result)")
    }

    /// Any program can send the announcement. A flood of them must not make a new scene each time, but the last change counts.
    static func isNotFlooded(_ viewClass: ScreenSaverView.Type) {
        let (view, window) = newView(viewClass, size: NSSize(width: 640, height: 480))
        run(for: 1.2)
        var restarts = 0, last = statistics(view)["time", default: 0]
        let start = ProcessInfo.processInfo.systemUptime
        for index in 0..<100 {
            store(["color": index % 2 == 0 ? "amber" : "green"], tells: false)
            view.perform(NSSelectorFromString("optionsChanged:"), with: nil)
            run(for: 0.02)
            let time = statistics(view)["time", default: 0]
            if time < last { restarts += 1 }
            last = time
        }
        let seconds = ProcessInfo.processInfo.systemUptime - start
        check(restarts >= 1 && Double(restarts) <= seconds + 1, "flood: 100 announcements in \(seconds) seconds start the show again \(restarts) times")
        store(["color": "red"], tells: false)
        view.perform(NSSelectorFromString("optionsChanged:"), with: nil)
        run(for: 1.6)
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(isRed(view), "flood: the last change is what shows in the end")
        view.stopAnimation()
        store(nil, tells: false)
        withExtendedLifetime(window) {}
    }

    static func isRed(_ view: ScreenSaverView) -> Bool {
        let color = brightness(capture(view), x: 0..<1, y: 0..<1)
        return color.x > color.y * 2
    }
}
