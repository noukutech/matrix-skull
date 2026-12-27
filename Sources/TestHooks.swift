// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import ScreenSaver

// What the test host can see and do inside the saver. Only `./build.sh test` and its relatives define TEST_HOOKS.
// Released copies must not have any of this: a test in BundleHost checks that they do not.
#if TEST_HOOKS
extension MatrixSkullView {
    /// The current frame as Metal draws it, or nil if Metal is not running.
    @objc(metalPictureWithScale:) func metalPicture(scale: NSNumber) -> NSBitmapImageRep? {
        picturesTaken += 1
        return metal?.image(of: scene, scale: scale.doubleValue).map { NSBitmapImageRep(cgImage: $0) }
    }

    /// Lets the show run ahead without drawing it.
    @objc(skipToTime:) func skip(to time: NSNumber) {
        scene.showsSkull = !isSmallerThanScreen
        scene.resize(width: bounds.width, height: bounds.height)
        while scene.time < time.doubleValue { scene.step(by: 1.0 / 30) }
        // Alone, so that other views of the test do not run ahead as well.
        show = Show(styleSeed: show.styleSeed, time: scene.time)
    }

    @objc var captionText: String { captions.fonts.text }
    @objc func removeCaption() { scene.removeCaption() }
    @objc func removeRain() { scene.removeRain() }

    /// Which renderer is running and what it has done.
    @objc var renderStatistics: [String: Double] {
        var result = [
            "usesMetal": 0, "showsMetal": showsMetal ? 1 : 0, "fallbackFrames": Double(fallbackFrames),
            "frames": Double(earlierFrames), "gpuSeconds": earlierGPUSeconds, "pictures": Double(picturesTaken), "paints": Double(paints),
            "time": scene.time, "display": Double(displayID ?? 0), "showsSkull": scene.skull == nil ? 0 : 1,
            "bundledFonts": Double(captions.fonts.bundledCount),
        ]
        if let skull = scene.skull {
            result["style"] = Double(skull.style.rawValue)
            result["skullCellPoints"] = skull.place.cellHeight
            result["skullX"] = skull.place.areaX
            result["skullY"] = skull.place.areaY
        }
        if let caption = scene.caption { result["font"] = Double(caption.font) }
        result["captionLetters"] = Double(scene.caption?.slots.count ?? 0)
        if let metal {
            let statistics = metal.statistics.withLock { $0 }
            result["usesMetal"] = 1
            result["frames"] = Double(earlierFrames + statistics.framesPresented)
            result["framesOnScreen"] = Double(statistics.framesOnScreen)
            result["gpuSeconds"] = earlierGPUSeconds + statistics.gpuSeconds
            result["pixelsWide"] = Double(metal.drawnPixelsWide)
            result["cellPixels"] = metal.drawnCellPixels
        }
        return result
    }
}
#endif
