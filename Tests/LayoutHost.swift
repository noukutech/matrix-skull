// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import QuartzCore
import ScreenSaver

/// Checks of the skull and the caption that measure the drawn picture instead of trusting the layout.
extension BundleHost {
    static func layout(_ viewClass: ScreenSaverView.Type) {
        dropsTheHiddenPicture(viewClass)
        incompleteFramesAreNotShown(viewClass)
        displaysAgreeOnTheStyle(viewClass)
        lateDisplayJoins(viewClass)
        habits(viewClass)
        isCentred(viewClass)
        staysNearTheMiddle(viewClass)
        renderersAgree(viewClass)
    }

    static func resizes(_ viewClass: ScreenSaverView.Type) {
        guard let view = viewClass.init(frame: NSRect(x: 0, y: 0, width: 300, height: 200), isPreview: false) else {
            return check(false, "resize: view instantiates")
        }
        let window = makeWindow(size: screenSize)
        window.contentView?.addSubview(view)
        view.startAnimation()
        for size in [NSSize(width: 1280, height: 720), NSSize(width: 600, height: 900), .zero, screenSize] {
            view.setFrameSize(size)
            run(for: 0.3)
            guard size != .zero else { continue }
            let image = capture(view)
            // The bottom right corner must be covered too, not only the old area.
            var lit = 0
            for x in (image.pixelsWide * 3 / 4)..<image.pixelsWide {
                for y in (image.pixelsHigh * 3 / 4)..<image.pixelsHigh
                where image.bitmapData![y * image.bytesPerRow + x * image.samplesPerPixel + 1] > 40 { lit += 1 }
            }
            check(lit > 50, "resize: rain fills \(Int(size.width))x\(Int(size.height))")
        }
        view.stopAnimation()
    }

    /// Moments of an appearance in which the skull looks straight ahead and the hologram has no glitch; see Skull and SkullRow.
    private static func frontalTime(appearance: Int) -> Double {
        let start = skullStart(appearance) + 12, half = Double.pi / 0.42
        // A plain loop, because some compilers take too long to find the types of a chain of closures.
        var time = (start / half).rounded(.up) * half
        while !(0.05..<0.95).contains((time * 0.37).truncatingRemainder(dividingBy: 1)) { time += half }
        return time
    }

    /// Bounds of everything brighter than a limit, in pixels from the top left.
    static func ink(_ image: NSBitmapImageRep, over limit: UInt8, rows: Range<Int>? = nil) -> CGRect? {
        var box = (left: Int.max, top: Int.max, right: -1, bottom: -1)
        for y in rows ?? 0..<image.pixelsHigh {
            let line = image.bitmapData! + y * image.bytesPerRow
            for x in 0..<image.pixelsWide {
                let pixel = line + x * image.samplesPerPixel
                guard max(pixel[0], pixel[1], pixel[2]) > limit else { continue }
                box = (min(box.left, x), min(box.top, y), max(box.right, x), max(box.bottom, y))
            }
        }
        guard box.right >= 0 else { return nil }
        return CGRect(x: box.left, y: box.top, width: box.right - box.left + 1, height: box.bottom - box.top + 1)
    }

