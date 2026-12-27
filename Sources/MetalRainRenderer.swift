// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import CoreGraphics
import Metal
import QuartzCore
import os

/// Draws the rain on the GPU: one textured quad per visible character, added together so overlapping light builds up.
@MainActor
final class MetalRainRenderer {
    /// Updated from Metal's own threads.
    struct Statistics {
        var framesInFlight = 0
        /// Frames that finished without an error and were handed to the display system.
        var framesPresented = 0
        /// The part of those that a display really showed; none while the window is hidden.
        var framesOnScreen = 0
        var gpuSeconds = 0.0
        /// The same two counts, but only for frames submitted since the last call to `forgetEarlierFrames`.
        var recentlyPresented = 0
        var recentlyOnScreen = 0
        var epoch = 0
    }

    /// What is known about one submitted frame. Its two callbacks can come in either order.
    private struct FrameResult {
        var hasSucceeded: Bool?
        var isOnScreen: Bool?
    }

    /// Lets the tests make Metal fail. Read each time so that a fault can start and end while running.
    private enum Fault: String, Sendable {
        case unavailable, slow, drawable, command, dropped, unconfirmed, swarm, caption
        static var current: Fault? { TestSwitch.metalFault.flatMap(Fault.init) }
    }

    /// Fewer than the buffers, so the CPU never writes to one the GPU is still reading.
    private static let maximumFramesInFlight = 2

    let layer = CAMetalLayer()
    /// Size of the last frame sent to the screen, and of a front character in it, in pixels.
    private(set) var drawnPixelsWide = 0
    private(set) var drawnCellPixels = 0.0
    let statistics = OSAllocatedUnfairLock(initialState: Statistics())
    /// The parts that take time to make. They belong to no view, so any thread can make them.
    struct Parts: Sendable {
        fileprivate let device: MTLDevice
        fileprivate let queue: MTLCommandQueue
        fileprivate let pipelines: Pipelines
    }

    fileprivate struct Pipelines: Sendable {
        /// Rain alone, and rain with a skull behind it.
        let rain: MTLRenderPipelineState
        let dimmedRain: MTLRenderPipelineState
        let skull: MTLRenderPipelineState
        let swarm: MTLRenderPipelineState
        let caption: MTLRenderPipelineState
    }

    private let device: MTLDevice
    private let drawables: DrawableSource
    private let glyphSet: GlyphSet
    private let queue: MTLCommandQueue
    private let pipelines: Pipelines
    private let captions: CaptionPainter
    private var captionTextures: (raster: CaptionRaster, textures: [MTLTexture])?
    /// One for each layer of rain, then one for the skull if there is one.
    private var atlases: [GlyphAtlas] = []
    /// The skull from all sides, as long as there is one.
    private var skullMaps: MTLTexture?
    private var swarm: (seed: UInt64, buffer: MTLBuffer)?
    private var buffers = [MTLBuffer?](repeating: nil, count: maximumFramesInFlight + 1)
    private var nextBuffer = 0

    /// Compiles the shaders on another thread, because that can be slow, and answers on the main one.
    static func makeParts(completion: @escaping @MainActor @Sendable (Parts?) -> Void) {
        let fault = Fault.current
        DispatchQueue.global(qos: .userInitiated).async {
            if fault == .slow { Thread.sleep(forTimeInterval: 1) }
            let parts = fault == .unavailable ? nil : compile()
            DispatchQueue.main.async { completion(parts) }
        }
    }

