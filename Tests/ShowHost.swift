// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// Measuring, picker pictures, and the skull; the rest of the test host is in BundleHost.swift.
import QuartzCore
import ScreenSaver

extension BundleHost {
    // MARK: - Soak and thumbnail

    static func processUsage() -> (cpuSeconds: Double, megabytes: Double) {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                _ = task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return (cpu, Double(info.phys_footprint) / 1_048_576)
    }

    /// Seconds, width, height, perhaps a time of the show to start from, and perhaps "heaviest" at the end.
    static func soak(_ viewClass: ScreenSaverView.Type, arguments: [String]) {
        let isHeaviest = arguments.last == "heaviest"
        let numbers = (isHeaviest ? arguments.dropLast() : arguments[...]).map { Double($0) ?? .nan }
        // Below a second there is little to measure. Every second of the start time takes 30 steps to get there.
        guard (3...4).contains(numbers.count), (1...86_400).contains(numbers[0]),
              numbers[1...2].allSatisfy({ (1...16_384).contains($0) }), numbers[3...].allSatisfy({ (0...3600).contains($0) })
        else {
            print("soak needs 1 to 86400 seconds, a width and a height up to 16384, and perhaps a start time up to 3600")
            exit(2)
        }
        let seconds = numbers[0], size = NSSize(width: numbers[1], height: numbers[2])
        // The options that draw the most characters.
        if isHeaviest { store(["characterSize": "small", "density": "full", "speed": "fast"]) }
        guard let view = viewClass.init(frame: NSRect(origin: .zero, size: size), isPreview: false) else {
            return check(false, "view instantiates")
        }
        let window = makeWindow(size: size)
        window.contentView?.addSubview(view)
        // A real screen saver that ends meanwhile tells every saver to stop, which would cut the measurement short.
        // So would displays that go to sleep.
        DistributedNotificationCenter.default().removeObserver(view)
        NSWorkspace.shared.notificationCenter.removeObserver(view)
        view.setValue(true, forKey: "isAlwaysFullScreen")
        view.startAnimation()
        skip(view, to: numbers.count > 3 ? numbers[3] : 0)
        run(for: 3)  // Leave start-up work out of the figures.
        print("size \(Int(size.width))x\(Int(size.height)) points at scale \(window.backingScaleFactor), Metal \(statistics(view)["usesMetal"] ?? 0)")
        print("fps counts frames handed to the display system; this window is never shown")
        print("minute   fps  fallback fps  cpu%  gpu%  gpu ms/frame  memory MB  show time")

        let start = Date(), end = start.addingTimeInterval(seconds)
        var before = (usage: processUsage(), statistics: statistics(view), time: start)
        while end.timeIntervalSinceNow > 0.1 {
            run(for: min(60, end.timeIntervalSinceNow))
            let now = (usage: processUsage(), statistics: statistics(view), time: Date())
            let elapsed = now.time.timeIntervalSince(before.time)
            let frames = now.statistics["frames", default: 0] - before.statistics["frames", default: 0]
            let gpu = now.statistics["gpuSeconds", default: 0] - before.statistics["gpuSeconds", default: 0]
            let fallback = now.statistics["fallbackFrames", default: 0] - before.statistics["fallbackFrames", default: 0]
            print(String(
                format: "%6.1f %5.1f %13.1f %5.1f %5.1f %13.2f %10.1f %10.0f",
                now.time.timeIntervalSince(start) / 60, frames / elapsed, fallback / elapsed,
                (now.usage.cpuSeconds - before.usage.cpuSeconds) / elapsed * 100, gpu / elapsed * 100,
                gpu / max(1, frames) * 1000, now.usage.megabytes, now.statistics["time", default: 0]))
            before = now
        }
        view.stopAnimation()
    }

    static func thumbnails(_ viewClass: ScreenSaverView.Type, output: URL) throws {
        // Drawn at the size it is shown, where only a few characters fit, so that each one can be read.
        let size = NSSize(width: 90, height: 58)
        guard let view = viewClass.init(frame: NSRect(origin: .zero, size: size), isPreview: true) else {
            return check(false, "view instantiates")
        }
        let window = makeWindow(size: size)
        window.contentView?.addSubview(view)
        view.startAnimation()
        // Few columns fit, so chance decides how full a moment is. Keep the brightest of several.
        var best = (light: 0.0, images: [NSBitmapImageRep]())
        for _ in 0..<20 {
            run(for: 0.4)
            let images = [capture(view, scale: 1), capture(view, scale: 2)]
            let light = brightness(images[1], x: 0..<1, y: 0..<1).y
            if light > best.light { best = (light, images) }
        }
        view.stopAnimation()
        for (image, name) in zip(best.images, ["thumbnail.png", "thumbnail@2x.png"]) {
            image.size = NSSize(width: image.pixelsWide, height: image.pixelsHigh)  // 72 dots per inch, like Apple's own.
            try save(image, to: output.appendingPathComponent(name))
        }
    }

    // MARK: - Skull

    /// When a skull begins to form with the default options.
    static func skullStart(_ appearance: Int) -> Double { 54 + 243 * Double(appearance / 3) + 71 * Double(appearance % 3) }

    static func skip(_ view: NSView, to time: Double) {
        view.perform(NSSelectorFromString("skipToTime:"), with: NSNumber(value: time))
    }

    static func hasExpectedRenderer(_ view: NSView) -> Bool { statistics(view)["showsMetal"] == (expectsMetal ? 1 : 0) }

