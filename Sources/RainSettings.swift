// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// Everything about the look that can be tuned. RainOptions sets the part that people can choose.
struct RainSettings {
    /// 1 is normal; 2 falls twice as fast.
    var speed = 1.0
    /// 0 is sparse, 1 is full.
    var density = 0.7
    /// 1 fits about 42 rows on the screen; 2 doubles the character size.
    var characterSize = 1.0
    /// Red, green and blue, each from 0 to 1. The first is the main colour; the others take turns now and then.
    var colors: [SIMD3<Float>] = [[0.08, 0.95, 0.32], [0.10, 0.82, 1], [1, 0.62, 0.10], [1, 0.16, 0.14]]
    /// Seconds from one visit of another colour to the next, and the part of that time spent in the main colour.
    var colorPeriod = 100.0
    var mainColorShare = 0.8
    /// Seconds that a change from one colour to another takes.
    var colorFade = 5.0
    /// How close to white the leading characters are, from 0 to 1.
    var leadWhiteness: Float = 0.86
    /// Strength of the bloom around characters; 0 turns it off.
    var glow: Float = 0.85
    var skull = SkullSettings()
    /// Nil keeps everything exactly in its place.
    var protection: BurnInProtection?

    static let standard = RainSettings()
}

/// When the skull appears and how it looks. Times are in seconds.
struct SkullSettings {
    /// Rain before the first skull.
    var firstAfter = 54.0
    var forming = 6.0
    var held = 30.0
    var dissolving = 5.0
    /// Plain rain between one skull and the next.
    var gap = 30.0
    /// Plain rain after every style has had its turn.
    var roundBreak = 60.0
    /// The styles that take turns. Empty for no skull at all.
    var styles = SkullStyle.allCases
    /// The words below the skull. Empty for none.
    var caption = "You are living on borrowed time"
    /// How long the caption takes to turn from random characters into words.
    var captionDecoding = 2.6
    /// How far it turns to each side, in radians, and how fast.
    var turn = 0.52
    var turnSpeed = 0.42
    /// Kept a little below the brightest rain to spare OLED screens, because the skull is up for much of the time.
    var brightness = 0.9
    /// Bloom around its small characters. Stronger than in the rain, so that they join into a surface.
    var glow: Float = 2.2
    /// Strength of the rain in front of the skull, so that the face stays readable.
    var rainOverSkull = 0.22
    /// How much faster the drops fall that build the skull and wash it away.
    var rainHurry = 2.0
}
