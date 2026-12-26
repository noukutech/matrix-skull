// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// Plain executable: XCTest and swift-testing need full Xcode, which this project does not require.
import Darwin

@main @MainActor
struct RainSimulationTests {
    static var failures = 0
    static var checks = 0

    static func expect(_ condition: Bool, _ message: String, line: Int = #line) {
        checks += 1
        if !condition {
            failures += 1
            print("FAIL line \(line): \(message)")
        }
    }

    static func make(columns: Int = 40, rows: Int = 30, seed: UInt64 = 7) -> RainSimulation {
        RainSimulation(columns: columns, rows: rows, glyphCount: 10, seed: seed)
    }

    static func snapshot(_ sim: RainSimulation) -> [Double] {
        (0..<sim.columns).flatMap { c in (0..<sim.rows).map { sim.brightness(column: c, row: $0) } }
    }

    static func headRow(_ sim: RainSimulation, column: Int) -> Int? {
        sim.headRow(column: column)
    }

    static func main() {
        firstFrameIsNotBlank()
        sameSeedGivesSameRain()
        differentSeedsDiffer()
        headsFallDownwards()
        trailFadesBehindHead()
        everyColumnKeepsRaining()
        brightnessAndGlyphsStayInRange()
        fadeIsSmooth()
        restingCharactersChange()
        litCellsMatchBrightness()
        densityChangesCoverage()
        sceneHasDepth()
        sceneCoversTheView()
        previewIsLighter()
        speedDoesNotDependOnFrameRate()
        speedSettingWorks()
        frameRateIsLimited()
        missedFramesAreNotCaughtUp()
        longPauseIsClamped()
        badTimeStepsAreIgnored()
        resizeKeepsExistingDropsAndFillsNewColumns()
        emptyAndInvalidSizesAreSafe()
        SkullTests.run()
        OptionsTests.run()
        BurnInTests.run()

        print("\(checks) checks, \(failures) failures")
        if failures > 0 { exit(1) }
    }

    static func firstFrameIsNotBlank() {
        expect(snapshot(make()).contains { $0 > 0 }, "rain should be visible before the first step")
    }

    static func sameSeedGivesSameRain() {
        var a = make(), b = make()
        for _ in 0..<100 { a.step(by: 0.03); b.step(by: 0.03) }
        expect(snapshot(a) == snapshot(b), "same seed should be reproducible")
    }

    static func differentSeedsDiffer() {
        expect(snapshot(make(seed: 1)) != snapshot(make(seed: 2)), "seeds should change the rain")
    }

    static func headsFallDownwards() {
        var sim = make()
        let before = (0..<sim.columns).map { headRow(sim, column: $0) }
        for _ in 0..<5 { sim.step(by: 0.05) }
        var moved = 0
        for c in 0..<sim.columns {
            guard let old = before[c], let new = headRow(sim, column: c) else { continue }
            expect(new >= old, "column \(c) moved up from \(old) to \(new)")
            if new > old { moved += 1 }
        }
        expect(moved > 0, "some heads should have moved down")
    }

    static func trailFadesBehindHead() {
        let sim = make()
        var seen = 0
        for c in 0..<sim.columns {
            guard let head = headRow(sim, column: c), head > 0 else { continue }
            seen += 1
            for r in 0..<head {
                expect(sim.brightness(column: c, row: r) <= sim.brightness(column: c, row: r + 1)
                    || sim.brightness(column: c, row: r) == 0, "trail should fade upwards")
            }
            if head + 1 < sim.rows {
                expect(sim.brightness(column: c, row: head + 1) == 0, "nothing below the head")
            }
        }
        expect(seen > 0, "need at least one visible head")
    }

    static func everyColumnKeepsRaining() {
        var sim = make()
        // Run past several full falls, then every column must still light up again.
        for _ in 0..<2_000 { sim.step(by: 0.05) }
        var lit = Set<Int>()
        for _ in 0..<1_000 {
            sim.step(by: 0.05)
            for c in 0..<sim.columns where headRow(sim, column: c) != nil { lit.insert(c) }
        }
        expect(lit.count == sim.columns, "only \(lit.count) of \(sim.columns) columns respawned")
    }

    static func brightnessAndGlyphsStayInRange() {
        var sim = make()
        for _ in 0..<500 {
            sim.step(by: 0.05)
            expect(snapshot(sim).allSatisfy { (0...1).contains($0) }, "brightness out of range")
            for c in 0..<sim.columns {
                for r in 0..<sim.rows where !(0..<10).contains(sim.glyph(column: c, row: r)) {
                    expect(false, "glyph out of range at \(c),\(r)")
                }
            }
        }
    }