    /// The source is part of the program and not a file, because the Command Line Tools have no Metal compiler, and
    /// because nobody can then exchange it.
    nonisolated private static func compile() -> Parts? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: rainShaderSource, options: nil)
            let description = MTLRenderPipelineDescriptor()
            let target = description.colorAttachments[0]!
            target.pixelFormat = .bgra8Unorm
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            func pipeline(_ vertex: String, _ fragment: String, behind: MTLBlendFactor) throws -> MTLRenderPipelineState {
                description.vertexFunction = library.makeFunction(name: vertex)
                description.fragmentFunction = library.makeFunction(name: fragment)
                target.destinationRGBBlendFactor = behind
                return try device.makeRenderPipelineState(descriptor: description)
            }
            return Parts(device: device, queue: queue, pipelines: Pipelines(
                rain: try pipeline("rainVertex", "rainFragment", behind: .one),
                dimmedRain: try pipeline("dimmedRainVertex", "rainFragment", behind: .one),
                skull: try pipeline("skullVertex", "rainFragment", behind: .one),
                swarm: try pipeline("swarmVertex", "rainFragment", behind: .one),
                // The caption lets the picture behind it shine through its letters: result = light + behind * keep.
                caption: try pipeline("captionVertex", "captionFragment", behind: .source1Color)))
        } catch {
            Logger(subsystem: "io.github.noukutech.MatrixSkull", category: "Metal")
                .error("Falling back to Core Text: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    init(parts: Parts, glyphSet: GlyphSet, captions: CaptionPainter) {
        device = parts.device
        queue = parts.queue
        pipelines = parts.pipelines
        self.captions = captions
        self.glyphSet = glyphSet
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = true
        layer.framebufferOnly = true
        // Each one takes as much memory as the whole screen, and a third does not make anything smoother.
        layer.maximumDrawableCount = 2
        drawables = DrawableSource(layer: layer)
    }

    /// Starts the recent counts again, ignoring frames that are still on their way.
    func forgetEarlierFrames() {
        statistics.withLock {
            $0.epoch += 1
            $0.recentlyPresented = 0
            $0.recentlyOnScreen = 0
        }
    }

    /// Draws one frame to the screen, or nothing if the GPU or the display is not ready for another.
    /// Whether frames arrive is visible only in `statistics`, because that is known later.
    func draw(_ scene: RainScene, scale: Double) {
        let fault = Fault.current
        guard statistics.withLock({ $0.framesInFlight }) < Self.maximumFramesInFlight else { return }
        autoreleasepool {
            guard let drawable = drawables.take(size: layer.drawableSize), fault != .drawable,
                  let commands = encode(scene, scale: scale, into: drawable.texture, bufferSlot: nextBuffer)
            else { return }
            nextBuffer = (nextBuffer + 1) % buffers.count

            let epoch = statistics.withLock { $0.epoch }
            let result = OSAllocatedUnfairLock(initialState: FrameResult())
            // Counts the frame once both callbacks have come, judged only by its own results.
            let record: @Sendable (Bool?, Bool?) -> Void = { [statistics] hasSucceeded, isOnScreen in
                let finished = result.withLock {
                    $0.hasSucceeded = hasSucceeded ?? $0.hasSucceeded
                    $0.isOnScreen = isOnScreen ?? $0.isOnScreen
                    return $0
                }
                guard finished.hasSucceeded == true, let isOnScreen = finished.isOnScreen else { return }
                statistics.withLock {
                    $0.framesPresented += 1
                    if isOnScreen { $0.framesOnScreen += 1 }
                    guard $0.epoch == epoch else { return }
                    $0.recentlyPresented += 1
                    if isOnScreen { $0.recentlyOnScreen += 1 }
                }
            }
            statistics.withLock { $0.framesInFlight += 1 }
            commands.addCompletedHandler { [statistics] finished in
                let time = finished.gpuEndTime - finished.gpuStartTime
                let hasFailed = finished.status == .error || fault == .command
                statistics.withLock {
                    $0.framesInFlight -= 1
                    $0.gpuSeconds += max(0, time)
                }
                record(!hasFailed, nil)
            }
            drawable.addPresentedHandler { record(nil, $0.presentedTime > 0 && fault != .unconfirmed) }
            if fault != .dropped { commands.present(drawable) }
            commands.commit()
            drawnPixelsWide = drawable.texture.width
            drawnCellPixels = (scene.layers.last?.cellHeight ?? 0) * scale
        }
    }

    #if TEST_HOOKS
    /// Draws one frame to an image and waits for it. For the test host only: a stuck GPU would block the caller.
    func image(of scene: RainScene, scale: Double) -> CGImage? {
        let width = Int((scene.width * scale).rounded()), height = Int((scene.height * scale).rounded())
        guard width > 0, height > 0, width <= 16_384, height <= 16_384 else { return nil }
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        description.usage = .renderTarget
        description.storageMode = .private
        let rowBytes = (width * 4 + 255) / 256 * 256
        guard let texture = device.makeTexture(descriptor: description),
              let pixels = device.makeBuffer(length: rowBytes * height, options: .storageModeShared),
              let commands = encode(scene, scale: scale, into: texture, bufferSlot: nil),
              let copy = commands.makeBlitCommandEncoder()
        else { return nil }
        copy.copy(
            from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: pixels, destinationOffset: 0, destinationBytesPerRow: rowBytes, destinationBytesPerImage: rowBytes * height
        )
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed,
              let provider = CGDataProvider(data: Data(bytes: pixels.contents(), count: pixels.length) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
    #endif

    /// Uses a reusable buffer slot for frames, or a temporary buffer when `bufferSlot` is nil.
    private func encode(
        _ scene: RainScene, scale: Double, into target: MTLTexture, bufferSlot: Int?
    ) -> MTLCommandBuffer? {
        let layers = scene.layers, skull = scene.skull
        guard updateAtlases(cells: layers.map(\.cellHeight) + (skull.map { [$0.place.cellHeight] } ?? []), scale: scale),
              updateSkull(skull), let buffer = frameBuffer(slot: bufferSlot, length: FrameData.size(for: scene))
        else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { return nil }

        var data = FrameData(buffer: buffer)
        for index in 0..<8 { encoder.setVertexBuffer(buffer, offset: 0, index: index) }
        if let skull {
            var uniforms = SkullUniforms(skull, scale: scale)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SkullUniforms>.stride, index: 5)
            encoder.setVertexBufferOffset(data.copy(skull.cells), index: 6)
            encoder.setVertexBufferOffset(data.copy(skull.rowLooks), index: 7)
            encoder.setVertexTexture(skullMaps, index: 0)
        }

        let viewport = SIMD2(Float(target.width), Float(target.height))
        /// Draws one sheet of characters on a grid.
        func draw(
            _ pipeline: MTLRenderPipelineState, count: Int, atlas: GlyphAtlas, brightness: Double, glow: Float,
            cell: (width: Double, height: Double), origin: (x: Double, y: Double), rows: Int
        ) {
            guard count > 0 else { return }
            var uniforms = SheetUniforms(
                trailColor: SIMD4(scene.palette.trail, 1), leadColor: SIMD4(scene.palette.lead, 1), viewport: viewport,
                atlasTiles: atlas.tiles, cell: SIMD2(Float(cell.width * scale), Float(cell.height * scale)),
                origin: SIMD2(Float(origin.x * scale), Float(origin.y * scale)), tilePixels: Float(atlas.tilePixels),
                layerBrightness: Float(brightness), glow: glow, rows: UInt32(rows))
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SheetUniforms>.stride, index: 1)
            encoder.setVertexBuffer(atlas.bounds, offset: 0, index: 2)
            encoder.setFragmentTexture(atlas.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        }

        for (layer, atlas) in zip(layers, atlases) {
            let rain = data.add(layer.rain)
            encoder.setVertexBufferOffset(rain.cells, index: 0)
            encoder.setVertexBufferOffset(rain.drops, index: 3)
            encoder.setVertexBufferOffset(rain.glyphs, index: 4)
            draw(
                skull == nil ? pipelines.rain : pipelines.dimmedRain, count: rain.count, atlas: atlas,
                brightness: layer.brightness, glow: scene.settings.glow, cell: (layer.cellWidth, layer.cellHeight),
                origin: (-(layer.offset + layer.shift.x) * layer.cellWidth, -layer.shift.y * layer.cellHeight), rows: layer.rain.rows)
        }
        if let skull, let atlas = atlases.last {
            let place = skull.place, settings = skull.settings
            func drawSkull(_ pipeline: MTLRenderPipelineState, count: Int) {
                draw(
                    pipeline, count: count, atlas: atlas, brightness: settings.brightness, glow: settings.glow,
                    cell: (place.cellWidth, place.cellHeight), origin: (place.originX, place.originY), rows: Skull.rows)
            }
            drawSkull(pipelines.skull, count: skull.visibleRows * Skull.columns)
            if let swarm, Double(skull.now) < settings.forming {
                encoder.setVertexBuffer(swarm.buffer, offset: 0, index: 0)
                drawSkull(pipelines.swarm, count: skull.particles.count)
            }
        }
        let isComplete = drawCaption(of: scene, scale: scale, viewport: viewport, with: encoder)
        encoder.endEncoding()
        // Without memory for everything there is no frame at all. Then Core Text takes over, which draws the whole scene.
        return isComplete ? commands : nil
    }

    /// Loads what the skull needs when it comes, and lets go of it when it leaves.
    private func updateSkull(_ skull: Skull?) -> Bool {
        guard let skull else {
            skullMaps = nil
            swarm = nil
            return true
        }
        if skullMaps == nil {
            let description = MTLTextureDescriptor()
            description.textureType = .type2DArray
            description.pixelFormat = .r8Unorm
            description.width = SkullMap.columns
            description.height = SkullMap.rows
            description.arrayLength = SkullMap.angles
            skullMaps = device.makeTexture(descriptor: description)
            let size = SkullMap.columns * SkullMap.rows
            skull.map.bytes.withUnsafeBytes { bytes in
                for angle in 0..<SkullMap.angles {
                    skullMaps?.replace(
                        region: MTLRegionMake2D(0, 0, SkullMap.columns, SkullMap.rows), mipmapLevel: 0, slice: angle,
                        withBytes: bytes.baseAddress! + angle * size, bytesPerRow: SkullMap.columns, bytesPerImage: size)
                }
            }
        }
        if skull.particles.isEmpty {
            swarm = nil
        } else if swarm?.seed != skull.seed {
            swarm = Fault.current == .swarm ? nil : device.makeBuffer(
                bytes: skull.particles, length: skull.particles.count * MemoryLayout<SkullParticle>.stride
            ).map { (skull.seed, $0) }
        }
        return skullMaps != nil && (swarm != nil || skull.particles.isEmpty)
    }

    /// Last, because it darkens what is behind it. False if there is a caption but no memory for it.
    private func drawCaption(
        of scene: RainScene, scale: Double, viewport: SIMD2<Float>, with encoder: MTLRenderCommandEncoder
    ) -> Bool {
        guard let caption = scene.caption, let skull = scene.skull, let atlas = atlases.last,
              CaptionRaster.canShow(caption, scale: scale)
        else {
            captionTextures = nil
            return true
        }
        guard let raster = captions.raster(for: caption, scale: scale) else { return false }
        if captionTextures?.raster !== raster {
            // Always new textures, because the GPU may still be reading the old ones.
            captionTextures = Fault.current == .caption ? nil : raster.makeTextures(device: device).map { (raster, $0) }
        }
        guard let textures = captionTextures?.textures else { return false }
        let ticks = (scene.time * 1.5).rounded(.down)
        // On whole pixels the letters are sharpest, but if they move, they must not jump from pixel to pixel.
        func placed(_ value: Double) -> Float { Float(scene.settings.protection == nil ? value.rounded() : value) }
        var uniforms = CaptionUniforms(
            trailColor: SIMD4(scene.palette.trail, 1),
            frame: SIMD4(
                placed(caption.centerX * scale - Double(raster.width) / 2),
                placed(caption.centerY * scale - Double(raster.height) / 2), Float(raster.width), Float(raster.height)),
            viewport: viewport, atlasTiles: atlas.tiles,
            cellPixels: SIMD2(Float(skull.place.cellWidth * scale), Float(skull.place.cellHeight * scale)),
            tilePixels: Float(atlas.tilePixels),
            // Apart, because a Float cannot count for days in small steps.
            ticks: UInt32(ticks), tickPart: Float(scene.time * 1.5 - ticks), glyphCount: UInt32(glyphSet.count), light: Float(caption.light)
        )
        encoder.setRenderPipelineState(pipelines.caption)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<CaptionUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<CaptionUniforms>.stride, index: 1)
        encoder.setFragmentTexture(atlas.texture, index: 0)
        encoder.setFragmentTextures(textures, range: 1..<4)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        return true
    }

    private func updateAtlases(cells: [Double], scale: Double) -> Bool {
        let sizes = cells.map { $0 * scale }
        guard sizes != atlases.map(\.cellPixels) else { return true }
        // Keep those that still fit, so that the skull's coming and going costs only one new atlas.
        let updated = sizes.compactMap { size in
            atlases.first { $0.cellPixels == size } ?? GlyphAtlas(glyphSet: glyphSet, cellPixels: size, device: device)
        }
        guard updated.count == sizes.count else { return false }
        atlases = updated
        return true
    }

    /// Makes a new buffer only when the size changes. A frame that is still being drawn keeps the old one alive.
    private func frameBuffer(slot: Int?, length: Int) -> MTLBuffer? {
        if let slot, let buffer = buffers[slot], buffer.length == length { return buffer }
        let buffer = device.makeBuffer(length: max(256, length), options: .storageModeShared)
        if let slot { buffers[slot] = buffer }
        return buffer
    }
}
