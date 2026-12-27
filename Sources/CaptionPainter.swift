// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Accelerate
import CoreGraphics
import CoreText
import Foundation
import Metal
import os

/// The fonts that take turns for the caption.
struct CaptionFonts {
    /// Used only if the bundle brings no fonts of its own.
    private static let systemFonts = [
        "Menlo-Bold", "DINAlternate-Bold", "Krungthep", "Futura-Medium", "Copperplate-Bold", "PTMono-Bold", "Silom",
        "AvenirNextCondensed-DemiBold",
    ]

    private let fonts: [CTFont]
    /// One for each font.
    let shapes: [CaptionShape]
    /// How many came with the bundle; 0 when fonts of macOS have to stand in.
    let bundledCount: Int
    /// The words these fonts were chosen for.
    let text: String
    /// Set if no font has all characters. Then macOS mixes fonts for the line, which is only ever drawn as a whole,
    /// because letters of many scripts join up or change places.
    let drawsWholeLine: Bool

    /// Opens the known font files directly, so nothing is installed or registered anywhere.
    init(directory: URL?, text wanted: String) {
        let text = Self.drawable(wanted)
        self.text = text
        let files = directory.map { folder in BundledFiles.fonts.compactMap { BundledFiles.read($0, in: folder) } } ?? []
        var found = files.compactMap { CTFontManagerCreateFontDescriptorFromData($0 as CFData) }
            .map { Self.bold(CTFontCreateWithFontDescriptor($0, 100, nil)) }
            .filter { Self.canWrite(text, $0) }
        bundledCount = found.count
        if found.isEmpty {
            found = Self.systemFonts.map { ($0, CTFontCreateWithName($0 as CFString, 100, nil)) }
                .filter { CTFontCopyPostScriptName($1) as String == $0 && Self.canWrite(text, $1) }.map(\.1)
        }
        if found.isEmpty {
            let line = Self.line(text, size: 100), box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            drawsWholeLine = true
            fonts = [Self.systemFont(size: 100)]
            shapes = [CaptionShape(
                advance: CTLineGetTypographicBounds(line, nil, nil, nil) / 100, left: box.minX / 100, bottom: box.minY / 100,
                width: box.width / 100, height: box.height / 100)]
        } else {
            drawsWholeLine = false
            fonts = found
            shapes = text.isEmpty ? [CaptionShape(advance: 0, left: 0, bottom: 0, width: 0, height: 0)] : found.map { Self.shape(text, $0) }
        }
    }

