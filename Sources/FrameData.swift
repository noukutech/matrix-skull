// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Metal

/// What the shaders need to know about one sheet of characters. The layouts here must match RainShaders.
struct SheetUniforms {
    var trailColor: SIMD4<Float>
    var leadColor: SIMD4<Float>
    var viewport: SIMD2<Float>
    var atlasTiles: SIMD2<Float>
    /// Size of a cell and top left corner of the grid, in pixels.
    var cell: SIMD2<Float>
    var origin: SIMD2<Float>
    var tilePixels: Float
    var layerBrightness: Float
    var glow: Float
    var rows: UInt32
}

struct SkullUniforms {
    var origin: SIMD2<Float>
    var cell: SIMD2<Float>
    var grid = SIMD2(Float(Skull.columns), Float(Skull.rows))
    var mapCells = SIMD2(Float(SkullMap.gridColumns), Float(Skull.rowsInMap))
    var now: Float
    var mix: Float
    var rainLight: Float
    var first: UInt32
    var falls: UInt32

    init(_ skull: Skull, scale: Double) {
        let place = skull.place, (first, amount) = skull.map.mix(yaw: skull.yaw)
        origin = SIMD2(Float(place.originX * scale), Float(place.originY * scale))
        cell = SIMD2(Float(place.cellWidth * scale), Float(place.cellHeight * scale))
        now = skull.now
        mix = amount
        rainLight = Float(skull.settings.rainOverSkull)
        self.first = UInt32(first)
        falls = skull.falls ? 1 : 0
    }
}

struct CaptionUniforms {
    var trailColor: SIMD4<Float>
    /// Left, top, width and height in pixels.
    var frame: SIMD4<Float>
    var viewport: SIMD2<Float>
    var atlasTiles: SIMD2<Float>
    var cellPixels: SIMD2<Float>
    var tilePixels: Float
    /// Whole changes of the letters' filling so far, and the part of the next one.
    var ticks: UInt32
    var tickPart: Float
    var glyphCount: UInt32
    var light: Float
    var unused: SIMD2<UInt32> = .zero
}

/// Everything that changes from frame to frame, written straight into one buffer that the GPU reads.
struct FrameData {
    let buffer: MTLBuffer
    private var used = 0

    /// Enough for the scene at any moment, so that the buffer never has to grow while the show runs.
    static func size(for scene: RainScene) -> Int {
        let cell = MemoryLayout<UInt32>.stride + MemoryLayout<UInt8>.stride, drop = MemoryLayout<RainSimulation.PackedDrop>.stride
        let rain = scene.layers.reduce(0) { $0 + $1.rain.columns * ($1.rain.rows * cell + drop) + 3 * alignment }
        let skull = Skull.rows * (Skull.columns * MemoryLayout<Skull.Cell>.stride + MemoryLayout<SkullRow>.stride) + 2 * alignment
        return rain + (scene.showsSkull || scene.skull != nil ? skull : 0)
    }

    private static let alignment = 256

    init(buffer: MTLBuffer) { self.buffer = buffer }

    /// Room for `count` values, and where it starts in the buffer.
    private mutating func reserve<Value>(_ count: Int, of type: Value.Type) -> (values: UnsafeMutablePointer<Value>, offset: Int) {
        let offset = used
        used = (used + count * MemoryLayout<Value>.stride + Self.alignment - 1) / Self.alignment * Self.alignment
        precondition(used <= buffer.length, "the buffer was made for another scene")
        return ((buffer.contents() + offset).assumingMemoryBound(to: type), offset)
    }

    mutating func copy<Value>(_ values: [Value]) -> Int {
        let room = reserve(values.count, of: Value.self)
        values.withUnsafeBufferPointer { if let start = $0.baseAddress { room.values.update(from: start, count: $0.count) } }
        return room.offset
    }

    /// The lit cells of a sheet of rain, its drops and its characters.
    mutating func add(_ rain: RainSimulation) -> (cells: Int, count: Int, drops: Int, glyphs: Int) {
        let drops = reserve(rain.columns, of: RainSimulation.PackedDrop.self), cells = reserve(rain.columns * rain.rows, of: UInt32.self)
        var count = 0
        rain.forEachDrop { column, drop, rows in
            drops.values[column] = drop
            for row in rows {
                cells.values[count] = UInt32(row) << 16 | UInt32(column)
                count += 1
            }
        }
        return (cells.offset, count, drops.offset, copy(rain.glyphs))
    }
}
