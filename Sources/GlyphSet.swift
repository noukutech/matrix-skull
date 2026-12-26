// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import CoreText

/// The characters used by the rain and the installed font they come from. Both renderers share it.
struct GlyphSet {
    static let standard = GlyphSet(fontNames: ["HiraginoSans-W5", "HiraginoSans-W3", "HiraKakuProN-W3", "Menlo-Regular"])

    private static let katakana = Array("ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ".utf16)
    private static let others = Array("0123456789:.\"=*+-<>¦".utf16)

    let fontName: String
    let glyphs: [CGGlyph]
    /// Katakana are drawn mirrored; digits and symbols are not.
    let isMirrored: [Bool]
    var count: Int { glyphs.count }

    /// Uses the first listed font that is installed, or whatever the system substitutes if none is.
    init(fontNames: [String]) {
        let fonts = fontNames.map { CTFontCreateWithName($0 as CFString, 12, nil) }
        let installed = zip(fontNames, fonts).first { CTFontCopyPostScriptName($1) as String == $0 }?.1
        let font = installed ?? CTFontCreateWithName("Menlo-Regular" as CFString, 12, nil)

        let characters = Self.katakana + Self.others
        var found = [CGGlyph](repeating: 0, count: characters.count)
        CTFontGetGlyphsForCharacters(font, characters, &found, characters.count)
        // A character the font lacks maps to glyph 0; leave those out.
        let usable = found.indices.filter { found[$0] != 0 }

        fontName = CTFontCopyPostScriptName(font) as String
        glyphs = usable.isEmpty ? [0] : usable.map { found[$0] }
        isMirrored = usable.isEmpty ? [false] : usable.map { $0 < Self.katakana.count }
    }

    /// A font sized so that its characters fill a cell of the given height.
    func font(cellHeight: Double) -> CTFont {
        CTFontCreateWithName(fontName as CFString, cellHeight * 0.95, nil)
    }

    /// Offset from the centre of a cell to where each unmirrored glyph starts, with y pointing up.
    func origins(in font: CTFont) -> [CGPoint] {
        var advances = [CGSize](repeating: .zero, count: count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, count)
        return advances.map { CGPoint(x: -$0.width / 2, y: -CTFontGetCapHeight(font) / 2) }
    }
}