    private static func systemFont(size: Double) -> CTFont { CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)! }

    static func line(_ text: String, size: Double) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): systemFont(size: size),
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
    }

    /// Leaves out the characters and marks that no font on this Mac has, because they would show as boxes.
    private static func drawable(_ text: String) -> String {
        let text = NSMutableString(string: text.precomposedStringWithCanonicalMapping)
        // Again after each change, because what is left may be put together in another way.
        while true {
            let runs = CTLineGetGlyphRuns(line(text as String, size: 100)) as? [CTRun] ?? []
            let missing = runs.filter { run in
                guard let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { return false }
                return (CTFontCopyPostScriptName(font as! CTFont) as String).contains("LastResort")
            }.map { CTRunGetStringRange($0) }.filter { $0.length > 0 }
            guard !missing.isEmpty else {
                let clean = RainOptions.clean(text as String)
                // Nothing but joiners, for example, has no size.
                return CTLineGetBoundsWithOptions(line(clean, size: 100), .useGlyphPathBounds).isEmpty ? "" : clean
            }
            for range in missing.sorted(by: { $0.location > $1.location }) {
                text.deleteCharacters(in: NSRange(location: range.location, length: range.length))
            }
        }
    }

    /// Space between the letters, in units of the font size.
    static let spacing = 0.05
    private static let outline = 0.035

    /// Width of the outline in units of the font size. Major Mono has hairlines that would be lost in the rain.
    static func outline(_ font: CTFont) -> Double { isMajorMono(font) ? outline : 0 }

    private static func isMajorMono(_ font: CTFont) -> Bool { (CTFontCopyPostScriptName(font) as String).hasPrefix("MajorMono") }

    static func glyph(_ character: Character, _ font: CTFont) -> CGGlyph {
        // Major Mono has its plain letters in lower case and ornaments in upper case.
        let units = Array((isMajorMono(font) ? String(character).lowercased() : String(character)).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
        return glyphs.first ?? 0
    }

    static func advances(_ glyphs: [CGGlyph], _ font: CTFont) -> [Double] {
        var sizes = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &sizes, glyphs.count)
        return sizes.map { Double($0.width) }
    }

    private static func shape(_ text: String, _ font: CTFont) -> CaptionShape {
        let size = CTFontGetSize(font), glyphs = text.map { glyph($0, font) }
        var boxes = [CGRect](repeating: .null, count: glyphs.count)
        CTFontGetBoundingRectsForGlyphs(font, .horizontal, glyphs, &boxes, glyphs.count)
        var ink = CGRect.null, left = 0.0
        for (box, advance) in zip(boxes, advances(glyphs, font)) {
            if !box.isEmpty { ink = ink.union(box.offsetBy(dx: left + spacing * size / 2, dy: 0)) }
            left += advance + spacing * size
        }
        ink = ink.insetBy(dx: -outline(font) * size / 2, dy: -outline(font) * size / 2)
        return CaptionShape(
            advance: left / size, left: ink.minX / size, bottom: ink.minY / size, width: ink.width / size, height: ink.height / size)
    }

    func font(_ index: Int, size: Double) -> CTFont { CTFontCreateCopyWithAttributes(fonts[index % fonts.count], size, nil, nil) }

    /// A font file may hold every weight at once and then opens in the lightest one.
    private static func bold(_ font: CTFont) -> CTFont {
        let weight = 0x7767_6874  // 'wght'
        let axes = CTFontCopyVariationAxes(font) as? [[CFString: Any]] ?? []
        guard let axis = axes.first(where: { ($0[kCTFontVariationAxisIdentifierKey] as? Int) == weight }) else { return font }
        let value = min(700, axis[kCTFontVariationAxisMaximumValueKey] as? Double ?? 700)
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: [weight: value]] as CFDictionary)
        return CTFontCreateCopyWithAttributes(font, 0, nil, descriptor)
    }

    private static func canWrite(_ text: String, _ font: CTFont) -> Bool {
        let characters = Array(text.utf16)
        // Letters are placed one by one, so each has to be a single glyph.
        guard characters.count == text.count else { return false }
        // It would show the capitals of someone's own words in lower case.
        guard !isMajorMono(font) || text == RainOptions().caption || text == text.lowercased() else { return false }
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        return CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
    }
}

/// The caption drawn once: its letters, a wide soft halo that dims the rain, and a tight glow.
/// It is drawn anew for many frames in a row while letters change, so this has to be quick.
final class CaptionRaster {
    /// A grey picture. All three cover the same area, but the soft ones have fewer pixels.
    struct Plane {
        let width: Int
        let height: Int
        let values: [UInt8]
    }

    let letters: Plane
    let halo: Plane
    let glow: Plane
    var width: Int { letters.width }
    var height: Int { letters.height }

