// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// Loads the built .saver the way macOS does (by principal class) and runs it off screen.
//   BundleHost <saver> test <output directory>        checks behaviour and saves pictures
//   BundleHost <saver> release <output directory>     checks the saver without test hooks that people get
//   BundleHost <saver> soak <seconds> <width> <height> [show time [heaviest]]  measures CPU, GPU and memory
//   BundleHost <saver> layout|options <output directory>  only the checks of one of these files
//   BundleHost <saver> skull <output directory>       only the check of the skull
//   BundleHost <saver> show <output directory>        saves pictures of every stage of the skull
//   BundleHost <saver> thumbnail <output directory>   draws the pictures for the System Settings picker
import QuartzCore
import ScreenSaver

@main @MainActor
struct BundleHost {
    static func check(_ condition: Bool, _ message: String) {
        print("\(condition ? "ok  " : "FAIL") \(message)")
        if !condition { exit(1) }
    }

    static let screenSize = NSScreen.main?.frame.size ?? NSSize(width: 1512, height: 982)
    static let expectsMetal = ProcessInfo.processInfo.environment["MATRIXSKULL_METAL_FAULT"] == nil
    static var windows = 0

    /// Handles app events too, because windows only learn through them whether they are visible.
    static func run(for seconds: TimeInterval) {
        let end = Date(timeIntervalSinceNow: seconds)
        while let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }

    static func main() throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let arguments = CommandLine.arguments
        guard arguments.count >= 4 else {
            print("usage: BundleHost <saver> test|release|layout|options|skull|show|thumbnail <directory>, or soak <seconds> <width> <height>")
            exit(2)
        }
        // Not the options of whoever runs this, and no fixed seed where the choice of seeds is tested.
        setenv("MATRIXSKULL_OPTIONS_NAME", optionsName, 1)
        _ = NSApplication.shared
        if arguments[2] == "write" { return store(["color": arguments[3]]) }
        if ["test", "layout"].contains(arguments[2]) { unsetenv("MATRIXSKULL_SEED") }
        atexit { MainActor.assumeIsolated { BundleHost.removeTestOptions() } }
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        guard let bundle = Bundle(path: arguments[1]), bundle.load(),
              let viewClass = bundle.principalClass as? ScreenSaverView.Type
        else { return check(false, "bundle loads and its principal class is a ScreenSaverView") }

