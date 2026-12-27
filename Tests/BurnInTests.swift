// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Darwin

// Whether things move enough to spare the screen, and gently enough not to be seen.

@MainActor
enum BurnInTests {
    static func expect(_ condition: Bool, _ message: String, line: Int = #line) {
        RainSimulationTests.expect(condition, message, line: line)
    }

    static func run() {
        placesAreBalanced()
        for start in [0.0, 24.0, 72.0, 720.0] { movesGently(hours: start) }
        rainCoversTheView()
        displaysAgree()
        captionSettles()
        lateSkullIsWhole()
        offMeansStill()
        showsKeepTime()
    }

    static func showsKeepTime() {
        let show = Show(styleSeed: 1)
        // Two displays, one with frames that come late, and a clock that never goes back.
        for frame in 0..<600 {
            show.advance(to: 100 + Double(frame) / 60)
            if frame % 40 == 0 { show.advance(to: 100 + Double(frame) / 60 - 0.01) }
        }
        expect(abs(show.time - 599.0 / 60) < 1e-9, "two displays do not make it faster, \(show.time)")
        show.advance(to: 100 + 599.0 / 60 + 4)
        expect(abs(show.time - 599.0 / 60 - 4) < 1e-9, "a busy Mac does not hold it up, \(show.time)")
        show.pause()
        show.advance(to: 9000)
        expect(abs(show.time - 599.0 / 60 - 4) < 1e-9, "sleep does not count")
        var stalled = SkullTests.makeScene(settings: settings), steady = stalled
        SkullTests.skip(&steady, to: 75)
        SkullTests.skip(&stalled, to: 50)
        stalled.step(by: 25, to: 75)
        SkullTests.skip(&steady, to: 76)
        stalled.step(by: 1, to: steady.time)
        expect(stalled.skull?.style == steady.skull?.style && stalled.skull?.place.areaX == steady.skull?.place.areaX, "a stalled display catches up")
        let (one, two) = (SkullTests.light(steady).cells, SkullTests.light(stalled).cells)
        expect(abs(one - two) < one / 5, "with a complete skull, \(two) against \(one)")
    }

    static let settings = RainOptions().settings

    static func placesAreBalanced() {
        for seed in UInt64(0)..<20 {
            var sum = SIMD2(0.0, 0.0), squares = [Int](repeating: 0, count: 25)
            for appearance in 0..<1000 {
                // At a time when the drift is nowhere in particular.
                let drift = BurnInProtection.place(appearance: 0, seed: seed, time: 1e5), other = BurnInProtection.place(appearance: 1, seed: seed, time: 1e5)
                let middle = SIMD2((drift.x + other.x) / 2, (drift.y + other.y) / 2)
                let place = BurnInProtection.place(appearance: appearance, seed: seed, time: 1e5)
                expect((place.x * place.x + place.y * place.y).squareRoot() <= 1, "never further than the range")
                let offset = SIMD2(place.x, place.y) - middle
                sum += offset
                // Five rings of the same area, and five sides.
                let far = (offset.x * offset.x + offset.y * offset.y) / 0.64, angle = atan2(offset.y, offset.x) / (2 * .pi) + 0.5
                squares[min(4, Int(far * 5)) * 5 + min(4, Int(angle * 5))] += 1
            }
            expect(abs(sum.x) < 1e-6 && abs(sum.y) < 1e-6, "the middle of all places is the middle, not \(sum / 1000)")
            expect(squares.allSatisfy { (30...50).contains($0) }, "all places get the same share: \(squares)")
        }
    }

    private static func middleX(_ place: SkullPlace) -> Double {
        let box = SkullTests.map!.silhouette
        return place.areaX + (box.left + box.right) / 2 * place.areaWidth
    }

