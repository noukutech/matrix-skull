// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// One sheet of falling characters: a grid of glyph indices plus one drop per column.
/// Knows nothing about AppKit or pixels, so any renderer can draw it.
struct RainSimulation {
    /// Longest time one step may cover, so waking from sleep does not make the rain jump.
    static let maximumStep = 0.1
    /// How often a resting character changes, per cell per second.
    private static let mutationRate = 0.12

    /// One drop as the GPU reads it; see RainShaders.
    struct PackedDrop {
        var head: Float
        var length: Float
        var brightness: Float
        var hasLead: Float
    }

    private struct Drop {
        var head: Double  // Position of the leading edge in rows; negative while still above the screen.
        var speed: Double  // Rows per second.
        var length: Double  // Trail length in rows, including the head.
        var brightness: Double
        var hasLead: Bool  // Whether the first character is lit near-white.

        /// Trail brightness and lead strength for a cell, or nil if it is dark.
        func light(row: Int) -> (brightness: Double, lead: Double)? {
            let distance = head - Double(row)
            guard distance >= 0, distance < length else { return nil }
            // The first cell is fully lit; behind it both values fall smoothly as the head moves on.
            let behind = max(0, distance - 1)
            let fade = 1 - behind / max(1, length - 1)
            return (brightness * fade, hasLead ? max(0, 1 - behind / 1.5) : 0)
        }
    }

    private(set) var columns = 0
    private(set) var rows = 0
    private let glyphCount: Int
    private let density: Double
    private var random: SplitMix64
    private var drops: [Drop] = []
    private(set) var glyphs: [UInt8] = []  // Column-major: column * rows + row.
    private var pendingMutations = 0.0

    init(columns: Int, rows: Int, glyphCount: Int, seed: UInt64, density: Double = 1) {
        precondition((1...256).contains(glyphCount), "need at least one glyph, and one byte has to hold them")
        self.glyphCount = glyphCount
        self.density = min(1, max(0, density))
        random = SplitMix64(state: seed)
        resize(columns: columns, rows: rows)
    }

    /// Longest wait above the screen before a new drop falls, in screen heights.
    private var longestGap: Double { 0.15 + (1 - density) * 2.5 }

    mutating func resize(columns newColumns: Int, rows newRows: Int) {
        let newColumns = max(0, newColumns)
        let newRows = max(0, newRows)
        guard newColumns != columns || newRows != rows else { return }

        // Drops made for another height have the wrong trail length and may be far off screen.
        if newRows != rows { drops.removeAll() }
        columns = newColumns
        rows = newRows

        if drops.count > columns { drops.removeLast(drops.count - columns) }
        while drops.count < columns {
            // Start anywhere in the cycle so the first frame already looks like steady rain.
            drops.append(makeDrop(head: Double.random(in: -longestGap...1.5, using: &random) * Double(rows)))
        }
        glyphs = (0..<columns * rows).map { _ in UInt8(Int.random(in: 0..<glyphCount, using: &random)) }
        pendingMutations = 0
    }

    /// Drops in the `hurry` columns fall `factor` times as fast.
    /// `passed` gets the rows on screen that a drop's leading edge has just entered.
    mutating func step(
        by seconds: Double, hurry: Range<Int>? = nil, factor: Double = 1,
        passed: ((_ column: Int, _ rows: Range<Int>) -> Void)? = nil
    ) {
        guard seconds.isFinite, seconds > 0, rows > 0, columns > 0 else { return }

        for column in drops.indices {
            let oldRow = Int(drops[column].head.rounded(.down))
            drops[column].head += drops[column].speed * seconds * (hurry?.contains(column) == true ? factor : 1)
            let newRow = Int(drops[column].head.rounded(.down))

            // Each cell gets a fresh character as the head enters it.
            let entered = max(0, oldRow + 1)..<max(0, oldRow + 1, min(rows, newRow + 1))
            for row in entered { glyphs[column * rows + row] = UInt8(Int.random(in: 0..<glyphCount, using: &random)) }
            if !entered.isEmpty { passed?(column, entered) }
            if drops[column].head - drops[column].length >= Double(rows) {
                drops[column] = makeDrop(head: Double.random(in: -longestGap...0, using: &random) * Double(rows))
            }
        }

        pendingMutations += Double(glyphs.count) * Self.mutationRate * seconds
        // Changing more cells than exist would be wasted work after a very large step.
        for _ in 0..<min(glyphs.count, Int(pendingMutations)) {
            glyphs[Int.random(in: 0..<glyphs.count, using: &random)] = UInt8(Int.random(in: 0..<glyphCount, using: &random))
        }
        pendingMutations -= pendingMutations.rounded(.down)
    }

    /// Row of the leading character, if it is on screen.
    func headRow(column: Int) -> Int? {
        guard drops.indices.contains(column) else { return nil }
        let row = Int(drops[column].head.rounded(.down))
        return (0..<rows).contains(row) ? row : nil
    }

    /// Trail brightness from 0 (dark) to 1.
    func brightness(column: Int, row: Int) -> Double {
        guard drops.indices.contains(column), (0..<rows).contains(row) else { return 0 }
        return drops[column].light(row: row)?.brightness ?? 0
    }

    func glyph(column: Int, row: Int) -> Int {
        Int(glyphs[column * rows + row])
    }

    /// Visits every drop that is on screen, with the rows it covers.
    @inline(__always)
    func forEachDrop(_ body: (_ column: Int, _ drop: PackedDrop, _ rows: ClosedRange<Int>) -> Void) {
        for column in drops.indices {
            let drop = drops[column]
            let last = min(rows - 1, Int(drop.head.rounded(.down)))
            let first = max(0, Int((drop.head - drop.length).rounded(.down)))
            guard first <= last else { continue }
            body(column, PackedDrop(
                head: Float(drop.head), length: Float(drop.length), brightness: Float(drop.brightness),
                hasLead: drop.hasLead ? 1 : 0), first...last)
        }
    }

    /// Visits every visible character. `lead` is 1 for a near-white leading character and 0 in the trail.
    @inline(__always)
    func forEachLitCell(
        _ body: (_ column: Int, _ row: Int, _ glyph: Int, _ brightness: Double, _ lead: Double) -> Void
    ) {
        for column in drops.indices {
            let drop = drops[column]
            let last = min(rows - 1, Int(drop.head.rounded(.down)))
            let first = max(0, Int((drop.head - drop.length).rounded(.down)))
            guard first <= last else { continue }
            for row in first...last {
                guard let light = drop.light(row: row) else { continue }
                body(column, row, Int(glyphs[column * rows + row]), light.brightness, light.lead)
            }
        }
    }

    /// The ranges are what looks like the film: no two columns alike, but none so slow or short that it stands out.
    private mutating func makeDrop(head: Double) -> Drop {
        let height = Double(rows)
        return Drop(
            head: head,
            speed: Double.random(in: 7...22, using: &random),
            length: max(3, height * Double.random(in: 0.25...0.9, using: &random)),
            brightness: Double.random(in: 0.55...1, using: &random),
            hasLead: Double.random(in: 0..<1, using: &random) < 0.8
        )
    }
}

/// Small seedable generator; the system one cannot be seeded, which tests and a show on several displays need.
/// The constants are those of the published SplitMix64. It is not for secrets.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