    /// Starts a view without waiting for its renderer.
    static func newView(
        _ viewClass: ScreenSaverView.Type, size: NSSize, isFullScreen: Bool = true, display: Int? = nil
    ) -> (ScreenSaverView, NSWindow) {
        guard let view = viewClass.init(frame: NSRect(origin: .zero, size: size), isPreview: false) else {
            check(false, "view instantiates")
            exit(1)
        }
        let window = makeWindow(size: size)
        window.contentView?.addSubview(view)
        view.setValue(isFullScreen, forKey: "isAlwaysFullScreen")
        view.setValue(display, forKey: "testDisplay")
        view.startAnimation()
        return (view, window)
    }

    static func startedView(
        _ viewClass: ScreenSaverView.Type, size: NSSize, isFullScreen: Bool = true
    ) -> (ScreenSaverView, NSWindow) {
        let (view, window) = newView(viewClass, size: size, isFullScreen: isFullScreen)
        run(for: 0.5)
        // Compiling the shaders can take longer on a busy Mac.
        for _ in 0..<100 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(hasExpectedRenderer(view), "\(Int(size.width))x\(Int(size.height)): the expected renderer starts")
        return (view, window)
    }

    /// The skull and caption must reach the picture in both renderers, in the right place and colour.
    static func showsSkull(_ viewClass: ScreenSaverView.Type, output: URL) throws {
        let (view, window) = startedView(viewClass, size: NSSize(width: 1920, height: 1080))
        defer { withExtendedLifetime(window) { view.stopAnimation() } }
        check(statistics(view)["bundledFonts"] == 8, "caption: all eight fonts of the bundle open")
        check(statistics(view)["showsSkull"] == 0, "skull: none at the start")
        let rain = brightness(capture(view), x: 0.4..<0.6, y: 0.15..<0.3)
        // Before the first colour change.
        skip(view, to: 74)
        run(for: 0.2)
        let held = capture(view), suffix = expectsMetal ? "" : "-fallback"
        check(statistics(view)["showsSkull"] == 1, "skull: there after one minute")
        let lit = brightness(held, x: 0.44..<0.56, y: 0.12..<0.22)
        check(lit.y > 25 && lit.y > lit.x * 2, "skull: lit in green, \(lit) where the rain had \(rain)")
        try save(held, to: output.appendingPathComponent("skull\(suffix).png"))
        // No time passes between these two, so the caption is the only difference.
        let with = brightness(capture(view), x: 0..<1, y: 0.86..<0.94)
        view.perform(NSSelectorFromString("removeCaption"))
        let without = brightness(capture(view), x: 0..<1, y: 0.86..<0.94)
        check(with.y > without.y + 2, "caption: visible below the skull, \(with) against \(without)")
        check(hasExpectedRenderer(view), "skull and caption: drawn by the expected renderer")

        // The first colour change, to cyan, is complete from 85 s to 95 s; see RainSettings.
        skip(view, to: 87)
        run(for: 0.2)
        let colored = brightness(capture(view), x: 0.44..<0.56, y: 0.12..<0.22)
        check(colored.z > colored.y * 0.9, "skull: takes part in the colour change, \(colored)")
        skip(view, to: 97)
        run(for: 0.2)
        check(statistics(view)["showsSkull"] == 0, "skull: gone after its time")

        skip(view, to: 135)
        view.removeFromSuperview()
        window.contentView?.addSubview(view)
        run(for: 0.2)
        check(statistics(view)["showsSkull"] == 1, "a view that is put back goes on with the show")
        view.stopAnimation()
        view.startAnimation()
        run(for: 0.2)
        check(statistics(view)["showsSkull"] == 0 && statistics(view)["time", default: 99] < 5,
              "a saver that starts again begins with rain")

        let small = startedView(viewClass, size: NSSize(width: 296, height: 184), isFullScreen: false)
        skip(small.0, to: 64)
        check(statistics(small.0)["showsSkull"] == 0, "skull: not in the preview")
        small.0.stopAnimation()
    }

    /// Mean red, green and blue of part of a picture, from 0 to 255. The part is given in fractions from the top left.
    static func brightness(_ image: NSBitmapImageRep, x: Range<Double>, y: Range<Double>) -> SIMD3<Double> {
        var sum = SIMD3<Double>.zero, count = 0.0
        for row in Int(y.lowerBound * Double(image.pixelsHigh))..<Int(y.upperBound * Double(image.pixelsHigh)) {
            for column in Int(x.lowerBound * Double(image.pixelsWide))..<Int(x.upperBound * Double(image.pixelsWide)) {
                let pixel = image.bitmapData! + row * image.bytesPerRow + column * image.samplesPerPixel
                sum += SIMD3(Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
                count += 1
            }
        }
        return sum / count
    }

    static func show(_ viewClass: ScreenSaverView.Type, output: URL) throws {
        let (view, window) = startedView(viewClass, size: NSSize(width: 1920, height: 1080))
        let suffix = expectsMetal ? "" : "-fallback"
        for (time, name) in [
            (55.5, "forming-1"), (57, "forming-2"), (59, "forming-3"), (61, "decoding"), (74, "held-green"), (87, "held-cyan"),
            (91.5, "dissolving-1"), (93.5, "dissolving-2"), (110, "rain"), (791, "held-amber"), (887, "held-red"),
        ] {
            skip(view, to: time)
            run(for: 0.1)
            check(hasExpectedRenderer(view), "\(name): drawn by the expected renderer")
            try save(capture(view), to: output.appendingPathComponent("\(name)\(suffix).png"))
        }
        withExtendedLifetime(window) { view.stopAnimation() }
    }
}