    /// macOS may keep the view of one display for the next time and make a new one for another.
    static func displaysAgreeOnTheStyle(_ viewClass: ScreenSaverView.Type) {
        func agree(_ name: String, _ views: [ScreenSaverView]) {
            // Two different orders can begin alike, so look at nine skulls.
            let styles = (0..<9).map { appearance in
                views.map { view in
                    skip(view, to: skullStart(appearance) + 5)
                    return statistics(view)["style", default: -1]
                }
            }
            check(styles.allSatisfy { $0[0] >= 0 && $0[0] == $0[1] }, "styles: two displays agree, \(name), \(styles.map { $0.map { Int($0) } })")
        }
        let size = NSSize(width: 800, height: 600), (kept, keptWindow) = newView(viewClass, size: size)
        kept.setValue(1, forKey: "testDisplay")
        for order in ["kept view first", "new view first"] {
            kept.stopAnimation()
            run(for: 5.5)  // Longer than displays take to start together.
            if order == "kept view first" { kept.startAnimation() }
            let (new, newWindow) = newView(viewClass, size: size, display: 2)
            if order == "new view first" { kept.startAnimation() }
            agree(order, [kept, new])
            withExtendedLifetime(newWindow) { new.stopAnimation() }
        }
        // An earlier start, such as that of the preview, must not come between two displays.
        run(for: 5.5)
        kept.stopAnimation()
        kept.startAnimation()
        run(for: 4.7)
        let one = newView(viewClass, size: size, display: 2)
        run(for: 0.6)
        let other = newView(viewClass, size: size, display: 3)
        agree("some seconds after the preview", [one.0, other.0])
        withExtendedLifetime((keptWindow, one.1, other.1)) { [kept, one.0, other.0].forEach { $0.stopAnimation() } }
    }

    /// With the protection against burn-in, these are in different places, but not far from the middle.
    static func staysNearTheMiddle(_ viewClass: ScreenSaverView.Type) {
        for size in [NSSize(width: 1920, height: 1080), NSSize(width: 1080, height: 1920)] {
            let (view, window) = startedView(viewClass, size: size)
            var places: [CGPoint] = []
            for appearance in 0..<6 {
                skip(view, to: frontalTime(appearance: appearance))
                view.perform(NSSelectorFromString("removeRain"))
                let both = capture(view)
                view.perform(NSSelectorFromString("removeCaption"))
                guard let skull = ink(capture(view), over: 24),
                      let caption = ink(both, over: 80, rows: Int(skull.maxY + 20)..<both.pixelsHigh)
                else { return check(false, "protection: skull and caption are in the picture") }
                let place = CGPoint(x: caption.midX - size.width / 2, y: (skull.minY + caption.maxY - size.height) / 2)
                check(max(abs(place.x), abs(place.y)) <= 10.8 + 5, "protection: \(Int(size.width))x\(Int(size.height)): \(place) from the middle")
                places.append(place)
            }
            // Two may be in the same place by chance; BurnInTests checks that they spread evenly.
            let different = places.indices.filter { index in
                places[..<index].allSatisfy { max(abs($0.x - places[index].x), abs($0.y - places[index].y)) >= 1 }
            }.count
            check(different >= 4, "protection: six skulls in \(different) places")
            withExtendedLifetime(window) { view.stopAnimation() }
        }
    }