    static func fadeIsSmooth() {
        // In a 60th of a second no trail cell may jump in brightness, apart from cells the head just entered.
        var sim = make()
        for _ in 0..<200 {
            let before = sim
            sim.step(by: 1.0 / 60)
            for c in 0..<sim.columns {
                for r in 0..<sim.rows {
                    let old = before.brightness(column: c, row: r), new = sim.brightness(column: c, row: r)
                    if old > 0 { expect(old - new >= 0 && old - new < 0.25, "jump from \(old) to \(new)") }
                }
            }
        }
    }

    static func restingCharactersChange() {
        var sim = make()
        var changed = 0
        for _ in 0..<60 {
            let before = sim
            sim.step(by: 1.0 / 60)
            for c in 0..<sim.columns {
                for r in 0..<sim.rows where before.headRow(column: c) != nil && r < before.headRow(column: c)! {
                    if before.glyph(column: c, row: r) != sim.glyph(column: c, row: r) { changed += 1 }
                }
            }
        }
        expect(changed > 5 && changed < 200, "\(changed) resting characters changed in one second")
    }

    static func litCellsMatchBrightness() {
        var sim = make()
        for _ in 0..<50 {
            sim.step(by: 0.07)
            var visited = 0
            sim.forEachLitCell { column, row, glyph, brightness, lead in
                visited += 1
                expect(brightness == sim.brightness(column: column, row: row), "brightness differs")
                expect(glyph == sim.glyph(column: column, row: row), "glyph differs")
                expect((0...1).contains(lead), "lead out of range")
                if lead == 1 { expect(row >= sim.headRow(column: column) ?? sim.rows - 1, "lead is not at the head") }
            }
            let lit = snapshot(sim).filter { $0 > 0 }.count
            expect(abs(visited - lit) <= sim.columns, "visited \(visited) of \(lit) lit cells")
            expect(visited >= lit, "missed lit cells")
        }
    }

    static func densityChangesCoverage() {
        func coverage(_ density: Double) -> Int {
            var sim = RainSimulation(columns: 200, rows: 40, glyphCount: 5, seed: 3, density: density)
            var lit = 0
            for _ in 0..<400 { sim.step(by: 0.05); lit += snapshot(sim).filter { $0 > 0 }.count }
            return lit
        }
        let sparse = coverage(0), full = coverage(1)
        expect(sparse > 0 && Double(full) > 1.5 * Double(sparse), "full \(full) against sparse \(sparse)")
    }

    static func makeScene(_ settings: RainSettings = .standard, width: Double = 1920, height: Double = 1080) -> RainScene {
        var scene = RainScene(settings: settings, glyphCount: 10, seed: 5)
        scene.resize(width: width, height: height)
        return scene
    }

    static func sceneHasDepth() {
        let layers = makeScene().layers
        expect(layers.count == 3, "expected three layers, got \(layers.count)")
        for (back, front) in zip(layers, layers.dropFirst()) {
            expect(back.cellHeight < front.cellHeight, "layers behind should be smaller")
            expect(back.brightness < front.brightness, "layers behind should be dimmer")
        }
    }

    static func sceneCoversTheView() {
        for (width, height) in [(296.0, 184.0), (1920, 1080), (3840, 2160), (1080, 1920), (1, 1)] {
            for layer in makeScene(width: width, height: height).layers {
                let last = layer.center(column: layer.rain.columns - 1, row: layer.rain.rows - 1)
                expect(last.x + layer.cellWidth / 2 >= width && last.y + layer.cellHeight / 2 >= height,
                       "\(width)x\(height) is not covered")
                expect(layer.center(column: 0, row: 0).x <= layer.cellWidth / 2, "gap on the left")
            }
        }
        expect(makeScene(width: 0, height: 0).layers.isEmpty, "an empty view has no layers")
    }

    static func previewIsLighter() {
        func cells(_ scene: RainScene) -> Int { scene.layers.reduce(0) { $0 + $1.rain.columns * $1.rain.rows } }
        let preview = makeScene(width: 296, height: 184)
        expect(!preview.layers.isEmpty, "the preview needs rain")
        expect(cells(preview) * 5 < cells(makeScene()), "the preview should do far less work")
        expect(cells(makeScene(width: 3840, height: 2160)) < cells(makeScene()) * 11 / 10, "4K should cost no more cells")
    }

    static func positions(_ scene: RainScene) -> [Int?] {
        scene.layers.flatMap { layer in (0..<layer.rain.columns).map { layer.rain.headRow(column: $0) } }
    }

