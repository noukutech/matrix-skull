// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import CoreGraphics
import CoreText

/// Draws the scene on the CPU with Core Text. Used only when Metal is unavailable, so the characters have no bloom.
@MainActor
struct RainRenderer {
    private static let shades = 12
    let glyphSet: GlyphSet
    let captions: CaptionPainter

    /// Expects an unflipped context; row 0 is at the top.
    func draw(_ scene: RainScene, in context: CGContext, bounds: CGRect) {
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(bounds)
        let picture = scene.skull.map(SkullPicture.init)
        for layer in scene.layers {
            draw(cellHeight: layer.cellHeight, strength: layer.brightness, palette: scene.palette, in: context, bounds: bounds) { add in
                layer.rain.forEachLitCell { column, row, glyph, brightness, lead in
                    let center = layer.center(column: column, row: row)
                    let light = picture?.rainLight(x: center.x, y: center.y) ?? 1
                    add(center, glyph, brightness * light, lead * light)
                }
            }
        }
        if let skull = scene.skull, let picture {
            // Makes up for the missing bloom, which gives the skull much of its light.
            let strength = scene.settings.skull.brightness * 1.6
            draw(cellHeight: skull.place.cellHeight, strength: strength, palette: scene.palette, in: context, bounds: bounds) { add in
                picture.forEachLitCell(add)
                picture.forEachParticle(add)
            }
        }
        if let caption = scene.caption { draw(caption, palette: scene.palette, in: context, bounds: bounds) }
    }

    /// `characters` calls its argument with the centre, glyph, brightness and lead of each one.
    private func draw(
        cellHeight: Double, strength: Double, palette: Palette, in context: CGContext, bounds: CGRect,
        characters: ((_ center: (x: Double, y: Double), _ glyph: Int, _ brightness: Double, _ lead: Double) -> Void) -> Void
    ) {
        let font = glyphSet.font(cellHeight: cellHeight)
        let origins = glyphSet.origins(in: font)

        // One Core Text call per shade and direction is far cheaper than one per character.
        // The last shade is the near-white leading character.
        let shadeCount = Self.shades + 1
        var batches = [(glyphs: [CGGlyph], positions: [CGPoint])](repeating: ([], []), count: shadeCount * 2)
        characters { center, glyph, brightness, lead in
            let x = bounds.minX + center.x, y = bounds.maxY - center.y + origins[glyph].y
            let isMirrored = glyphSet.isMirrored[glyph]
            // Rounds the faintest ones down to nothing, so that they fade out instead of vanishing.
            let shade = lead > 0.5 ? Self.shades : min(Self.shades, Int((brightness * Double(Self.shades)).rounded())) - 1
            guard shade >= 0 else { return }
            let batch = shade * 2 + (isMirrored ? 1 : 0)
            batches[batch].glyphs.append(glyphSet.glyphs[glyph])
            // The mirrored text matrix also flips positions, so those are given negated.
            batches[batch].positions.append(CGPoint(x: (isMirrored ? -x : x) + origins[glyph].x, y: y))
        }

        for (index, batch) in batches.enumerated() where !batch.glyphs.isEmpty {
            let shade = index / 2
            let isLead = shade == Self.shades
            let color = (isLead ? palette.lead : palette.trail)
                * Float(strength) * (isLead ? 1 : Float(shade + 1) / Float(Self.shades))
            context.setFillColor(Self.color(color))
            context.textMatrix = index % 2 == 1 ? CGAffineTransform(scaleX: -1, y: 1) : .identity
            CTFontDrawGlyphs(font, batch.glyphs, batch.positions, batch.glyphs.count, context)
        }
    }

    /// Adds the letters to the rain instead of covering it, so that the drops shine through as they pass.
    private func draw(_ caption: Caption, palette: Palette, in context: CGContext, bounds: CGRect) {
        let scale = Double(abs(context.convertToDeviceSpace(CGSize(width: 1, height: 1)).width))
        guard CaptionRaster.canShow(caption, scale: scale) else { return }
        guard let raster = captions.raster(for: caption, scale: scale), let masks = raster.masks else {
            // No memory for the pictures. The words without their glow need none.
            context.saveGState()
            defer { context.restoreGState() }
            context.setBlendMode(.plusLighter)
            let center = CGPoint(x: bounds.minX + caption.centerX, y: bounds.maxY - caption.centerY)
            let color = (palette.trail + (SIMD3(repeating: 1) - palette.trail) * 0.34) * 0.72 * Float(caption.light)
            CaptionRaster.drawLetters(caption, fonts: captions.fonts, size: caption.size, center: center, in: context) {
                Self.color(color * Float($0))
            }
            return
        }
        let size = CGSize(width: Double(raster.width) / scale, height: Double(raster.height) / scale)
        let frame = CGRect(
            x: bounds.minX + caption.centerX - size.width / 2, y: bounds.maxY - caption.centerY - size.height / 2,
            width: size.width, height: size.height)
        let white = SIMD3<Float>(repeating: 1), light = Float(caption.light)
        for (mask, mode, color) in [
            (masks.halo, CGBlendMode.normal, CGColor(gray: 0, alpha: 0.72)),
            (masks.letters, .plusLighter, Self.color((palette.trail + (white - palette.trail) * 0.34) * 0.72 * light)),
            (masks.glow, .plusLighter, Self.color(palette.trail * 0.30 * light)),
        ] {
            context.saveGState()
            context.clip(to: frame, mask: mask)
            context.setBlendMode(mode)
            context.setFillColor(color)
            context.fill(frame)
            context.restoreGState()
        }
    }

    private static func color(_ color: SIMD3<Float>) -> CGColor {
        CGColor(
            srgbRed: CGFloat(min(1, color.x)), green: CGFloat(min(1, color.y)), blue: CGFloat(min(1, color.z)), alpha: 1)
    }
}