    /// A display that is connected while the show runs takes part in it. A view that nobody sees any more does not count.
    static func lateDisplayJoins(_ viewClass: ScreenSaverView.Type) {
        run(for: 5.5)  // Not together with an earlier test.
        let size = NSSize(width: 48, height: 48), (first, firstWindow) = newView(viewClass, size: size, display: 1)
        firstWindow.ignoresMouseEvents = true
        firstWindow.orderFrontRegardless()
        run(for: 6)
        check(firstWindow.occlusionState.contains(.visible), "displays: nothing covers the first one")
        let (late, lateWindow) = newView(viewClass, size: size, display: 2)
        run(for: 0.5)
        let times = [first, late].map { statistics($0)["time", default: -1] }
        check(times[0] > 6 && abs(times[0] - times[1]) < 0.05, "displays: a late one has the same time, \(times)")
        for appearance in 0..<9 {
            let both = [first, late].map { view in
                skip(view, to: skullStart(appearance) + 20)
                return ["style", "skullX"].map { statistics(view)[$0, default: -1] }
            }
            check(both[0][0] >= 0 && both[0][0] == both[1][0] && abs(both[0][1] - both[1][1]) < 0.001, "displays: and the same skull in the same place, \(both)")
        }
        // Again and again at once: each time from the beginning, although less than five seconds have passed.
        [first, late].forEach { $0.stopAnimation() }
        for _ in 0..<4 {
            late.stopAnimation()
            late.startAnimation()
            run(for: 2)
        }
        check((1.0..<3).contains(statistics(late)["time", default: 99]), "displays: quick restarts begin anew, \(statistics(late)["time", default: 99])")
        late.stopAnimation()
        first.startAnimation()
        for seconds in [2, 5.5] {
            first.stopAnimation()
            firstWindow.orderFrontRegardless()
            first.startAnimation()
            run(for: 1)
            firstWindow.orderOut(nil)
            run(for: seconds)
            let (new, newWindow) = newView(viewClass, size: size, display: 3)
            run(for: 0.3)
            let time = statistics(new)["time", default: 99]
            check(time < 1, "displays: a view hidden for \(seconds) s does not count, \(time)")
            withExtendedLifetime(newWindow) { new.stopAnimation() }
        }
        // A view that is moved goes on with its show, unless another display has begun a new one meanwhile.
        [first, late].forEach { $0.stopAnimation() }
        first.startAnimation()
        run(for: 2)
        first.removeFromSuperview()
        late.startAnimation()
        run(for: 0.3)
        firstWindow.contentView?.addSubview(first)
        run(for: 0.3)
        let moved = [first, late].map { statistics($0)["time", default: -1] }
        check(moved[0] > 0.3 && abs(moved[0] - moved[1]) < 0.05, "displays: a view that is put back joins, \(moved)")
        // New options reach both while something covers them.
        [firstWindow, lateWindow].forEach { $0.ignoresMouseEvents = true; $0.orderFrontRegardless() }
        run(for: 1)
        [firstWindow, lateWindow].forEach { $0.orderOut(nil) }
        run(for: 1)
        store(["color": "red"])
        run(for: 0.5)
        [firstWindow, lateWindow].forEach { $0.orderFrontRegardless() }
        run(for: 0.3)
        let changed = [first, late].map { statistics($0)["time", default: -1] }
        let styles = (0..<9).map { appearance in
            [first, late].map { view in
                skip(view, to: skullStart(appearance) + 5)
                return statistics(view)["style", default: -1]
            }
        }
        check(changed[0] < 3 && abs(changed[0] - changed[1]) < 0.05 && styles.allSatisfy { $0[0] == $0[1] },
              "displays: agree after new options while covered, \(changed) \(styles)")
        store(nil)
        [first, late].forEach { $0.stopAnimation() }
        // The host may start the views before they have their size, and not at the same moment.
        run(for: 5.5)
        let (small, smallWindow) = newView(viewClass, size: .zero, isFullScreen: false, display: 1)
        run(for: 1)
        let (tiny, tinyWindow) = newView(viewClass, size: .zero, isFullScreen: false, display: 2)
        run(for: 0.3)
        for view in [small, tiny] {
            view.setFrameSize(NSScreen.main?.frame.size ?? NSSize(width: 1920, height: 1080))
            run(for: 0.3)
        }
        let grown = [small, tiny].map { statistics($0)["time", default: -1] }
        let grownStyles = (0..<9).map { appearance in
            [small, tiny].map { view in
                skip(view, to: skullStart(appearance) + 5)
                return statistics(view)["style", default: -1]
            }
        }
        check(grown[0] > 1 && abs(grown[0] - grown[1]) < 0.05 && grownStyles.allSatisfy { $0[0] >= 0 && $0[0] == $0[1] },
              "displays: agree when they get their size late, \(grown) \(grownStyles)")
        withExtendedLifetime((smallWindow, tinyWindow)) { [small, tiny].forEach { $0.stopAnimation() } }
        // The host may also start both on one display and then move one.
        run(for: 5.5)
        let (stays, staysWindow) = newView(viewClass, size: size, display: 1)
        run(for: 1)
        let (moves, movesWindow) = newView(viewClass, size: size, display: 1)
        run(for: 0.3)
        moves.setValue(2, forKey: "testDisplay")
        run(for: 0.3)
        let both = [stays, moves].map { statistics($0)["time", default: -1] }
        let bothStyles = (0..<9).map { appearance in
            [stays, moves].map { view in
                skip(view, to: skullStart(appearance) + 5)
                return statistics(view)["style", default: -1]
            }
        }
        check(both[0] > 1 && abs(both[0] - both[1]) < 0.05 && bothStyles.allSatisfy { $0[0] >= 0 && $0[0] == $0[1] },
              "displays: agree when one moves to another display, \(both) \(bothStyles)")
        withExtendedLifetime((staysWindow, movesWindow)) { [stays, moves].forEach { $0.stopAnimation() } }
        // And while the other one is covered: they agree once both can be seen.
        run(for: 5.5)
        let (hidden, hiddenWindow) = newView(viewClass, size: size, display: 1)
        hiddenWindow.ignoresMouseEvents = true
        hiddenWindow.orderFrontRegardless()
        run(for: 1)
        hiddenWindow.orderOut(nil)
        run(for: 0.3)
        let (seen, seenWindow) = newView(viewClass, size: size, display: 1)
        seenWindow.ignoresMouseEvents = true
        seenWindow.orderFrontRegardless()
        run(for: 0.3)
        seen.setValue(2, forKey: "testDisplay")
        run(for: 0.3)
        let apart = [hidden, seen].map { statistics($0)["time", default: -1] }
        hiddenWindow.orderFrontRegardless()
        run(for: 1)
        let together = [hidden, seen].map { statistics($0)["time", default: -1] }
        let togetherStyles = (0..<9).map { appearance in
            [hidden, seen].map { view in
                skip(view, to: skullStart(appearance) + 5)
                return statistics(view)["style", default: -1]
            }
        }
        check(apart[0] - apart[1] > 0.5 && abs(together[0] - together[1]) < 0.05
                && togetherStyles.allSatisfy { $0[0] >= 0 && $0[0] == $0[1] },
              "displays: agree once both can be seen, \(apart) \(together) \(togetherStyles)")
        withExtendedLifetime((hiddenWindow, seenWindow)) { [hidden, seen].forEach { $0.stopAnimation() } }
        run(for: 5.5)
        let (preview, previewWindow) = newView(viewClass, size: size, isFullScreen: false, display: 1)
        run(for: 2)
        let (new, newWindow) = newView(viewClass, size: size, display: 2)
        run(for: 0.3)
        let time = statistics(new)["time", default: 99]
        check(time < 1, "displays: nor does a preview, \(time)")
        withExtendedLifetime((firstWindow, lateWindow, previewWindow, newWindow)) { [first, late, preview, new].forEach { $0.stopAnimation() } }
    }