    /// Also after the show has run for a month.
    static func movesGently(hours: Double) {
        for (width, height) in [(1920.0, 1080.0), (1080, 1920), (3440, 1440)] {
            var scene = SkullTests.makeScene(settings: settings, width: width, height: height)
            scene.jump(to: hours * 3600)
            scene.step(by: 1.0 / 60)
            var last = scene, seen = 0
            for _ in 0..<60 * 310 {
                scene.step(by: 1.0 / 60)
                expect(abs(scene.time - last.time - 1.0 / 60) < 1e-8, "\(hours) h: time goes on evenly")
                for (layer, before) in zip(scene.layers, last.layers) {
                    let now = layer.center(column: 3, row: 3), then = before.center(column: 3, row: 3)
                    expect(abs(now.x - then.x) < 0.002 && abs(now.y - then.y) < 0.002, "\(hours) h: the rain moves by less than a tenth of a point per second")
                }
                if let place = scene.skull?.place, let before = last.skull?.place, scene.skull?.appearance == last.skull?.appearance {
                    seen += 1
                    let way = SIMD2(place.areaX - before.areaX, place.areaY - before.areaY)
                    expect(abs(way.x) < 0.001 && abs(way.y) < 0.001, "\(hours) h: the skull moves by less than a tenth of a point per second")
                    expect(scene.skull!.now >= last.skull!.now && scene.skull!.now - last.skull!.now < 0.0168, "\(hours) h: the skull's clock is even")
                    expect(abs(scene.skull!.yaw - last.skull!.yaw) < 0.01, "\(hours) h: it turns evenly")
                    if let caption = scene.caption, let earlier = last.caption {
                        expect(abs(caption.centerY - earlier.centerY - way.y) < 1e-9 && abs(caption.centerX - earlier.centerX - (middleX(place) - middleX(before))) < 1e-9,
                               "\(hours) h: the caption moves together with the skull")
                    }
                    let box = SkullTests.map!.silhouette, middle = (box.left + box.right) / 2 * place.areaWidth + place.areaX
                    expect(abs(middle - width / 2) <= 0.01 * min(width, height) + 0.01, "\(hours) h: at most a hundredth from the middle")
                    expect(place.areaY + box.top * place.areaHeight > 0, "nothing leaves the screen at the top")
                }
                if let caption = scene.caption {
                    expect(caption.centerY + caption.size < height, "nothing leaves the screen at the bottom")
                    if let before = last.caption { expect(abs(caption.light - before.light) < 0.002, "\(hours) h: the caption does not jump in brightness") }
                }
                last = scene
            }
            expect(seen > 60 * 100, "\(hours) h: the skull was there, \(seen)")
        }
    }

    static func rainCoversTheView() {
        for (width, height) in [(1920.0, 1080.0), (1080, 1920), (3440, 1440)] {
            var scene = SkullTests.makeScene(settings: settings, width: width, height: height)
            var lowest = SIMD2(1.0, 1.0), highest = SIMD2(0.0, 0.0)
            for minute in 0..<300 {
                scene.jump(to: Double(minute) * 60)
                scene.step(by: 0.1)
                for layer in scene.layers {
                    let first = layer.center(column: 0, row: 0), last = layer.center(column: layer.rain.columns - 1, row: layer.rain.rows - 1)
                    let half = SIMD2(layer.cellWidth, layer.cellHeight) / 2
                    expect(first.x - half.x <= 0.01 && first.y - half.y <= 0.01 && last.x + half.x >= width - 0.01 && last.y + half.y >= height - 0.01,
                           "minute \(minute): no empty edge")
                    lowest = pointwiseMin(lowest, SIMD2(layer.shift.x, layer.shift.y))
                    highest = pointwiseMax(highest, SIMD2(layer.shift.x, layer.shift.y))
                }
            }
            expect(lowest.x < 0.05 && lowest.y < 0.05 && highest.x > 0.95 && highest.y > 0.95, "the sheets move over a whole cell, \(lowest) to \(highest)")
        }
    }

