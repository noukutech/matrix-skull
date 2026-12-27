// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// What the options panel stores, and what the show makes of it. Run by RainSimulationTests.
import Foundation

@MainActor
enum OptionsTests {
    static func expect(_ condition: Bool, _ message: String, line: Int = #line) {
        RainSimulationTests.expect(condition, message, line: line)
    }

    static func run() {
        defaultsAreTheStandardLook()
        everythingComesBack()
        damagedValuesFallBack()
        textIsCleaned()
        timelineFollowsTheOptions()
        fewerStylesTakeTurns()
        nothingToShow()
        everyChoiceIsSafe()
        BundledFilesTests.run()
    }

    static func defaultsAreTheStandardLook() {
        var ours = RainOptions().settings
        expect(ours.protection != nil, "the screen is spared unless someone turns that off")
        ours.protection = nil
        let standard = RainSettings.standard
        expect(String(describing: ours) == String(describing: standard), "\(ours) should be \(standard)")
        // A list that is longer than there are styles did not come from the panel. It may be endless, so it is not even read.
        expect(RainOptions(stored: ["version": 1, "styles": Array(repeating: "swarm", count: 1000)]).styles == RainOptions().styles, "an endless list of styles is refused")
        expect(RainOptions(stored: nil) == RainOptions() && RainOptions(stored: [:]) == RainOptions(), "nothing stored means the defaults")
    }

    static let unusual: RainOptions = {
        var options = RainOptions()
        (options.speed, options.density, options.characterSize, options.color) = (.fast, .full, .extraLarge, .amber)
        (options.showsSkull, options.styles, options.showsCaption, options.sparesScreen) = (false, [.hologram, .swarm], false, false)
        (options.firstSkull, options.stay, options.gap, options.roundBreak) = (20, 120, 10, 600)
        options.caption = "Wake up, Neo …"
        return options
    }()

    static func everythingComesBack() {
        // Through a file, as the defaults do it.
        let data = try! PropertyListSerialization.data(fromPropertyList: unusual.stored, format: .binary, options: 0)
        let read = try! PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        expect(RainOptions(stored: read) == unusual, "\(RainOptions(stored: read)) should be \(unusual)")
    }