    /// Skull and caption together must be in the middle of every kind of display, with every font.
    static func isCentred(_ viewClass: ScreenSaverView.Type) {
        store(["sparesScreen": false])
        defer { store(nil) }
        var fonts = Set<Double>(), styles = Set<Double>(), worst = (skull: 0.0, caption: 0.0, both: 0.0)
        for (size, scale) in [
            (NSSize(width: 1920, height: 1080), 2.0), (NSSize(width: 1512, height: 982), 2), (NSSize(width: 1920, height: 1080), 1),
            (NSSize(width: 3440, height: 1440), 1), (NSSize(width: 1080, height: 1920), 1), (NSSize(width: 1024, height: 768), 1),
        ] {
            let (view, window) = startedView(viewClass, size: size)
            for appearance in 0..<100 {
                // Fonts come at random, so the first display goes on until it has had them all.
                guard appearance < 3 || (size.width == 1920 && scale == 2 && fonts.count < 8) else { break }
                skip(view, to: frontalTime(appearance: appearance))
                guard appearance < 3 || !fonts.contains(statistics(view)["font", default: -1]) else { continue }
                view.perform(NSSelectorFromString("removeRain"))
                let numbers = statistics(view), cell = numbers["skullCellPoints", default: 0] * scale
                let both = capture(view, scale: scale)
                view.perform(NSSelectorFromString("removeCaption"))
                let alone = capture(view, scale: scale)
                fonts.insert(numbers["font", default: -1])
                styles.insert(numbers["style", default: -1])
                let name = "\(Int(size.width))x\(Int(size.height)) at \(Int(scale))x, font \(numbers["font", default: -1])"
                // The faint glow around the letters does not count as ink.
                guard let skull = ink(alone, over: 24),
                      let caption = ink(both, over: 110, rows: Int(skull.maxY + 2 * cell)..<both.pixelsHigh)
                else {
                    check(false, "centre: \(name): skull and caption are in the picture")
                    continue
                }
                let middle = (x: size.width * scale / 2, y: size.height * scale / 2)
                let off = (
                    skull: abs(skull.midX - middle.x) / cell, caption: abs(caption.midX - middle.x),
                    both: abs((skull.minY + caption.maxY) / 2 - middle.y) / cell)
                worst = (max(worst.skull, off.skull), max(worst.caption, off.caption), max(worst.both, off.both))
                if off.skull > 1 || off.caption > 1 || off.both > 1 {
                    check(false, "centre: \(name): skull \(off.skull) cells, caption \(off.caption) pixels, both \(off.both) cells off")
                }
            }
            withExtendedLifetime(window) { view.stopAnimation() }
        }
        check(fonts.count == 8 && styles.count == 3, "centre: measured all fonts and styles, \(fonts.count) and \(styles.count)")
        check(max(worst.skull, worst.caption, worst.both) <= 1, String(
            format: "centre: at most %.2f cells (skull), %.2f pixels (caption) and %.2f cells (height of both) off",
            worst.skull, worst.caption, worst.both))
    }

