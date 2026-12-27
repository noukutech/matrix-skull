// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// The options panel, what its values change, and what happens when displays sleep, come and go.
import QuartzCore
import ScreenSaver

extension BundleHost {
    /// Handed on to the processes that a test starts. Never the real ones, because the tests remove what they stored.
    static let optionsName: String = {
        let name = ProcessInfo.processInfo.environment["MATRIXSKULL_OPTIONS_NAME"] ?? "", prefix = "io.github.noukutech.MatrixSkull.test-"
        return name.hasPrefix(prefix) ? name : "\(prefix)\(getpid())"
    }()
    /// Kept, because a value that was set is lost with the object unless that same object has synchronized.
    private static let defaults = ScreenSaverDefaults(forModuleWithName: optionsName)!

    /// Leaves nothing behind in the preferences of whoever runs the tests.
    static func removeTestOptions() {
        defaults.removeObject(forKey: "options")
        defaults.synchronize()
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/ByHost")
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.lastPathComponent.hasPrefix(optionsName + ".") { try? FileManager.default.removeItem(at: file) }
    }

    /// As if another process had saved these; nil for the defaults.
    static func store(_ options: [String: Any]?, tells: Bool = true) {
        defaults.set(options.map { $0.merging(["version": 1]) { $1 } }, forKey: "options")
        defaults.synchronize()
        guard tells else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("\(optionsName).optionsChanged"), object: nil, deliverImmediately: true)
        // A view follows announcements only once a second.
        run(for: 1.2)
    }

    static func options(_ viewClass: ScreenSaverView.Type, output: URL) throws {
        try panel(viewClass, output: output)
        try otherProcessSaves(viewClass)
        let unsaved = Process()
        unsaved.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        unsaved.arguments = [CommandLine.arguments[1], "nosave", output.path]
        // Too long for the name of a file, so macOS cannot write it.
        unsaved.environment = ProcessInfo.processInfo.environment.merging(
            ["MATRIXSKULL_OPTIONS_NAME": "\(optionsName)-" + String(repeating: "x", count: 300)]) { $1 }
        try unsaved.run()
        unsaved.waitUntilExit()
        check(unsaved.terminationStatus == 0, "options: a failed save is not hidden")
        try captionsFit(viewClass, output: output)
        lifecycle(viewClass)
    }

    // MARK: - Panel

    static func controls(in view: NSView) -> [NSControl] {
        view.subviews.filter { !($0 is NSScroller) }.flatMap { ([$0 as? NSControl].compactMap { $0 }) + controls(in: $0) }
    }

    private static func panel(_ viewClass: ScreenSaverView.Type, output: URL) throws {
        let (view, viewWindow) = startedView(viewClass, size: NSSize(width: 1280, height: 720))
        check(view.hasConfigureSheet, "options: the view has a sheet")

        /// Opens the sheet on a window outside every screen, changes it, presses a button and waits for the sheet to end.
        func use(_ button: String, _ change: ([String: NSControl]) -> Void) {
            guard let sheet = view.configureSheet, let content = sheet.contentView else { return check(false, "options: sheet opens") }
            var named: [String: NSControl] = [:]
            for control in controls(in: content) {
                if let button = control as? NSButton, !(control is NSPopUpButton) { named[button.title] = button }
                else if let label = control.accessibilityLabel(), !label.isEmpty { named[label] = control }
            }
            let parent = makeWindow(size: NSSize(width: 900, height: 900))
            parent.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
            parent.orderFrontRegardless()
            var hasEnded = false
            parent.beginSheet(sheet) { _ in hasEnded = true }
            run(for: 0.2)
            change(named)
            check(view.configureSheet === sheet, "options: asked again, the open sheet stays")
            (named[button] as? NSButton)?.performClick(nil)
            for _ in 0..<30 where !hasEnded { run(for: 0.1) }
            check(hasEnded && !sheet.isVisible, "options: \(button) closes the sheet")
            parent.orderOut(nil)
            run(for: 0.3)
        }
        func choose(_ title: String, _ control: NSControl?) {
            guard let button = control as? NSPopUpButton, let item = button.item(withTitle: title) else { return check(false, "options: \(title) can be chosen") }
            button.select(item)
        }
        func light() -> SIMD3<Double> { brightness(capture(view), x: 0..<1, y: 0..<1) }

        try panelLooksRight(view.configureSheet, output: output)
        let before = light()
        check(before.y > before.x * 2, "options: green rain to begin with, \(before)")
        use("Cancel") { choose("Red", $0["Colour"]) }
        check(light().y > light().x, "options: Cancel changes nothing")
        skip(view, to: 70)
        use("OK") {
            choose("Red", $0["Colour"])
            choose("20 seconds", $0["First skull complete after"])
            for style in ["Force field", "Hologram"] { ($0[style] as? NSButton)?.performClick(nil) }
            check($0["Swarm"]?.isEnabled == false, "options: the last style cannot be turned off")
            $0["Caption text"]?.stringValue = "  Wake   up "
        }
        defaults.synchronize()
        check((defaults.dictionary(forKey: "options")?["caption"] as? String) == "Wake up", "options: stored for this screen saver")
        run(for: 1.2)
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(light().x > light().y * 2, "options: OK changes the running rain, \(light())")
        check(statistics(view)["time", default: 99] < 10, "options: the show starts again")
        skip(view, to: 21)
        check(statistics(view)["style"] == 2 && statistics(view)["captionLetters"] == 7, "options: style, time and caption are used, \(statistics(view))")
        let (other, otherWindow) = startedView(viewClass, size: NSSize(width: 640, height: 480))
        let color = brightness(capture(other), x: 0..<1, y: 0..<1)
        check(color.x > color.y * 2, "options: a view made later has them too")
        withExtendedLifetime(otherWindow) { other.stopAnimation() }
        // The next sheet shows what was stored.
        use("OK") {
            check(($0["Colour"] as? NSPopUpButton)?.titleOfSelectedItem == "Red" && $0["Caption text"]?.stringValue == "Wake up", "options: the sheet shows what is stored")
            $0["Caption text"]?.stringValue = "   "
        }
        use("Cancel") {
            check($0["Caption text"]?.stringValue == "" && ($0["Show a caption below the skull"] as? NSButton)?.state == .off, "options: erased words stay erased")
        }
        run(for: 1.2)
        skip(view, to: 24)
        check(statistics(view)["showsSkull"] == 1 && statistics(view)["captionLetters"] == 0, "options: blank text means no caption")
        use("OK") { ($0["Reset to Defaults"] as? NSButton)?.performClick(nil) }
        defaults.synchronize()
        check(defaults.object(forKey: "options") == nil, "options: the defaults are not stored")
        run(for: 1.2)
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(light().y > light().x * 2, "options: back to green")
        withExtendedLifetime(viewWindow) { view.stopAnimation() }
    }

    /// Nothing cut off, everything named for VoiceOver and within reach of the keyboard, in light and dark.
    private static func panelLooksRight(_ sheet: NSWindow?, _ state: String = "", output: URL) throws {
        guard let sheet, let content = sheet.contentView else { return check(false, "options: sheet opens") }
        for (name, appearance) in [("light" + state, NSAppearance.Name.aqua), ("dark" + state, .darkAqua)] {
            sheet.appearance = NSAppearance(named: appearance)
            content.layoutSubtreeIfNeeded()
            let all = controls(in: content).filter { !$0.isHidden }
            for control in all {
                let title = (control as? NSButton)?.title ?? control.stringValue, needed = control.intrinsicContentSize
                let area = control.enclosingScrollView?.documentView ?? content, frame = control.convert(control.bounds, to: area)
                check(area.bounds.contains(frame), "options \(name): inside the window: \(title) \(frame) in \(area.bounds), \(type(of: control))")
                if needed.width > 0, control.accessibilityLabel() != "Caption text" {
                    check(control.frame.width >= needed.width - 1 && control.frame.height >= needed.height - 1, "options \(name): not cut off: \(title)")
                }
                if !(control is NSTextField) || (control as? NSTextField)?.isEditable == true {
                    check(control.accessibilityLabel()?.isEmpty == false || !title.isEmpty, "options \(name): has a name: \(title)")
                }
            }
            for (index, one) in all.enumerated() {
                for other in all[(index + 1)...] where !one.isDescendant(of: other) && !other.isDescendant(of: one) {
                    check(!one.convert(one.bounds, to: content).insetBy(dx: 2, dy: 2).intersects(other.convert(other.bounds, to: content).insetBy(dx: 2, dy: 2)),
                          "options \(name): nothing overlaps: \(one.stringValue) \(other.stringValue)")
                }
            }
            scrollsWhenShort(sheet)  // As on a small display, where the options are higher than the window.
            sheet.recalculateKeyViewLoop()
            var reached = Set<NSView>(), next = sheet.initialFirstResponder
            while let view = next, reached.insert(view).inserted { next = view.nextKeyView }
            let usable = all.filter { ($0 as? NSTextField)?.isEditable ?? true }
            check(usable.allSatisfy(reached.contains), "options \(name): Tab reaches all \(usable.count) controls")

            let image = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(content.bounds.width * 2), pixelsHigh: Int(content.bounds.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            image.size = content.bounds.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                content.bounds.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            content.cacheDisplay(in: content.bounds, to: image)
            try save(image, to: output.appendingPathComponent("options-\(name).png"))
        }
    }

    /// System Settings shows the panel in another process than the one that runs the saver.
    private static func otherProcessSaves(_ viewClass: ScreenSaverView.Type) throws {
        let (view, window) = startedView(viewClass, size: NSSize(width: 640, height: 480))
        let (stopped, stoppedWindow) = startedView(viewClass, size: NSSize(width: 640, height: 480))
        stopped.stopAnimation()
        let writer = Process()
        writer.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        writer.arguments = [CommandLine.arguments[1], "write", "red"]
        try writer.run()
        writer.waitUntilExit()
        run(for: 1)
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(writer.terminationStatus == 0, "options: another process saves them, \(writer.terminationStatus)")
        check(isRed(view), "options: a running view hears of what another process saves")
        check(!isRed(stopped), "options: a stopped one does nothing")
        stopped.startAnimation()
        run(for: 0.5)
        check(isRed(stopped), "options: until it starts again")
        withExtendedLifetime((window, stoppedWindow)) { [view, stopped].forEach { $0.stopAnimation() } }
        store(nil)
    }

    static func cannotSave(_ viewClass: ScreenSaverView.Type, output: URL) throws {
        let (view, window) = newView(viewClass, size: NSSize(width: 640, height: 480))
        let parent = makeWindow(size: NSSize(width: 900, height: 900))
        parent.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        parent.orderFrontRegardless()
        guard let sheet = view.configureSheet, let content = sheet.contentView else { return check(false, "options: sheet opens") }
        var hasEnded = false, announced = false
        let center = DistributedNotificationCenter.default()
        let observer = center.addObserver(forName: Notification.Name("\(optionsName).optionsChanged"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { announced = true }
        }
        parent.beginSheet(sheet) { _ in hasEnded = true }
        run(for: 0.3)
        func message() -> Bool {
            controls(in: content).contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains("ould not be saved") }
        }
        func press(_ title: String) {
            controls(in: content).compactMap { $0 as? NSButton }.first { $0.title == title }?.performClick(nil)
            run(for: 1)
        }
        check(!message(), "options: no error to begin with")
        controls(in: content).compactMap { $0 as? NSPopUpButton }.first?.selectItem(at: 2)
        press("OK")
        check(!hasEnded && sheet.isVisible && message() && !announced, "options: the sheet stays and says that nothing was saved")
        try panelLooksRight(sheet, "-unsaved", output: output)
        press("Cancel")
        check(hasEnded, "options: Cancel still closes it")
        // What was not saved must not come back later in the same process, neither a change nor a reset.
        func speed(pressing button: String? = nil) -> Int? {
            let all = view.configureSheet?.contentView.map(controls(in:)) ?? []
            if button != nil {
                for title in ["Reset to Defaults", "OK"] { all.compactMap { $0 as? NSButton }.first { $0.title == title }?.performClick(nil) }
            }
            return all.compactMap { $0 as? NSPopUpButton }.first?.indexOfSelectedItem
        }
        check(speed() == 1, "options: a change that was not saved is forgotten")
        store(["speed": "fast"])
        check(speed() == 2 && speed(pressing: "OK") == 1 && speed() == 2, "options: so is a reset that was not saved")
        center.removeObserver(observer)
        withExtendedLifetime(window) { view.stopAnimation() }
    }

    // MARK: - Captions

    /// Any words must fit, be centred and leave no empty boxes, in every font that has them.
    private static func captionsFit(_ viewClass: ScreenSaverView.Type, output: URL) throws {
        for (index, (text, size)) in [
            (String(repeating: "W", count: 60), NSSize(width: 1920, height: 1080)), (String(repeating: "W", count: 60), NSSize(width: 1080, height: 1920)),
            ("Hi", NSSize(width: 1920, height: 1080)), ("नमस्ते दुनिया", NSSize(width: 1920, height: 1080)),
            ("مرحبا بالعالم", NSSize(width: 1920, height: 1080)), ("時間を借りて生きている 🕰", NSSize(width: 1920, height: 1080)),
            ("Zeit läuft ab – jetzt!", NSSize(width: 1920, height: 1080)),
        ].enumerated() {
            store(["caption": text, "sparesScreen": false])
            let (view, window) = startedView(viewClass, size: size)
            var fonts = Set<Double>(), worst = 0.0, widest = 0.0
            for appearance in 0..<8 {
                try autoreleasepool {
                    skip(view, to: skullStart(appearance) + 20)
                    view.perform(NSSelectorFromString("removeRain"))
                    let both = capture(view)
                    fonts.insert(statistics(view)["font", default: -1])
                    view.perform(NSSelectorFromString("removeCaption"))
                    let alone = capture(view)
                    guard let skull = ink(alone, over: 24), let caption = ink(both, over: 110, rows: Int(skull.maxY + 4)..<both.pixelsHigh)
                    else { return check(false, "caption: \(text) is in the picture") }
                    if appearance == 0 { try save(both, to: output.appendingPathComponent("caption-\(index)\(expectsMetal ? "" : "-fallback").png")) }
                    worst = max(worst, abs(caption.midX - size.width / 2))
                    widest = max(widest, caption.width / size.width)
                }
            }
            // Characters without a glyph are left out, so nothing may be missing.
            check(view.value(forKey: "captionText") as? String == text, "caption: \(text) can be drawn completely")
            // An emoji is a picture with an empty margin, which counts as part of it.
            check(worst <= (text.contains("🕰") ? 8 : 2) && widest < 0.95, "caption: \(text): \(fonts.count) fonts, at most \(worst) pixels off the middle and \(widest) of the width")
            withExtendedLifetime(window) { view.stopAnimation() }
        }
        // One font has no plain capitals, so it must not be used for words that have some.
        for (text, count) in [("NASA", 7.0), ("nasa", 8)] {
            store(["caption": text])
            let (view, window) = startedView(viewClass, size: NSSize(width: 640, height: 480))
            check(statistics(view)["bundledFonts"] == count, "caption: \(text) in \(count) fonts")
            withExtendedLifetime(window) { view.stopAnimation() }
        }
        // U+1ABF is a mark that no font on this Mac has. The letter below it stays.
        store(["caption": "a\u{1ABF}b नमस्ते कि\u{1ABF}"])
        let marked = startedView(viewClass, size: NSSize(width: 1280, height: 720))
        skip(marked.0, to: 70)
        check(marked.0.value(forKey: "captionText") as? String == "ab नमस्ते कि", "caption: only the mark is left out, \(marked.0.value(forKey: "captionText") ?? "")")
        withExtendedLifetime(marked.1) { marked.0.stopAnimation() }
        // A joiner alone has no ink, and an emoji has no outline but can be seen.
        for (text, letters) in [("\u{200D}", 0.0), ("\u{200C}\u{200C}", 0), ("🕰", 1), ("a\u{200D}b", 2)] {
            store(["caption": text])
            let (view, window) = startedView(viewClass, size: NSSize(width: 640, height: 480))
            skip(view, to: 70)
            let found = statistics(view)["captionLetters", default: -1], skull = statistics(view)["showsSkull"]
            view.perform(NSSelectorFromString("removeRain"))
            let with = brightness(capture(view), x: 0..<1, y: 0..<1)
            view.perform(NSSelectorFromString("removeCaption"))
            let without = brightness(capture(view), x: 0..<1, y: 0..<1)
            check(found == letters && skull == 1 && (with != without) == (letters > 0), "caption: \(text.unicodeScalars.map { String($0.value, radix: 16) }) has \(found) letters")
            withExtendedLifetime(window) { view.stopAnimation() }
        }
        // U+0378 is not assigned, so no font can have it.
        store(["caption": "a\u{378}b"])
        let (view, window) = startedView(viewClass, size: NSSize(width: 1280, height: 720))
        skip(view, to: 70)
        check(view.value(forKey: "captionText") as? String == "a b", "caption: characters that no font has are left out")
        withExtendedLifetime(window) { view.stopAnimation() }
        store(nil)
    }

    // MARK: - Sleep, displays, starting and stopping

    private static func threads() -> Int {
        var list: thread_act_array_t?, count = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return -1 }
        for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
        return Int(count)
    }

    private static func frames(_ view: NSView) -> Double {
        let numbers = statistics(view)
        return numbers["frames", default: 0] + numbers["fallbackFrames", default: 0]
    }

    private static func paints(_ view: NSView) -> Double { statistics(view)["paints", default: -1] }

    /// Whether the last paint is still there. Rendering the layer to look at it would paint again;
    /// that a paint shows rain is checked wherever Core Text draws.
    private static func shown(_ view: NSView) -> Bool { view.layer?.contents != nil && statistics(view)["usesMetal"] == 0 }

    private static func lifecycle(_ viewClass: ScreenSaverView.Type) {
        let (view, window) = startedView(viewClass, size: NSSize(width: 1280, height: 720))
        let workspace = NSWorkspace.shared.notificationCenter
        func draws(for seconds: Double = 0.5) -> Bool {
            let before = frames(view)
            run(for: seconds)
            return frames(view) > before
        }

        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        run(for: 0.2)
        let time = statistics(view)["time", default: 0]
        check(!draws(for: 1), "sleep: nothing is drawn")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        check(draws(), "sleep: drawing again after waking")
        check(statistics(view)["time", default: 99] - time < 1.2, "sleep: the show goes on where it was")
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        run(for: 4)
        check(draws(), "sleep: goes on by itself if nobody says that the displays woke up")
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(hasExpectedRenderer(view), "sleep: with the expected renderer")

        view.setValue(1, forKey: "testDisplaySleeps")
        run(for: 0.2)
        check(!draws(for: 1), "sleep: noticed although nobody said so")
        view.setValue(nil, forKey: "testDisplaySleeps")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        check(draws(), "sleep: and over as soon as the displays wake")
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        // Stopped during sleep, but awake again before Metal is freed.
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        let before = paints(view)
        view.stopAnimation()
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        for _ in 0..<30 { view.displayIfNeeded(); run(for: 0.1) }
        check(paints(view) - before == 1 && shown(view), "sleep: one still picture is enough, \(paints(view) - before)")
        view.startAnimation()
        run(for: 0.3)
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }

        let stalled = statistics(view)["time", default: 0]
        Thread.sleep(forTimeInterval: 3)
        run(for: 0.2)
        check(statistics(view)["time", default: 0] - stalled > 3, "stall: the show keeps to the clock when the Mac is busy")

        // Neither new options nor a renderer that gets ready may draw while nobody can see it.
        let fresh = newView(viewClass, size: NSSize(width: 640, height: 480))
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        let asleep = [view, fresh.0].map { frames($0) + paints($0) }
        store(["color": "red"])
        run(for: 1.5)
        check([view, fresh.0].map { frames($0) + paints($0) } == asleep, "sleep: new options and a new renderer wait")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        run(for: 0.5)
        check(isRed(view) && isRed(fresh.0), "sleep: the new options are there after waking")
        fresh.0.stopAnimation()
        store(nil)
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }

        // A display comes and goes, and another changes its size.
        let second = startedView(viewClass, size: NSSize(width: 800, height: 600))
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        second.0.removeFromSuperview()
        run(for: 0.2)
        let gone = frames(second.0)
        check(draws() && frames(second.0) == gone && !second.0.isAnimating, "displays: one goes, the other draws on")
        window.setContentSize(NSSize(width: 1000, height: 1400))
        view.setFrameSize(NSSize(width: 1000, height: 1400))
        check(draws() && hasExpectedRenderer(view), "displays: goes on after a new resolution")
        let third = startedView(viewClass, size: NSSize(width: 640, height: 480))
        check(draws() && third.0.isAnimating, "displays: a new one joins")
        third.0.stopAnimation()

        for _ in 0..<5 { view.stopAnimation(); view.startAnimation(); run(for: 0.1) }
        let threadsBefore = threads(), memoryBefore = processUsage().megabytes
        for round in 0..<60 {
            view.stopAnimation()
            if round % 20 == 0 { run(for: 2.3) }  // Long enough to free Metal as well.
            view.startAnimation()
            run(for: 0.05)
        }
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(hasExpectedRenderer(view) && draws(), "60 restarts: still drawing")
        let (threadsAfter, memoryAfter) = (threads(), processUsage().megabytes)
        check(threadsAfter <= threadsBefore + 4 && memoryAfter < memoryBefore + 40,
              "60 restarts: \(threadsBefore) threads became \(threadsAfter), \(Int(memoryBefore)) MB became \(Int(memoryAfter))")
        // Stopped while the displays sleep: the still picture has to wait as well.
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        view.setValue(1, forKey: "testDisplaySleeps")
        let unseen = paints(view)
        view.stopAnimation()
        view.needsDisplay = true
        view.displayIfNeeded()
        run(for: 3.5)
        check(paints(view) == unseen && statistics(view)["usesMetal"] == 0, "sleep: a stop draws nothing either")
        // Awake, but nobody says so: the picture comes back when AppKit asks for it.
        view.setValue(nil, forKey: "testDisplaySleeps")
        view.needsDisplay = true
        view.displayIfNeeded()
        check(paints(view) == unseen + 1 && shown(view), "sleep: a stopped view finds out by itself that it can be seen")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        run(for: 1)
        view.displayIfNeeded()
        // The still picture follows now, or a stopped view would be black.
        let late = paints(view)
        check(late - unseen == 1 && shown(view), "sleep: and has its one still picture, \(late - unseen)")
        run(for: 1)
        check(paints(view) == late, "sleep: and nothing after that")
        view.setValue(1, forKey: "testDisplaySleeps")
        view.needsDisplay = true
        view.displayIfNeeded()
        check(paints(view) == late, "sleep: not even when AppKit asks and nobody said that the display sleeps")
        view.setValue(nil, forKey: "testDisplaySleeps")
        view.startAnimation()
        run(for: 0.5)
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(draws() && hasExpectedRenderer(view), "sleep: a new start draws again")

        let painted = paints(view)
        view.stopAnimation()
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        run(for: 2.5)
        // One still picture takes the place of Metal, because the host may keep showing a stopped view.
        let still = paints(view)
        check(still - painted == (expectsMetal ? 1 : 0) && shown(view), "stopped: a still picture is left, \(still - painted)")
        // Stopped before Metal has shown anything: the picture of Core Text is there already.
        let early = newView(viewClass, size: NSSize(width: 640, height: 480))
        for _ in 0..<500 where statistics(early.0)["usesMetal"] != 1 && expectsMetal { run(for: 0.01) }
        early.0.needsDisplay = true
        early.0.displayIfNeeded()
        let first = paints(early.0), showedMetal = statistics(early.0)["showsMetal"] == 1
        check(!expectsMetal || statistics(early.0)["usesMetal"] == 1 && !showedMetal && early.0.layer?.contents != nil,
              "stopped early: Metal is there and has shown nothing yet")
        early.0.stopAnimation()
        run(for: 2.5)
        check(!showedMetal && paints(early.0) == first && shown(early.0), "stopped early: keeps the picture it has, \(paints(early.0) - first)")

        store(["color": "red"])
        store(nil)
        check(paints(view) == still, "stopped: new options draw nothing")
        // Without Metal the last frame may have asked for a picture that AppKit has not drawn yet.
        view.displayIfNeeded()
        // The displays sleep and wake again: the picture is still there. If it had to go meanwhile, it comes back once.
        // At first the display may still seem awake after the announcement.
        for (isRefused, sleeps) in [(false, 1), (true, 1), (true, 0)] {
            let earlier = paints(view)
            workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
            view.setValue(sleeps, forKey: "testDisplaySleeps")
            if isRefused { view.needsDisplay = true }
            view.displayIfNeeded()
            view.setValue(nil, forKey: "testDisplaySleeps")
            let count = paints(view)
            check(count == earlier, "stopped: no picture during the sleep, \(sleeps)")
            workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
            view.displayIfNeeded()
            run(for: 0.3)
            check(paints(view) - count == (isRefused ? 1 : 0), "stopped: \(paints(view) - count) pictures after another sleep, \(isRefused)")
        }
        let usage = processUsage().cpuSeconds
        check(!draws(for: 2) && !view.isAnimating, "stopped: no more frames, not even after waking")
        check(processUsage().cpuSeconds - usage < 0.1, "stopped: no work left, \(processUsage().cpuSeconds - usage) s of CPU time in 2 s")
        check(statistics(view)["usesMetal"] == 0, "stopped: Metal is freed")
    }
}
