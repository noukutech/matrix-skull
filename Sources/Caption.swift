// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// The size of the finished words in one font, in units of the font size.
struct CaptionShape: Equatable {
    /// From the start of the first letter to the start of the one after the last.
    var advance = 16.0
    /// The part that is really covered with ink: from the start of the text, and up from the baseline.
    var left = 0.0, bottom = -0.2, width = 16.0, height = 0.9
}

/// The words below the skull at one moment. Letters come and go one by one, so each has its own state.
struct Caption: Equatable {
    struct Slot: Equatable {
        var character: Character
        /// In a few steps only, so that the caption is not drawn anew for changes nobody can see.
        var strength: Int
    }

    static let fullStrength = 8
    private static let scramble = Array("ABCDEFGHKLMNPRSTXZ0123456789<>=+*:")
    /// How often a letter that is not decoded yet changes, per second.
    private static let scrambleRate = 16.0

    var slots: [Slot]
    /// Index of the font, different in each appearance.
    var font: Int
    /// Middle of the ink, in points from the top left of the view.
    var centerX = 0.0
    var centerY = 0.0
    /// Font size in points.
    var size = 0.0
    /// Brightness of all letters, up to 1.
    var light = 1.0

    /// Returns nil while there is no caption.
    init?(phase: SkullSettings.Phase, font: Int, settings: SkullSettings) {
        self.font = font
        let letters = Array(settings.caption)
        guard !letters.isEmpty else { return nil }
        switch phase {
        case .held(let now):
            let decoding = max(0.1, settings.captionDecoding)
            slots = letters.indices.map { index in
                guard now < decoding else { return Slot(character: letters[index], strength: Self.fullStrength) }
                let done = decoding * (0.35 + 0.6 * Self.noise(index, 1)), start = done * 0.6 * Self.noise(index, 2)
                let isScrambled = now < done && letters[index] != " "
                let tick = Int(now * Self.scrambleRate)
                let random = Self.scramble[Int(Self.noise(index, 3 + tick) * Double(Self.scramble.count))]
                return Slot(character: isScrambled ? random : letters[index], strength: Self.steps((now - start) / 0.35))
            }
        case .dissolving(let now):
            slots = letters.indices.map { index in
                let end = settings.dissolving * (0.1 + 0.8 * Self.noise(index, 4))
                return Slot(character: letters[index], strength: Self.steps((end - now) / 0.4))
            }
        case .rain, .forming: return nil
        }
    }

    private static func steps(_ value: Double) -> Int { Int((min(1, max(0, value)) * Double(fullStrength)).rounded()) }

    /// A fixed random number from 0 to 1 for each letter and purpose.
    private static func noise(_ index: Int, _ purpose: Int) -> Double {
        var random = SplitMix64(state: UInt64(index * 7919 + purpose * 104_729))
        return Double(random.next() >> 11) / Double(1 << 53)
    }
}

/// Picks a font at random, but never the same one twice in a row.
struct FontPicker {
    private let count: Int
    private var random: SplitMix64
    private var last: Int?

    init(count: Int, seed: UInt64) {
        self.count = max(1, count)
        random = SplitMix64(state: seed)
    }

    mutating func next() -> Int {
        guard let last, count > 1 else {
            last = Int.random(in: 0..<count, using: &random)
            return last!
        }
        // Skip over the last one.
        let pick = Int.random(in: 0..<(count - 1), using: &random)
        self.last = pick < last ? pick : pick + 1
        return self.last!
    }
}