    /// Both renderers must draw every style alike at every stage, although one computes it on the GPU.
    static func renderersAgree(_ viewClass: ScreenSaverView.Type) {
        let size = NSSize(width: 1920, height: 1080), (view, window) = startedView(viewClass, size: size)
        for appearance in 0..<3 {
            for (stage, offset) in [("forming", 2.6), ("almost there", 4.9), ("held", 20), ("leaving", 37.6)] {
                skip(view, to: skullStart(appearance) + offset)
                view.perform(NSSelectorFromString("removeCaption"))
                view.perform(NSSelectorFromString("removeRain"))
                let metal = capture(view), paper = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: paper)
                let (one, other) = (blocks(metal), blocks(paper))
                let match = correlation(one, other), style = statistics(view)["style", default: -1]
                check(match > 0.9 && one.max()! > 5, "style \(Int(style)), \(stage): both renderers agree, \(match)")
            }
        }
        withExtendedLifetime(window) { view.stopAnimation() }
    }

    /// A frame without its caption or its swarm is worse than none: Core Text has to take over, and Metal comes back.
    static func incompleteFramesAreNotShown(_ viewClass: ScreenSaverView.Type) {
        store(["firstSkull": 20, "styles": ["swarm"], "caption": "Hi"])
        for (fault, time) in [("swarm", 15.0), ("caption", 26), ("raster", 26)] {
            // Large enough for a caption, and beside the windows of the other tests.
            let (view, window) = startedView(viewClass, size: NSSize(width: 100, height: 100))
            window.setFrameOrigin(NSPoint(x: 600, y: 0))
            window.ignoresMouseEvents = true
            window.orderFrontRegardless()
            // Without a frame from Metal on the screen first, there would be nothing to take over from.
            let earlier = statistics(view)["framesOnScreen", default: 0]
            for _ in 0..<50 where statistics(view)["framesOnScreen", default: 0] <= earlier || statistics(view)["showsMetal"] != 1 { run(for: 0.1) }
            check(statistics(view)["framesOnScreen", default: 0] > earlier && statistics(view)["showsMetal"] == 1, "\(fault) without memory: Metal draws before")
            setenv("MATRIXSKULL_METAL_FAULT", fault, 1)
            skip(view, to: time)
            for _ in 0..<20 where statistics(view)["showsMetal"] == 1 { run(for: 0.1) }
            check(statistics(view)["showsMetal"] == 0 && statistics(view)["showsSkull"] == 1, "\(fault) without memory: Core Text takes over")
            if fault != "swarm" {
                view.perform(NSSelectorFromString("removeRain"))
                let both = capture(view)
                view.perform(NSSelectorFromString("removeCaption"))
                check(pixels(both) != pixels(capture(view)), "\(fault) without memory: the caption is still drawn")
            }
            unsetenv("MATRIXSKULL_METAL_FAULT")
            for _ in 0..<30 where statistics(view)["showsMetal"] != 1 { run(for: 0.1) }
            check(statistics(view)["showsMetal"] == 1, "\(fault) without memory: Metal returns afterwards")
            window.orderOut(nil)
            view.stopAnimation()
        }
        store(nil)
    }

    /// Of an option that scrolls, the buttons below can only meet the part that shows.
    static func shown(_ control: NSControl, beside other: NSControl, in content: NSView) -> NSRect {
        let frame = control.convert(control.bounds, to: content).insetBy(dx: 2, dy: 2)
        guard let clip = control.enclosingScrollView?.contentView, other.enclosingScrollView == nil else { return frame }
        return frame.intersection(clip.convert(clip.bounds, to: content))
    }

    private static func blocks(_ image: NSBitmapImageRep) -> [Double] {
        (0..<36).flatMap { y in
            (0..<64).map { x in
                let mean = brightness(image, x: Double(x) / 64..<Double(x + 1) / 64, y: Double(y) / 36..<Double(y + 1) / 36)
                return mean.x + mean.y + mean.z
            }
        }
    }

    private static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let (meanA, meanB) = (a.reduce(0, +) / Double(a.count), b.reduce(0, +) / Double(b.count))
        var (ab, aa, bb) = (0.0, 0.0, 0.0)
        for (x, y) in zip(a, b) {
            ab += (x - meanA) * (y - meanB)
            aa += (x - meanA) * (x - meanA)
            bb += (y - meanB) * (y - meanB)
        }
        return ab / max(1e-9, (aa * bb).squareRoot())
    }

    /// The picture behind Metal takes as much memory as a screen. It must go while Metal draws, and be back before Metal fades.
    static func dropsTheHiddenPicture(_ viewClass: ScreenSaverView.Type) {
        let (view, window) = startedView(viewClass, size: NSSize(width: 48, height: 48))
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        run(for: 1)
        check(statistics(view)["showsMetal"] == 1 && view.layer?.contents == nil, "memory: no picture behind Metal")
        // Everything here happens on the main thread, which the compiler cannot see.
        final class Watched: @unchecked Sendable {
            let picture: CALayer
            var wasReady: Bool?
            init(_ picture: CALayer) { self.picture = picture }
        }
        for name in ["window hidden", "Metal stuck"] {
            guard let layer = view.layer, let metal = layer.sublayers?.last else { return check(false, "memory: Metal has a layer") }
            let watched = Watched(layer)
            let observation = metal.observe(\.opacity) { metal, _ in
                if metal.opacity < 1, watched.wasReady == nil { watched.wasReady = watched.picture.contents != nil }
            }
            if name == "Metal stuck" { setenv("MATRIXSKULL_METAL_FAULT", "dropped", 1) } else { window.orderOut(nil) }
            run(for: 1)
            observation.invalidate()
            check(watched.wasReady == true, "memory: the picture is back before Metal fades, \(name)")
            unsetenv("MATRIXSKULL_METAL_FAULT")
            window.orderFrontRegardless()
            run(for: 2)
        }
        window.orderOut(nil)
        view.stopAnimation()
    }
}