    static func displaysAgree() {
        // Another size and another rain, but the same style seed. One font, because each display picks its own.
        let font = [SkullTests.shapes[0]]
        var one = SkullTests.makeScene(settings: settings, width: 1920, height: 1080, seed: 1, shapes: font)
        var two = SkullTests.makeScene(settings: settings, width: 3840, height: 2160, seed: 2, shapes: font)
        func shifts(_ scene: RainScene) -> [Double] { scene.layers.flatMap { [$0.shift.x, $0.shift.y] } }
        for appearance in 0..<20 {
            let start = 54.0 + 243 * Double(appearance / 3) + 71 * Double(appearance % 3)
            one.jump(to: start - 2)
            two.jump(to: start - 2)
            SkullTests.skip(&one, to: start - 1)
            SkullTests.skip(&two, to: start - 1)
            expect(one.skull == nil && shifts(one) == shifts(two) && shifts(one).contains { $0 > 0 }, "the same shift of the plain rain")
            SkullTests.skip(&one, to: start + 20)
            SkullTests.skip(&two, to: start + 20)
            guard let first = one.skull?.place, let second = two.skull?.place else {
                expect(false, "both show skull \(appearance)")
                continue
            }
            expect(abs(first.areaX * 2 - second.areaX) < 1e-6 && abs(first.areaY * 2 - second.areaY) < 1e-6, "the same place on all displays")
            expect(shifts(one) == shifts(two), "the same shift of the rain")
        }
    }

    /// A display that comes late may begin with a skull that is already going. Drops put cells out now, not long ago.
    static func lateSkullIsWhole() {
        var options = RainOptions()
        options.styles = [.forceField]
        // Once as a new skull, and once after the Mac was stuck since the skull stood still.
        for start in [92.0, 80] {
            var scene = SkullTests.makeScene(options: options), gone = 0
            scene.jump(to: start)
            scene.step(by: 0.01)
            if start < 90 { scene.step(by: 12, to: 92) }
            for index in 0..<10 {
                let before = scene.skull?.cells ?? []
                scene.step(by: RainSimulation.maximumStep)
                for (cell, earlier) in zip(scene.skull?.cells ?? [], before) where cell.out < earlier.out {
                    gone += 1
                    expect(cell.out > 37.5, "from \(start) s, step \(index): a cell went out at \(cell.out)")
                }
            }
            let settings = scene.settings.skull, seen = Double(scene.skull?.now ?? 0)
            expect(gone > 0 && seen > settings.forming + settings.held, "drops put cells out, \(gone) until \(seen)")
            // Also in the first step, which had nothing to compare with.
            let early = (scene.skull?.cells ?? []).filter { $0.out < 36 }.count
            expect(early == 0, "from \(start) s: \(early) cells went out before the skull began to go")
        }
    }

    static func captionSettles() {
        var scene = SkullTests.makeScene(settings: settings)
        SkullTests.skip(&scene, to: 72)
        expect(scene.caption?.light == 1, "bright while it is read")
        SkullTests.skip(&scene, to: 83)
        expect(abs((scene.caption?.light ?? 0) - 0.75) < 1e-9, "darker after that, \(scene.caption?.light ?? 0)")
        SkullTests.skip(&scene, to: 92)
        expect(abs((scene.caption?.light ?? 0) - 0.75) < 1e-9, "and it stays so until it is gone")
    }

    static func offMeansStill() {
        var options = RainOptions()
        options.sparesScreen = false
        var scene = SkullTests.makeScene(options: options)
        SkullTests.skip(&scene, to: 62)
        let place = scene.skull?.place
        SkullTests.skip(&scene, to: 88)
        expect(place?.areaX == scene.skull?.place.areaX && place?.areaY == scene.skull?.place.areaY, "nothing moves")
        expect(scene.caption?.light == 1 && scene.layers.allSatisfy { $0.shift == (0, 0) }, "and nothing gets darker")
    }
}