    static func damagedValuesFallBack() {
        for (key, bad) in unusual.stored.keys.flatMap({ key in
            ([7, -1, 1e300, "?", "", Data([1]), [String](), ["?"], [3], Date(), ["a": 1]] as [Any]).map { (key, $0) }
        }) {
            var stored = RainOptions().stored
            stored[key] = bad
            var expected = RainOptions()
            if key == "caption", let text = bad as? String {
                (expected.showsCaption, expected.caption) = (!text.isEmpty, text)
            }
            expect(RainOptions(stored: stored) == expected, "\(key) = \(bad) gave \(RainOptions(stored: stored))")
        }
        // In a file, 0 and 1 are not the same as no and yes.
        func read(_ change: [String: Any]) -> RainOptions {
            let data = try! PropertyListSerialization.data(
                fromPropertyList: unusual.stored.merging(change) { $1 }, format: .binary, options: 0)
            return RainOptions(stored: try! PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        }
        for number in [0, 1, 0.0, 1.0] as [Any] {
            let options = read(["showsSkull": number, "showsCaption": number, "sparesScreen": number])
            expect(options.showsSkull && options.showsCaption && options.sparesScreen, "\(number) is neither yes nor no")
            expect(options.speed == unusual.speed, "and the rest is still used")
        }
        expect(read(["version": true]) == RainOptions(), "yes is not a version")
        var future = unusual.stored
        future["version"] = 2
        expect(RainOptions(stored: future) == RainOptions(), "options of a later version may mean something else")
        future["version"] = nil
        expect(RainOptions(stored: future) == RainOptions(), "a version is needed")
    }

    static func textIsCleaned() {
        for (text, clean) in [
            ("  a \n\t b\u{0} ", "a b"), ("", ""), (" \n ", ""), (String(repeating: "x", count: 100), String(repeating: "x", count: 60)),
            (String(repeating: "x", count: 59) + " yz", String(repeating: "x", count: 59)), ("नमस्ते दुनिया", "नमस्ते दुनिया"),
            ("co\u{AD}op\u{200B}er\u{2060}ate\u{FEFF}", "cooperate"), ("\u{202E}abc\u{202C}", "abc"), ("שלום (ABC)\u{200E}: 1", "שלום (ABC)\u{200E}: 1"), ("مر \u{2067}(A)\u{2069}!", "مر \u{2067}(A)\u{2069}!"), ("می\u{200C}خواهم", "می\u{200C}خواهم"), ("👨‍👩‍👧 ok", "👨‍👩‍👧 ok"),
        ] { expect(RainOptions.clean(text) == clean, "\(text.debugDescription) became \(RainOptions.clean(text).debugDescription)") }
        for character in ["👨‍👩‍👧‍👦", "🧑🏽‍❤️‍💋‍🧑🏿", "🏴󠁧󠁢󠁳󠁣󠁴󠁿"] {
            let full = String(repeating: character, count: 60)
            expect(RainOptions.clean(full + character) == full && RainOptions(stored: ["version": 1, "caption": full]).caption == full,
                   "sixty times \(character) should stay")
        }
        let pile = "a" + String(repeating: "\u{301}", count: 100_000)
        expect(RainOptions.clean(pile).unicodeScalars.count <= 240, "a pile of accents should not get through")
        expect(RainOptions.clean(RainOptions.clean("  x  y ")) == "x y", "cleaning twice should change nothing")
    }

    /// Start of each stage in seconds, taken from a running show.
    static func timeline(_ options: RainOptions, seconds: Double, step: Double) -> [(time: Double, name: String)] {
        let skull = options.settings.skull
        var result: [(time: Double, name: String)] = [], last = "", scene = SkullTests.makeScene(options: options, width: 320, height: 240)
        while scene.time < seconds {
            scene.step(by: step)
            let (phase, appearance) = skull.phase(at: scene.time)
            let name = switch phase {
            case .rain: "rain"
            case .forming: "forming \(appearance)"
            case .held: "held \(appearance)"
            case .dissolving: "dissolving \(appearance)"
            }
            expect((scene.skull != nil) == (phase != .rain), "\(name): skull in the scene")
            if name != last { result.append((scene.time, name)) }
            last = name
        }
        return result
    }

    static func timelineFollowsTheOptions() {
        var quick = RainOptions()
        (quick.firstSkull, quick.stay, quick.gap, quick.roundBreak, quick.styles) = (20, 15, 10, 120, [.forceField, .swarm])
        // Also with slow frames.
        for (options, step) in [(RainOptions(), 1.0 / 30), (RainOptions(), 0.7), (quick, 1.0 / 30), (quick, 0.7)] {
            var expected: [(time: Double, name: String)] = [(0, "rain")], start = Double(options.firstSkull - 6)
            for appearance in 0..<3 * options.styles.count {
                expected.append((start, "forming \(appearance)"))
                expected.append((start + 6, "held \(appearance)"))
                expected.append((start + 6 + Double(options.stay), "dissolving \(appearance)"))
                expected.append((start + 11 + Double(options.stay), "rain"))
                let isLast = appearance % options.styles.count == options.styles.count - 1
                start += 11 + Double(options.stay) + Double(isLast ? options.roundBreak : options.gap)
            }
            let found = timeline(options, seconds: start - 1, step: step)
            expect(found.map(\.name) == expected.map(\.name), "stages in order, \(found)")
            for (one, other) in zip(found, expected) {
                expect(one.time - other.time > -0.001 && one.time - other.time <= step + 0.001, "\(one) should start at \(other.time)")
            }
        }
    }

    static func fewerStylesTakeTurns() {
        for seed in 0..<50 as Range<UInt64> {
            let two = (0..<20).map { SkullStyle.style(appearance: $0, seed: seed, of: [.forceField, .swarm]) }
            expect(!two.contains(.hologram) && zip(two, two.dropFirst()).allSatisfy { $0 != $1 }, "two styles should alternate, \(two)")
            expect((0..<9).allSatisfy { SkullStyle.style(appearance: $0, seed: seed, of: [.hologram]) == .hologram }, "one style is allowed")
        }
        // A single style is a whole round, so the longer break follows each time.
        var single = RainSettings.standard.skull
        single.styles = [.swarm]
        expect(single.phase(at: 154).phase == .rain && single.phase(at: 156).appearance == 1, "one style: next skull after 41 + 60 s")
    }

    static func nothingToShow() {
        var none = RainOptions(), silent = RainOptions()
        none.showsSkull = false
        silent.showsCaption = false
        silent.sparesScreen = false
        var scene = SkullTests.makeScene(options: none)
        SkullTests.skip(&scene, to: 70)
        expect(scene.skull == nil && scene.caption == nil, "without a skull there is only rain")
        scene = SkullTests.makeScene(options: silent, shapes: [CaptionShape(advance: 0, left: 0, bottom: 0, width: 0, height: 0)])
        SkullTests.skip(&scene, to: 70)
        guard let place = scene.skull?.place, let box = SkullTests.map?.silhouette else { return expect(false, "a skull was expected") }
        let middle = place.areaY + (box.top + box.bottom) / 2 * place.areaHeight
        expect(scene.caption == nil && abs(middle - 540) < 0.01, "without a caption the skull alone is in the middle, not at \(middle)")
    }

    static func everyChoiceIsSafe() {
        for speed in RainOptions.Speed.allCases {
            for density in RainOptions.Density.allCases {
                for size in RainOptions.CharacterSize.allCases {
                    for style in SkullStyle.allCases {
                        var options = RainOptions()
                        (options.speed, options.density, options.characterSize, options.styles) = (speed, density, size, [style])
                        var scene = SkullTests.makeScene(options: options, width: 1280, height: 720)
                        SkullTests.skip(&scene, to: 60.5)
                        let lit = SkullTests.light(scene).cells
                        expect(scene.skull?.style == style && lit > 3000, "\(speed), \(density), \(size), \(style): complete after a minute, \(lit)")
                    }
                }
            }
        }
    }
}