    init?(caption: Caption, fonts: CaptionFonts, scale: Double) {
        let size = caption.size * scale, shape = fonts.shapes[caption.font % fonts.shapes.count]
        guard Self.canShow(caption, scale: scale) else { return nil }
        // The middle of the ink is the middle of the picture.
        let margin = size * 1.3
        // The soft pictures have fewer pixels, so make the size a multiple of what they leave out,
        // and even, so that its middle is between two pixels like that of the screen.
        let glowRadius = size * 0.14, haloRadius = size * 0.55
        let glowShrink = max(1, Int(glowRadius / 4)), haloShrink = max(1, Int(haloRadius / 4) / glowShrink)
        let step = glowShrink * haloShrink
        // A font can claim letters of any size. Refuse before memory is reserved, and before Int would trap on them.
        let fullWidth = ((shape.width * size + 2 * margin) / Double(2 * step)).rounded(.up) * Double(2 * step)
        let fullHeight = ((shape.height * size + 2 * margin) / Double(2 * step)).rounded(.up) * Double(2 * step)
        guard Self.isReasonable(width: fullWidth, height: fullHeight) else { return nil }
        let width = Int(fullWidth), height = Int(fullHeight)

        var letters = [UInt8](repeating: 0, count: width * height)
        let isDrawn = letters.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            Self.drawLetters(caption, fonts: fonts, size: size, center: CGPoint(x: Double(width) / 2, y: Double(height) / 2), in: context) {
                CGColor(gray: $0, alpha: 1)
            }
            return true
        }
        // Blurring thin letters leaves little of them, so bring both back to a useful strength.
        let sharp = Plane(width: width, height: height, values: letters)
        let small = Self.shrink(sharp, by: glowShrink), smaller = Self.shrink(small, by: haloShrink)
        guard isDrawn, let halo = Self.soften(smaller, radius: haloRadius / Double(step), gain: 1.6),
              let glow = Self.soften(small, radius: glowRadius / Double(glowShrink), gain: 1.5)
        else { return nil }
        self.letters = sharp
        self.halo = halo
        self.glow = glow
    }

    /// Smaller or larger letters are left out on purpose. Any other caption without a raster lacks memory.
    static func canShow(_ caption: Caption, scale: Double) -> Bool { (4..<1000).contains(caption.size * scale) }

    /// `center` is the middle of the ink. `paint` gives the colour for a strength from 0 to 1.
    static func drawLetters(
        _ caption: Caption, fonts: CaptionFonts, size: Double, center: CGPoint, in context: CGContext, paint: (Double) -> CGColor
    ) {
        let font = fonts.font(caption.font, size: size), outline = CaptionFonts.outline(font) * size
        let shape = fonts.shapes[caption.font % fonts.shapes.count]
        // The final words set the place of each letter, so nothing moves while they are decoded.
        let places = CaptionFonts.advances(fonts.text.map { CaptionFonts.glyph($0, font) }, font).map { $0 + CaptionFonts.spacing * size }
        context.textMatrix = .identity
        if outline > 0 {
            context.setTextDrawingMode(.fillStroke)
            context.setLineWidth(outline)
        }
        let baseline = center.y - (shape.bottom + shape.height / 2) * size
        var left = center.x - (shape.left + shape.width / 2) * size
        if fonts.drawsWholeLine {
            let strength = caption.slots.reduce(0) { $0 + $1.strength }
            context.setAlpha(Double(strength) / Double(max(1, caption.slots.count) * Caption.fullStrength))
            context.setFillColor(paint(1))
            context.textPosition = CGPoint(x: left, y: baseline)
            CTLineDraw(CaptionFonts.line(fonts.text, size: size), context)
            return
        }
        for (slot, place) in zip(caption.slots, places) {
            let letter = CaptionFonts.glyph(slot.character, font)
            if slot.strength > 0, letter != 0 {
                let color = paint(Double(slot.strength) / Double(Caption.fullStrength))
                context.setFillColor(color)
                context.setStrokeColor(color)
                // A random character can be wider than the letter it stands for; squeeze it into the same place.
                let advance = CaptionFonts.advances([letter], font)[0], squeeze = min(1, place / max(1, advance))
                context.saveGState()
                context.translateBy(x: left + (place - advance * squeeze) / 2, y: baseline)
                context.scaleBy(x: squeeze, y: 1)
                CTFontDrawGlyphs(font, [letter], [.zero], 1, context)
                context.restoreGState()
            }
            left += place
        }
    }

    /// The sides are those of the largest Metal texture. The area is many times what a caption takes on the largest displays.
    static func isReasonable(width: Double, height: Double) -> Bool {
        width.isFinite && height.isFinite && width > 0 && height > 0 && width < 16_000 && height < 16_000
            && width * height < 64_000_000
    }

    /// Averages squares of pixels. Blurring a smaller copy looks the same after scaling it up and takes a small part of the time.
    private static func shrink(_ picture: Plane, by factor: Int) -> Plane {
        guard factor > 1 else { return picture }
        let width = picture.width / factor, height = picture.height / factor
        var values = [UInt8](repeating: 0, count: width * height), sums = [UInt32](repeating: 0, count: picture.width)
        picture.values.withUnsafeBufferPointer { from in
            for row in 0..<height {
                for column in sums.indices { sums[column] = 0 }
                for line in 0..<factor {
                    let start = (row * factor + line) * picture.width
                    for column in sums.indices { sums[column] &+= UInt32(from[start + column]) }
                }
                for column in 0..<width {
                    var sum: UInt32 = 0
                    for next in 0..<factor { sum &+= sums[column * factor + next] }
                    values[row * width + column] = UInt8(sum / UInt32(factor * factor))
                }
            }
        }
        return Plane(width: width, height: height, values: values)
    }

    private static func soften(_ picture: Plane, radius: Double, gain: Double) -> Plane? {
        guard let blurred = blur(picture.values, width: picture.width, height: picture.height, radius: radius, passes: 2)
        else { return nil }
        let table = (0..<256).map { UInt8(min(255, Double($0) * gain)) }
        return Plane(width: picture.width, height: picture.height, values: blurred.map { table[Int($0)] })
    }

    /// Letters, halo and glow, in this order.
    func makeTextures(device: MTLDevice) -> [MTLTexture]? {
        let textures = [letters, halo, glow].compactMap { plane -> MTLTexture? in
            guard plane.width <= 16_384, plane.height <= 16_384 else { return nil }
            let description = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .r8Unorm, width: plane.width, height: plane.height, mipmapped: false)
            let texture = device.makeTexture(descriptor: description)
            texture?.replace(
                region: MTLRegionMake2D(0, 0, plane.width, plane.height), mipmapLevel: 0, withBytes: plane.values,
                bytesPerRow: plane.width)
            return texture
        }
        return textures.count == 3 ? textures : nil
    }

    /// For Core Graphics: each part as a picture that says how much paint to let through.
    private(set) lazy var masks: (letters: CGImage, halo: CGImage, glow: CGImage)? = {
        func mask(_ plane: Plane) -> CGImage? {
            CGDataProvider(data: Data(plane.values) as CFData).flatMap {
                CGImage(
                    width: plane.width, height: plane.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: plane.width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            }
        }
        guard let letters = mask(letters), let halo = mask(halo), let glow = mask(glow) else { return nil }
        return (letters, halo, glow)
    }()
}

/// Keeps the last drawing of the caption, because it only changes while letters come and go.
@MainActor
final class CaptionPainter {
    let fonts: CaptionFonts
    private var last: (slots: [Caption.Slot], font: Int, size: SIMD2<Double>, raster: CaptionRaster)?

    init(fonts: CaptionFonts) {
        self.fonts = fonts
    }

    func raster(for caption: Caption, scale: Double) -> CaptionRaster? {
        let size = SIMD2(caption.size, scale)
        if let last, last.slots == caption.slots, last.font == caption.font, last.size == size { return last.raster }
        // Nil is not kept, so that a lack of memory is over as soon as there is enough again.
        guard TestSwitch.metalFault != "raster", let raster = CaptionRaster(caption: caption, fonts: fonts, scale: scale) else {
            last = nil
            return nil
        }
        last = (caption.slots, caption.font, size, raster)
        return raster
    }
}
