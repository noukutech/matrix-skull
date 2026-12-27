// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Foundation

/// What the options panel lets people choose. Anything missing, damaged or unknown falls back to the default.
struct RainOptions: Equatable {
    enum Speed: String, CaseIterable { case slow, normal, fast }
    enum Density: String, CaseIterable { case light, normal, full }
    enum CharacterSize: String, CaseIterable { case small, normal, large, extraLarge }
    enum Color: String, CaseIterable { case rotating, green, cyan, amber, red }

    /// Raise this when the meaning of a stored value changes.
    static let version = 1
    // The choices in seconds.
    static let firstSkullChoices = [20, 30, 60, 120, 180, 300]
    static let stayChoices = [15, 30, 60, 120, 180]
    static let gapChoices = [10, 30, 60, 120, 300]
    static let breakChoices = [10, 30, 60, 120, 300, 600]
    static let longestCaption = 60

    var speed = Speed.normal
    var density = Density.normal
    var characterSize = CharacterSize.normal
    var color = Color.rotating
    var showsSkull = true
    /// Never empty.
    var styles = SkullStyle.allCases
    /// From the start until the first skull is complete.
    var firstSkull = 60
    var stay = 30
    var gap = 30
    /// After every style has had its turn.
    var roundBreak = 60
    var showsCaption = true
    var caption = "You are living on borrowed time"
    /// Protects against burn-in.
    var sparesScreen = true

    /// One line without surrounding or repeated spaces, and not too long.
    static func clean(_ text: String) -> String {
        // Hidden characters that only matter in longer texts, such as soft hyphens. Some fonts would show them.
        var hidden: [ClosedRange<UInt32>] = [0xAD...0xAD, 0x200B...0x200B, 0x2060...0x2065, 0x206A...0x206F, 0xFEFF...0xFEFF]
        // The marks for the direction of reading matter next to scripts that run from right to left.
        let leftward: [ClosedRange<UInt32>] = [0x590...0x8FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFC, 0x10800...0x10FFF, 0x1E800...0x1EFFF]
        let start = text.unicodeScalars.prefix(4000)
        if !start.contains(where: { scalar in leftward.contains { $0.contains(scalar.value) } }) {
            hidden += [0x200E...0x200F, 0x202A...0x202E, 0x2066...0x2069]
        }
        let scalars = start.filter { scalar in !hidden.contains { $0.contains(scalar.value) } }
        let visible = String(String.UnicodeScalarView(scalars.map {
            [.control, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned].contains($0.properties.generalCategory) ? " " : $0
        }))
        // Marks can be piled up on one character without end. No real character has this many parts.
        let line = visible.filter { $0.unicodeScalars.count <= 16 }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result = String(line.prefix(longestCaption))
        while result.last?.isWhitespace == true { result.removeLast() }
        return result
    }
}

// MARK: - Storing

extension RainOptions {
    /// For the user defaults.
    var stored: [String: Any] {
        [
            "version": Self.version, "speed": speed.rawValue, "density": density.rawValue, "characterSize": characterSize.rawValue,
            "color": color.rawValue, "showsSkull": showsSkull, "styles": styles.map(\.name), "firstSkull": firstSkull, "stay": stay,
            "gap": gap, "roundBreak": roundBreak, "showsCaption": showsCaption, "caption": caption, "sparesScreen": sparesScreen,
        ]
    }

    /// Any program of the same user can write these, so nothing is taken as it is: each value has to be one that the
    /// panel offers, or its default stays. Options of an unknown version are not guessed at.
    init(stored: [String: Any]?) {
        /// Swift takes the numbers 0 and 1 for a Bool, and a Bool for a number.
        func yesOrNo(_ key: String) -> Bool? {
            (stored?[key] as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil }
        }
        guard let stored, yesOrNo("version") == nil, stored["version"] as? Int == Self.version else { return }
        func choice<T: RawRepresentable<String>>(_ key: String, _ standard: T) -> T {
            (stored[key] as? String).flatMap(T.init) ?? standard
        }
        func seconds(_ key: String, _ choices: [Int], _ standard: Int) -> Int {
            (stored[key] as? Int).flatMap { choices.contains($0) ? $0 : nil } ?? standard
        }
        speed = choice("speed", speed)
        density = choice("density", density)
        characterSize = choice("characterSize", characterSize)
        color = choice("color", color)
        showsSkull = yesOrNo("showsSkull") ?? showsSkull
        // Counted before Swift converts them all, because the list can be of any length.
        let list = (stored["styles"] as? NSArray).flatMap { $0.count <= SkullStyle.allCases.count ? $0 : nil }
        let names = list as? [String] ?? [], known = SkullStyle.allCases.filter { names.contains($0.name) }
        if !known.isEmpty { styles = known }
        firstSkull = seconds("firstSkull", Self.firstSkullChoices, firstSkull)
        stay = seconds("stay", Self.stayChoices, stay)
        gap = seconds("gap", Self.gapChoices, gap)
        roundBreak = seconds("roundBreak", Self.breakChoices, roundBreak)
        showsCaption = yesOrNo("showsCaption") ?? showsCaption
        if let text = (stored["caption"] as? String).map(Self.clean) {
            caption = text
            if text.isEmpty { showsCaption = false }
        }
        sparesScreen = yesOrNo("sparesScreen") ?? sparesScreen
    }
}

private extension SkullStyle {
    /// Stored, so these must not change.
    var name: String {
        switch self {
        case .forceField: "forceField"
        case .hologram: "hologram"
        case .swarm: "swarm"
        }
    }
}

// MARK: - The look

extension RainOptions {
    var settings: RainSettings {
        var settings = RainSettings.standard
        settings.speed = switch speed { case .slow: 0.6; case .normal: 1; case .fast: 1.6 }
        settings.density = switch density { case .light: 0.4; case .normal: 0.7; case .full: 1 }
        settings.characterSize = switch characterSize { case .small: 0.75; case .normal: 1; case .large: 1.35; case .extraLarge: 1.8 }
        if let index = Color.allCases.firstIndex(of: color), index > 0 { settings.colors = [settings.colors[index - 1]] }
        settings.skull.styles = showsSkull ? styles : []
        settings.skull.firstAfter = Double(firstSkull) - settings.skull.forming
        settings.skull.held = Double(stay)
        settings.skull.gap = Double(gap)
        settings.skull.roundBreak = Double(roundBreak)
        settings.skull.caption = showsCaption ? caption : ""
        settings.protection = sparesScreen ? BurnInProtection() : nil
        return settings
    }
}