        switch arguments[2] {
        case "release": try releases(viewClass, bundle: bundle)
        case "soak" where arguments.count >= 6:
            let numbers = arguments[3...].filter { $0 != "heaviest" }.map { Double($0) ?? .nan }
            guard numbers.count >= 3, numbers.allSatisfy({ $0.isFinite && $0 >= 0 }), numbers[0] > 0,
                  numbers[1...2].allSatisfy({ (1...16_384).contains($0) })
            else {
                print("soak needs seconds, a width and a height above 0, and perhaps a time to start from")
                exit(2)
            }
            // The options that draw the most characters.
            if arguments.last == "heaviest" { store(["characterSize": "small", "density": "full", "speed": "fast"]) }
            soak(
                viewClass, seconds: numbers[0], size: NSSize(width: numbers[1], height: numbers[2]),
                startTime: numbers.count > 3 ? numbers[3] : 0)
        case "skull":
            try showsSkull(viewClass, output: URL(fileURLWithPath: arguments[3]))
        case "layout": layout(viewClass)
        case "nosave": try cannotSave(viewClass, output: URL(fileURLWithPath: arguments[3]))
        case "options": try options(viewClass, output: URL(fileURLWithPath: arguments[3]))
        case "show":
            try show(viewClass, output: URL(fileURLWithPath: arguments[3]))
        case "thumbnail":
            try thumbnails(viewClass, output: URL(fileURLWithPath: arguments[3]))
        default:
            let declared = bundle.object(forInfoDictionaryKey: "NSPrincipalClass") as? String
            check(NSStringFromClass(viewClass) == declared, "principal class is \(declared ?? "missing")")
            try test(viewClass, output: URL(fileURLWithPath: arguments[3]))
        }
    }

    // MARK: - Helpers

    /// Windows that are shown are 48 points wide. Each has a place of its own, also next to the other run of the tests:
    /// a covered window counts as hidden.
    static func makeWindow(size: NSSize) -> NSWindow {
        windows += 1
        let origin = NSPoint(x: windows % 8 * 60, y: expectsMetal ? 0 : 60)
        let window = NSWindow(
            contentRect: NSRect(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    /// A picture of the view with an exact number of pixels per point, whatever display is attached.
    /// It comes from Metal while Metal is what the view shows, and otherwise from the view's own drawing.
    static func capture(_ view: NSView, scale: Double = 1) -> NSBitmapImageRep {
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
        image.size = view.bounds.size
        if statistics(view)["showsMetal"] == 1 {
            let picture = view.perform(NSSelectorFromString("metalPictureWithScale:"), with: NSNumber(value: scale))
            guard let metalImage = picture?.takeUnretainedValue() as? NSBitmapImageRep else {
                check(false, "Metal draws a picture")
                return image
            }
            // Draw it into the common format, because Metal's bytes are in another order.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            metalImage.draw(in: view.bounds)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            view.cacheDisplay(in: view.bounds, to: image)
        }
        return image
    }

    /// What the display really shows of one of our own windows, with every layer in place; needs no permission.
    /// Looked up by name because the SDK hides this call from Swift and its replacement needs screen recording.
    static func composited(_ window: NSWindow) -> NSBitmapImageRep {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let symbol = dlsym(everywhere, "CGWindowListCreateImage"),
              let image = unsafeBitCast(symbol, to: Capture.self)(
                .null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(window.windowNumber),
                CGWindowImageOption.boundsIgnoreFraming.rawValue)?.takeRetainedValue()
        else {
            check(false, "the window can be captured")
            exit(1)
        }
        return NSBitmapImageRep(cgImage: image)
    }

    /// Whether the window shows characters that move: many pixels must change clearly, not just by a trace.
    static func visiblyAnimates(_ window: NSWindow) -> Bool {
        let first = composited(window)
        run(for: 0.4)
        let second = composited(window)
        var changed = 0
        for y in 0..<min(first.pixelsHigh, second.pixelsHigh) {
            for x in 0..<min(first.pixelsWide, second.pixelsWide) {
                let a = first.colorAt(x: x, y: y)?.greenComponent ?? 0, b = second.colorAt(x: x, y: y)?.greenComponent ?? 0
                if abs(a - b) > 0.25 { changed += 1 }
            }
        }
        return changed > 40
    }

    static func pixels(_ image: NSBitmapImageRep) -> Data {
        Data(bytes: image.bitmapData!, count: image.bytesPerRow * image.pixelsHigh)
    }

    static func save(_ image: NSBitmapImageRep, to file: URL) throws {
        // Under another name first: writing to the final one would follow a link, and could leave half a picture.
        let part = file.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).png")
        defer { unlink(part.path) }
        try image.representation(using: .png, properties: [:])!.write(to: part)
        guard rename(part.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        print("     saved \(file.path) (\(image.pixelsWide)x\(image.pixelsHigh))")
    }

    static func statistics(_ view: NSView) -> [String: Double] {
        view.value(forKey: "renderStatistics") as? [String: Double] ?? [:]
    }

    /// Percentages of pixels that are black, green, and near-white.
    static func measure(_ image: NSBitmapImageRep) -> (black: Double, green: Double, white: Double) {
        var black = 0, green = 0, white = 0
        let data = image.bitmapData!, samples = image.samplesPerPixel
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                let pixel = data + y * image.bytesPerRow + x * samples
                let (r, g, b) = (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
                if max(r, g, b) < 20 { black += 1 }
                if g > r + 20 && g > b + 20 { green += 1 }
                if min(r, g, b) > 170 { white += 1 }
            }
        }
        let total = Double(image.pixelsWide * image.pixelsHigh) / 100
        return (Double(black) / total, Double(green) / total, Double(white) / total)
    }

    // MARK: - Test

    static func test(_ viewClass: ScreenSaverView.Type, output: URL) throws {
        let suffix = expectsMetal ? "" : "-fallback"
        // isPreview is deliberately the wrong way round: the real host gets it wrong, so nothing may rely on it.
        for (name, size, scale, isPreview) in [
            ("preview", NSSize(width: 296, height: 184), 2.0, false),
            ("1080p", NSSize(width: 1920, height: 1080), 1.0, true),
            ("4k-retina", NSSize(width: 1920, height: 1080), 2.0, true),
        ] {
            // Start with a wrong frame, as the real host sometimes does, then resize.
            guard let view = viewClass.init(frame: .zero, isPreview: isPreview) else {
                return check(false, "\(name): view instantiates")
            }
            let window = makeWindow(size: size)
            window.contentView?.addSubview(view)
            // The preview has to be recognized by its size; the others are meant for any screen, however large.
            view.setValue(name != "preview", forKey: "isAlwaysFullScreen")
            view.startAnimation()
            view.setFrameSize(size)
            for _ in 0..<100 where !hasExpectedRenderer(view) { run(for: 0.1) }
            check(hasExpectedRenderer(view), "\(name): the expected renderer starts")
            let started = statistics(view)
            run(for: 2)
            check(hasExpectedRenderer(view), "\(name): the expected renderer keeps drawing")

            let drawn = statistics(view)
            check(drawn["usesMetal"] == (expectsMetal ? 1 : 0), "\(name): uses \(expectsMetal ? "Metal" : "the fallback")")
            if expectsMetal {
                let rate = (drawn["frames", default: 0] - started["frames", default: 0]) / 2, limit = name == "preview" ? 31.0 : 61.0
                check(rate > 5 && rate <= limit, "\(name): \(Int(rate)) frames per second on the GPU, limit \(Int(limit))")
            }

            let first = capture(view, scale: scale)
            let share = measure(first)
            check(share.green > 3 && share.black > 30 && share.white > 0.01, String(
                format: "%@: green %.1f%%, black %.1f%%, near-white %.2f%%", name, share.green, share.black, share.white))
            try save(first, to: output.appendingPathComponent("\(name)\(suffix).png"))
            run(for: 0.3)
            check(pixels(capture(view, scale: scale)) != pixels(first), "\(name): animates")
            if name != "4k-retina" { stopsAndRestarts(view, name: name) }
            view.stopAnimation()
        }
        try showsSkull(viewClass, output: output)
        resizes(viewClass)
        detachedViewStops(viewClass)
        if expectsMetal {
            presentsAndFallsBack(viewClass)
            layout(viewClass)
            runsOnEveryDisplay(viewClass)
            stoppedViewFreesMetal(viewClass)
        }
    }

    static func stopsAndRestarts(_ view: ScreenSaverView, name: String) {
        // Call the handler directly: posting the real notification would reach other apps.
        view.perform(NSSelectorFromString("screenSaverWillStop:"), with: nil)
        if name == "preview" {
            check(view.isAnimating, "preview: keeps going when the full-screen saver stops")
            view.stopAnimation()
        }
        check(!view.isAnimating, "\(name): stops")
        let stopped = pixels(capture(view))
        view.animateOneFrame()
        run(for: 0.3)
        check(pixels(capture(view)) == stopped, "\(name): stays still once stopped")
        view.startAnimation()
        run(for: 0.5)
        check(pixels(capture(view)) != stopped, "\(name): restarts")
    }

    /// The real host can drop a running view without calling stopAnimation.
    static func detachedViewStops(_ viewClass: ScreenSaverView.Type) {
        let window = makeWindow(size: screenSize)
        weak var dropped: ScreenSaverView?
        autoreleasepool {
            guard let view = viewClass.init(frame: NSRect(origin: .zero, size: screenSize), isPreview: true) else {
                return check(false, "view instantiates")
            }
            window.contentView?.addSubview(view)
            view.startAnimation()
            run(for: 0.3)

            view.removeFromSuperview()
            check(!view.isAnimating, "a removed view stops")
            window.contentView?.addSubview(view)
            check(view.isAnimating, "a view that is put back resumes")

            view.removeFromSuperview()
            view.perform(NSSelectorFromString("screenSaverWillStop:"), with: nil)
            window.contentView?.addSubview(view)
            check(!view.isAnimating, "a view stopped while removed stays stopped")

            view.startAnimation()
            run(for: 0.3)
            view.removeFromSuperview()
            dropped = view
        }
        run(for: 0.3)
        check(dropped == nil, "a dropped view is released")
    }

    /// Uses a tiny window in the corner of the screen, because Metal only reports a frame as shown if it reached a display.
    static func presentsAndFallsBack(_ viewClass: ScreenSaverView.Type) {
        let size = NSSize(width: 48, height: 48)
        guard let view = viewClass.init(frame: NSRect(origin: .zero, size: size), isPreview: true) else {
            return check(false, "view instantiates")
        }
        let window = makeWindow(size: size)
        window.ignoresMouseEvents = true
        window.contentView?.addSubview(view)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        view.startAnimation()
        run(for: 1)
        let start = statistics(view)
        check(start["framesOnScreen", default: 0] > 10, "presentation: Metal frames reach the display")
        check(start["showsMetal"] == 1, "presentation: Metal has taken over from the fallback")
        check(visiblyAnimates(window), "presentation: the window visibly animates")
        run(for: 0.5)
        check(statistics(view)["fallbackFrames"] == start["fallbackFrames"], "presentation: the fallback rests meanwhile")

        for fault in ["drawable", "command", "dropped"] {
            setenv("MATRIXSKULL_METAL_FAULT", fault, 1)
            run(for: 1)
            let before = statistics(view), picture = pixels(capture(view))
            check(before["showsMetal"] == 0, "\(fault) fault: the fallback takes over")
            let metalLayer = view.layer?.sublayers?.first { $0 is CAMetalLayer }
            check((metalLayer?.opacity ?? 1) < 0.02, "\(fault) fault: the stalled Metal layer does not cover it")
            run(for: 0.4)
            check(statistics(view)["fallbackFrames", default: 0] > before["fallbackFrames", default: 0] + 5
                  && pixels(capture(view)) != picture, "\(fault) fault: the fallback animates")
            check(visiblyAnimates(window), "\(fault) fault: the window visibly animates")
            unsetenv("MATRIXSKULL_METAL_FAULT")
            // Longer than the half second it usually takes, because the Mac may be busy with something else.
            for _ in 0..<30 where statistics(view)["showsMetal"] != 1 || metalLayer?.opacity != 1 { run(for: 0.1) }
            run(for: 0.2)
            let after = statistics(view)
            check(after["showsMetal"] == 1 && metalLayer?.opacity == 1
                  && after["framesOnScreen", default: 0] > before["framesOnScreen", default: 0],
                  "\(fault) fault: Metal returns to the display afterwards")
        }

        window.orderOut(nil)
        run(for: 1)
        check(!window.occlusionState.contains(.visible) && statistics(view)["showsMetal"] == 1,
              "hidden window: missing display times are not taken for a fault")
        window.orderFrontRegardless()
        run(for: 1)
        check(statistics(view)["showsMetal"] == 1, "hidden window: Metal goes on when it is shown again")

        // Metal worked before the window was hidden, which says nothing about frames after it is shown again.
        window.orderOut(nil)
        run(for: 0.5)
        setenv("MATRIXSKULL_METAL_FAULT", "dropped", 1)
        window.orderFrontRegardless()
        run(for: 0.2)
        check(window.occlusionState.contains(.visible) && statistics(view)["showsMetal"] == 0,
              "shown again without frames: the fallback takes over at once")
        check(visiblyAnimates(window), "shown again without frames: the window visibly animates")
        unsetenv("MATRIXSKULL_METAL_FAULT")
        run(for: 0.5)
        check(statistics(view)["showsMetal"] == 1, "shown again without frames: Metal returns afterwards")

        // A quick stop and restart keeps the renderer, but what it showed before proves nothing about new frames.
        view.stopAnimation()
        window.orderOut(nil)
        run(for: 0.3)
        window.orderFrontRegardless()
        run(for: 0.3)
        setenv("MATRIXSKULL_METAL_FAULT", "dropped", 1)
        view.startAnimation()
        run(for: 0.2)
        check(statistics(view)["usesMetal"] == 1 && statistics(view)["showsMetal"] == 0,
              "restarted without frames: the fallback takes over at once")
        check(visiblyAnimates(window), "restarted without frames: the window visibly animates")
        unsetenv("MATRIXSKULL_METAL_FAULT")
        run(for: 0.5)
        check(statistics(view)["showsMetal"] == 1, "restarted without frames: Metal returns afterwards")

        let pictures = statistics(view)["pictures"]
        view.display()
        view.setFrameSize(NSSize(width: 40, height: 40))
        view.display()
        check(statistics(view)["pictures"] == pictures, "redraw: takes no picture from the GPU")

        // From here on each view is alone in the window, so that no other one can supply the moving pixels.
        view.removeFromSuperview()

        // Frames that are drawn but never shown, from the very first one on.
        setenv("MATRIXSKULL_METAL_FAULT", "dropped", 1)
        guard let unseen = viewClass.init(frame: NSRect(origin: .zero, size: size), isPreview: true) else {
            return check(false, "view instantiates")
        }
        window.contentView?.addSubview(unseen)
        unseen.startAnimation()
        run(for: 1)
        let unseenStart = statistics(unseen)
        run(for: 0.4)
        check(statistics(unseen)["fallbackFrames", default: 0]
              > unseenStart["fallbackFrames", default: 0] + 5, "dropped from the start: the fallback keeps animating")
        check(unseen.layer?.sublayers?.first { $0 is CAMetalLayer }?.opacity ?? 0 < 0.02,
              "dropped from the start: the unproven Metal layer does not cover it")
        check(visiblyAnimates(window), "dropped from the start: the window visibly animates")
        unsetenv("MATRIXSKULL_METAL_FAULT")
        run(for: 0.5)
        check(statistics(unseen)["showsMetal"] == 1, "dropped from the start: Metal takes over once frames are shown")
        unseen.removeFromSuperview()

        // Frames that seem to succeed but that the display never confirms: do not draw everything twice for ever.
        setenv("MATRIXSKULL_METAL_FAULT", "unconfirmed", 1)
        guard let doubtful = viewClass.init(frame: NSRect(origin: .zero, size: size), isPreview: true) else {
            return check(false, "view instantiates")
        }
        window.contentView?.addSubview(doubtful)
        doubtful.startAnimation()
        run(for: 1)
        check(statistics(doubtful)["frames", default: 0] > 5 && visiblyAnimates(window),
              "never confirmed: the window visibly animates")
        run(for: 5)
        check(statistics(doubtful)["usesMetal"] == 0 && visiblyAnimates(window),
              "never confirmed: Metal is given up for a while and the fallback goes on")
        unsetenv("MATRIXSKULL_METAL_FAULT")
        doubtful.removeFromSuperview()

        // A slow shader compiler must not hold up the first frames.
        setenv("MATRIXSKULL_METAL_FAULT", "slow", 1)
        guard let waiting = viewClass.init(frame: NSRect(origin: .zero, size: size), isPreview: true) else {
            return check(false, "view instantiates")
        }
        window.contentView?.addSubview(waiting)
        waiting.startAnimation()
        run(for: 0.3)
        check(visiblyAnimates(window), "slow start: the window visibly animates")
        check(statistics(waiting)["usesMetal"] == 0 && statistics(waiting)["fallbackFrames", default: 0] > 10,
              "slow start: the fallback animates while the shaders compile")
        unsetenv("MATRIXSKULL_METAL_FAULT")
        run(for: 1)
        check(statistics(waiting)["showsMetal"] == 1, "slow start: Metal takes over when it is ready")
        waiting.removeFromSuperview()

        // Metal that never works from the start must not leave the view blank either.
        setenv("MATRIXSKULL_METAL_FAULT", "drawable", 1)
        guard let unlucky = viewClass.init(frame: NSRect(origin: .zero, size: size), isPreview: true) else {
            return check(false, "view instantiates")
        }
        window.contentView?.addSubview(unlucky)
        unlucky.startAnimation()
        run(for: 0.4)
        check(statistics(unlucky)["fallbackFrames", default: 0] > 5, "a fault from the start: the fallback animates")
        check(visiblyAnimates(window), "a fault from the start: the window visibly animates")
        run(for: 5)
        check(statistics(unlucky)["usesMetal"] == 0, "a lasting fault: Metal is given up for a while")
        unsetenv("MATRIXSKULL_METAL_FAULT")
        unlucky.stopAnimation()
    }

    /// One view per attached display, all running at once, as the real host does. The windows are never shown.
    static func runsOnEveryDisplay(_ viewClass: ScreenSaverView.Type) {
        let screens = NSScreen.screens
        let views = screens.compactMap { screen -> ScreenSaverView? in
            let window = makeWindow(size: screen.frame.size)
            window.setFrame(screen.frame, display: false)
            guard let view = viewClass.init(frame: NSRect(origin: .zero, size: screen.frame.size), isPreview: false)
            else { return nil }
            window.contentView?.addSubview(view)
            view.startAnimation()
            return view
        }
        check(views.count == screens.count, "displays: a view for each of \(screens.count)")
        run(for: 0.5)
        // Both figures come from the last frame sent to the screen, not from the layer's settings.
        func isSharp(_ view: NSView) -> Bool {
            let scale = view.window!.backingScaleFactor, drawn = statistics(view)
            return drawn["pixelsWide"] == Double(view.bounds.width * scale)
                && abs(drawn["cellPixels", default: 0] - Double(view.bounds.height * scale) / 42) < 0.01
        }
        for (view, screen) in zip(views, screens) {
            check(view.window!.backingScaleFactor == screen.backingScaleFactor && isSharp(view),
                  "displays: draws at scale \(screen.backingScaleFactor)")
        }
        guard let first = views.first, let last = views.last, first !== last else { return }

        // Move one window to the other display, whose scale may differ.
        first.window!.setFrame(screens.last!.frame, display: false)
        run(for: 0.5)
        check(first.window!.backingScaleFactor == screens.last!.backingScaleFactor && isSharp(first),
              "displays: follows a change to scale \(screens.last!.backingScaleFactor)")

        first.stopAnimation()
        let frames = statistics(last)["frames", default: 0]
        run(for: 0.5)
        check(last.isAnimating && statistics(last)["frames", default: 0] > frames, "displays: stopping one leaves the other")
        last.stopAnimation()
    }

    /// The real host can also keep stopped views for good, so they must not hold on to video memory.
    static func stoppedViewFreesMetal(_ viewClass: ScreenSaverView.Type) {
        guard let view = viewClass.init(frame: NSRect(origin: .zero, size: screenSize), isPreview: false) else {
            return check(false, "view instantiates")
        }
        let window = makeWindow(size: screenSize)
        window.contentView?.addSubview(view)
        view.startAnimation()
        run(for: 0.3)
        check(statistics(view)["usesMetal"] == 1, "kept view: starts with Metal")
        view.stopAnimation()
        run(for: 2.3)
        check(statistics(view)["usesMetal"] == 0, "kept view: lets go of Metal after stopping")
        view.startAnimation()
        run(for: 0.3)
        check(statistics(view)["usesMetal"] == 1, "kept view: uses Metal again after a restart")

        // The clean-up from an earlier stop must not cut short the fade of a later one.
        view.stopAnimation()
        run(for: 1.5)
        view.startAnimation()
        run(for: 0.2)
        view.stopAnimation()
        run(for: 0.8)
        check(statistics(view)["usesMetal"] == 1, "kept view: a second stop gets its own delay")
    }
}
