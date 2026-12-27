// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Accelerate
import CoreGraphics
import CoreText
import Metal

/// A texture holding every character at one size: sharp in red, blurred for the bloom in green.
struct GlyphAtlas {
    let texture: MTLTexture
    /// Pixel height of the cell it was drawn for.
    let cellPixels: Double
    /// Each character sits in the middle of a square tile twice the cell height, leaving room for its bloom.
    let tilePixels: Int
    let tilesPerRow: Int
    let tileRows: Int
    /// For each character the part of its tile that is not empty, as left, top, right and bottom from 0 to 1.
    let bounds: MTLBuffer
    var tiles: SIMD2<Float> { SIMD2(Float(tilesPerRow), Float(tileRows)) }

    /// Draws all characters once, sharp and blurred, so that each frame only copies parts of this picture.
    /// Fails if the picture would be larger than Metal allows; the view then goes on with Core Text.
    init?(glyphSet: GlyphSet, cellPixels: Double, device: MTLDevice) {
        let tile = max(2, Int((cellPixels * 2).rounded(.up)))
        let perRow = Int(Double(glyphSet.count).squareRoot().rounded(.up))
        let rowCount = (glyphSet.count + perRow - 1) / perRow
        let width = tile * perRow, height = tile * rowCount
        guard width <= 16_384, height <= 16_384 else { return nil }

        var sharp = [UInt8](repeating: 0, count: width * height)
        let drawn = sharp.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            let font = glyphSet.font(cellHeight: cellPixels)
            let origins = glyphSet.origins(in: font)
            context.setFillColor(gray: 1, alpha: 1)
            for index in 0..<glyphSet.count {
                context.saveGState()
                context.translateBy(
                    x: (CGFloat(index % perRow) + 0.5) * CGFloat(tile),
                    y: CGFloat(height) - (CGFloat(index / perRow) + 0.5) * CGFloat(tile)
                )
                if glyphSet.isMirrored[index] { context.scaleBy(x: -1, y: 1) }
                CTFontDrawGlyphs(font, [glyphSet.glyphs[index]], [origins[index]], 1, context)
                context.restoreGState()
            }
            return true
        }
        guard drawn else { return nil }

        // Two passes that together reach less than the tile margin, so tiles do not bleed into each other.
        guard let blurred = blur(sharp, width: width, height: height, radius: cellPixels * 0.21, passes: 2) else { return nil }

        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rg8Unorm, width: width, height: height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: description) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 2)
        for index in sharp.indices {
            pixels[index * 2] = sharp[index]
            pixels[index * 2 + 1] = blurred[index]
        }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 2)

        // One more pixel on each side, because pixels on screen lie between those of the texture.
        let boxes = (0..<glyphSet.count).map { index -> SIMD4<Float> in
            let left = index % perRow * tile, top = index / perRow * tile
            var box = (left: tile, top: tile, right: 0, bottom: 0)
            for y in 0..<tile {
                for x in 0..<tile where sharp[(top + y) * width + left + x] | blurred[(top + y) * width + left + x] != 0 {
                    box = (min(box.left, x), min(box.top, y), max(box.right, x + 1), max(box.bottom, y + 1))
                }
            }
            guard box.left < box.right else { return .zero }
            return SIMD4(
                Float(max(0, box.left - 1)), Float(max(0, box.top - 1)), Float(min(tile, box.right + 1)),
                Float(min(tile, box.bottom + 1))) / Float(tile)
        }
        guard let bounds = device.makeBuffer(bytes: boxes, length: boxes.count * MemoryLayout<SIMD4<Float>>.stride) else { return nil }

        self.bounds = bounds
        self.texture = texture
        self.cellPixels = cellPixels
        tilePixels = tile
        tilesPerRow = perRow
        tileRows = rowCount
    }
}

/// Blurs a grey picture. Returns nil only if there is no memory for it.
func blur(_ picture: [UInt8], width: Int, height: Int, radius: Double, passes: Int) -> [UInt8]? {
    let kernel = UInt32(max(3, radius * 2)) | 1
    var blurred = picture
    for _ in 0..<passes {
        var result = [UInt8](repeating: 0, count: blurred.count)
        let status = blurred.withUnsafeMutableBytes { source in
            result.withUnsafeMutableBytes { destination in
                var from = vImage_Buffer(
                    data: source.baseAddress, height: UInt(height), width: UInt(width), rowBytes: width)
                var to = vImage_Buffer(
                    data: destination.baseAddress, height: UInt(height), width: UInt(width), rowBytes: width)
                return vImageTentConvolve_Planar8(
                    &from, &to, nil, 0, 0, kernel, kernel, 0, vImage_Flags(kvImageEdgeExtend))
            }
        }
        guard status == kvImageNoError else { return nil }
        blurred = result
    }
    return blurred
}
