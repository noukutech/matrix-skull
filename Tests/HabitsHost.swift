// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// What macOS and the host of the saver do now and then: hide views without a word, lose announcements, name no display.
import ScreenSaver

extension BundleHost {
    static func habits(_ viewClass: ScreenSaverView.Type) {
        restsWhileHidden(viewClass)
        restartsDuringSleep(viewClass)
        knowsItsDisplay(viewClass)
        findsOptionsByItself(viewClass)
        isNotFlooded(viewClass)
        keepsReadingOrder(viewClass)
    }

    /// The host may keep a view that it has dismissed, without stopping it.
    private static func restsWhileHidden(_ viewClass: ScreenSaverView.Type) {
        func work(_ view: ScreenSaverView) -> [Double] { ["frames", "fallbackFrames", "paints"].map { statistics(view)[$0, default: 0] } }
        let size = NSSize(width: 64, height: 64), (view, window) = newView(viewClass, size: size)
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        run(for: 2)
        check(window.occlusionState.contains(.visible), "hidden: the view can be seen first")
        // New options must not start it again either, neither at once nor later.
        store(["color": "red"], tells: false)
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: nil) { _ in
            MainActor.assumeIsolated { _ = view.perform(NSSelectorFromString("optionsChanged:"), with: nil) }
        }
        window.orderOut(nil)
        run(for: 1)
        let (new, newWindow) = newView(viewClass, size: size, display: 2)
        run(for: 0.3)
        let newTime = statistics(new)["time", default: 99]
        check(newTime < 0.8, "hidden: another display does not join it after new options, \(newTime)")
        withExtendedLifetime(newWindow) { new.stopAnimation() }
        run(for: 6)
        NotificationCenter.default.removeObserver(observer)
        store(["color": "amber"])
        run(for: 0.5)
        let before = work(view), time = statistics(view)["time", default: -1]
        run(for: 2)
        check(work(view) == before && statistics(view)["usesMetal"] == 0, "hidden: no work after a while, \(before) \(work(view))")
        window.orderFrontRegardless()
        run(for: 0.3)
        check(work(view) != before, "hidden: goes on as soon as it can be seen")
        for _ in 0..<50 where !hasExpectedRenderer(view) { run(for: 0.1) }
        check(hasExpectedRenderer(view) && statistics(view)["time", default: -1] > time, "hidden: with the usual renderer")
        // The window stays, but the view in it is hidden, also when it starts.
        view.isHidden = true
        view.stopAnimation()
        view.startAnimation()
        run(for: 6)
        let resting = work(view)
        run(for: 1)
        check(work(view) == resting && statistics(view)["usesMetal"] == 0, "hidden: nor does a hidden view work in a visible window")
        view.isHidden = false
        run(for: 0.3)
        check(work(view) != resting, "hidden: until it is shown again")
        store(nil)
        // One that was never visible may be on a display that does not say so.
        view.stopAnimation()
        let (unseen, unseenWindow) = newView(viewClass, size: size, display: 4)
        run(for: 7)
        let earlier = work(unseen)
        run(for: 1)
        check(work(unseen) != earlier, "hidden: a view that was never called visible keeps drawing")
        // Nor does it lose touch with a display that comes later.
        let (late, lateWindow) = newView(viewClass, size: size, display: 5)
        run(for: 0.3)
        let times = [unseen, late].map { statistics($0)["time", default: -1] }
        check(times[0] > 7 && abs(times[0] - times[1]) < 0.05, "hidden: a late display joins one that was never called visible, \(times)")
        withExtendedLifetime(lateWindow) { late.stopAnimation() }
        withExtendedLifetime((window, unseenWindow)) { [view, unseen].forEach { $0.stopAnimation() } }
    }

    /// Right after the announcement of sleep the display may still seem awake. A new start must not believe that.
    private static func restartsDuringSleep(_ viewClass: ScreenSaverView.Type) {
        let (view, window) = startedView(viewClass, size: NSSize(width: 64, height: 64)), workspace = NSWorkspace.shared.notificationCenter
        view.setValue(0, forKey: "testDisplaySleeps")
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        let before = ["frames", "paints"].map { statistics(view)[$0, default: 0] }
        view.stopAnimation()
        view.startAnimation()
        view.needsDisplay = true
        view.displayIfNeeded()
        run(for: 1)
        let after = ["frames", "paints"].map { statistics(view)[$0, default: 0] }
        // One frame may have been on its way to the display.
        check(after[1] == before[1] && after[0] <= before[0] + 3, "sleep: a new start waits as well, \(before) \(after)")
        run(for: 4)
        check(statistics(view)["paints", default: 0] > after[1], "sleep: but not for good if nobody announces that it is over")
        withExtendedLifetime(window) { view.stopAnimation() }
    }

    /// As macOS sometimes hands them out on further displays.
    private final class WindowWithoutScreen: NSWindow {
        override var screen: NSScreen? { nil }
    }

    private static func knowsItsDisplay(_ viewClass: ScreenSaverView.Type) {
        guard let main = NSScreen.main, let view = viewClass.init(frame: NSRect(x: 0, y: 0, width: 64, height: 64), isPreview: false) else {
            return check(false, "displays: there is one")
        }
        let frame = NSRect(origin: main.visibleFrame.origin, size: view.frame.size)
        let window = WindowWithoutScreen(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        let number = main.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        check(statistics(view)["display"] == number?.doubleValue, "displays: found by the place of the window, \(statistics(view)["display"] ?? -1)")
    }

    /// macOS may lose the announcement of new options.
    private static func findsOptionsByItself(_ viewClass: ScreenSaverView.Type) {
        let (view, window) = startedView(viewClass, size: NSSize(width: 64, height: 64))
        store(["color": "red"], tells: false)
        run(for: 12)
        let time = statistics(view)["time", default: 99]
        check(time < 11, "options: found without an announcement, \(time)")
        withExtendedLifetime(window) { view.stopAnimation() }
        store(nil)
    }

    /// The invisible mark puts the colon to the right of the Latin letters.
    private static func keepsReadingOrder(_ viewClass: ScreenSaverView.Type) {
        let mark = "שלום (ABC)\u{200E}: 123", noMark = "שלום (ABC): 123"
        let columns = [mark, mark, noMark].map { text -> [Int] in
            store(["caption": text, "sparesScreen": false])
            let (view, window) = startedView(viewClass, size: NSSize(width: 1280, height: 720))
            skip(view, to: skullStart(0) + 20)
            check(view.value(forKey: "captionText") as? String == text, "caption: \(text.debugDescription) keeps its marks")
            view.perform(NSSelectorFromString("removeRain"))
            let both = capture(view)
            view.perform(NSSelectorFromString("removeCaption"))
            let alone = capture(view)
            withExtendedLifetime(window) { view.stopAnimation() }
            // How much of the caption is in each column.
            return (0..<both.pixelsWide).map { x in
                (0..<both.pixelsHigh).filter { y in
                    let place = y * both.bytesPerRow + x * both.bitsPerPixel / 8 + 1
                    return Int(both.bitmapData![place]) - Int(alone.bitmapData![place]) > 90
                }.count
            }
        }
        func difference(_ one: Int, _ other: Int) -> Int { zip(columns[one], columns[other]).map { abs($0 - $1) }.reduce(0, +) }
        let ink = columns[0].reduce(0, +)
        check(ink > 1000 && difference(0, 1) * 10 < ink && difference(0, 2) * 10 > ink,
              "caption: the mark changes the order, \(ink) pixels, \(difference(0, 1)) differ with the same text, \(difference(0, 2)) without the mark")
        store(nil)
    }

    /// On a small display the options scroll, and the buttons stay where they can be reached.
    static func scrollsWhenShort(_ sheet: NSWindow) {
        guard let content = sheet.contentView else { return }
        let size = content.frame.size
        sheet.setContentSize(NSSize(width: size.width, height: 360))
        content.layoutSubtreeIfNeeded()
        let buttons = controls(in: content).compactMap { $0 as? NSButton }.filter { ["Reset to Defaults", "Cancel", "OK"].contains($0.title) }
        check(content.frame.height == 360 && buttons.count == 3 && buttons.allSatisfy { content.bounds.contains($0.convert($0.bounds, to: content)) && $0.enclosingScrollView == nil },
              "options: the buttons stay on a small display, \(content.frame.height)")
        let first = controls(in: content).first { $0 is NSPopUpButton }, last = controls(in: content).last { $0.enclosingScrollView != nil }
        func isSeen(_ control: NSControl?) -> Bool { control.map { $0.visibleRect.contains($0.bounds) } ?? false }
        check(isSeen(first) && !isSeen(last), "options: begins at the top")
        last?.scrollToVisible(last?.bounds ?? .zero)
        check(isSeen(last) && !isSeen(first), "options: the last one can be scrolled into view")
        first?.scrollToVisible(first?.bounds ?? .zero)
        sheet.setContentSize(size)
        content.layoutSubtreeIfNeeded()
    }
}