    static func speedDoesNotDependOnFrameRate() {
        var slow = makeScene(), fast = makeScene()
        let start = positions(slow)
        for _ in 0..<15 { slow.step(by: 1.0 / 30) }
        for _ in 0..<30 { fast.step(by: 1.0 / 60) }
        var compared = 0
        for (a, b) in zip(positions(slow), positions(fast)) {
            guard let a, let b else { continue }
            compared += 1
            // A drop that restarted lands somewhere random; those are rare in half a second.
            if abs(a - b) > 1 { compared -= 10 }
        }
        let moved = zip(start, positions(slow)).filter { $0 != $1 }.count
        expect(moved > start.count / 3, "the rain should have moved")
        expect(compared > 100, "30 and 60 frames per second should fall equally far (\(compared))")
    }

    static func speedSettingWorks() {
        var quick = RainSettings.standard
        quick.speed = 2
        var a = makeScene(quick), b = makeScene()
        a.step(by: 0.05)
        b.step(by: 0.05); b.step(by: 0.05)
        let same = zip(positions(a), positions(b)).filter { $0 == $1 }.count
        expect(same > positions(a).count * 9 / 10, "double speed should match twice the time")
    }

    static func framesShown(limit: Double, callbacks: [Double]) -> [Double] {
        var limiter = FrameLimiter()
        return callbacks.filter { limiter.allowsFrame(at: $0, framesPerSecond: limit) }
    }

    static func frameRateIsLimited() {
        for host in [30.0, 60, 70, 75, 100, 120, 144, 240] {
            for limit in [30.0, 60] {
                // Ten seconds of callbacks, each up to 2 ms early or late as real timers are.
                var jitter = 0.0
                let callbacks = (0..<Int(host * 10)).map { index -> Double in
                    jitter = (jitter + 0.0013).truncatingRemainder(dividingBy: 0.004)
                    return 100 + Double(index) / host + jitter - 0.002
                }
                let rate = Double(framesShown(limit: limit, callbacks: callbacks).count) / 10
                expect(rate <= limit + 0.2, "\(host) Hz host gave \(rate) frames per second, limit \(limit)")
                expect(rate >= min(host, limit) * 0.95, "\(host) Hz host gave only \(rate) of \(limit)")
            }
        }
    }

    static func missedFramesAreNotCaughtUp() {
        let after = (0..<100).map { 105 + Double($0) / 1000 }
        let shown = framesShown(limit: 60, callbacks: [100] + after)
        expect(shown.count <= 8, "\(shown.count) frames in 0.1 s after a five-second pause")
    }

    static func longPauseIsClamped() {
        var a = makeScene(), b = makeScene()
        let start = positions(a)
        a.step(by: 3_600)
        b.step(by: RainSimulation.maximumStep)
        expect(positions(a) == positions(b), "waking from sleep should not jump the rain")
        expect(positions(a) != start, "a clamped step should still advance")
    }

    static func badTimeStepsAreIgnored() {
        var sim = make()
        let before = snapshot(sim)
        for bad in [-1, 0, Double.nan, -Double.infinity, Double.infinity] { sim.step(by: bad) }
        expect(snapshot(sim) == before, "invalid time steps should change nothing")
    }

    static func resizeKeepsExistingDropsAndFillsNewColumns() {
        var sim = make(columns: 10, rows: 30)
        let before = (0..<10).map { headRow(sim, column: $0) }
        sim.resize(columns: 60, rows: 30)
        expect(sim.columns == 60 && sim.rows == 30, "size should update")
        expect((0..<10).map { headRow(sim, column: $0) } == before, "existing columns should not jump")
        expect((10..<60).contains { headRow(sim, column: $0) != nil }, "new columns should have rain")
        sim.resize(columns: 5, rows: 8)
        expect(snapshot(sim).count == 40, "shrinking should work")
        for _ in 0..<200 { sim.step(by: 0.05) }
        expect(snapshot(sim).contains { $0 > 0 }, "rain should continue after shrinking")
    }

    static func emptyAndInvalidSizesAreSafe() {
        var sim = make(columns: 0, rows: 0)
        sim.step(by: 0.05)
        sim.resize(columns: -3, rows: -1)
        sim.step(by: 0.05)
        expect(sim.columns == 0 && sim.rows == 0, "negative sizes become empty")
        sim.resize(columns: 20, rows: 20)
        expect(snapshot(sim).contains { $0 > 0 }, "rain should appear once a real size arrives")
        expect(sim.brightness(column: 99, row: 0) == 0, "out of bounds is dark")
    }
}
