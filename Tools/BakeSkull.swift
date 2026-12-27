// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// Renders the skull that the characters form, as brightness maps seen from several angles.
//   BakeSkull <output file>
// The saver blends between the maps, because marching rays every frame would be far too slow.
import Foundation
import simd

typealias Point = SIMD3<Float>

// MARK: - Shape, as a signed distance. Y is up and Z points at the viewer; the skull is symmetric in X.

func ellipsoid(_ p: Point, _ center: Point, _ radii: Point) -> Float {
    let q = (p - center) / radii
    let k0 = length(q), k1 = length(q / radii)
    return k1 > 0 ? k0 * (k0 - 1) / k1 : -radii.min()
}

/// A rod with round ends of different sizes.
func rod(_ p: Point, _ a: Point, _ b: Point, _ ra: Float, _ rb: Float) -> Float {
    let along = min(1, max(0, dot(p - a, b - a) / length_squared(b - a)))
    return length(p - a - (b - a) * along) - (ra + (rb - ra) * along)
}

func join(_ d: Float, _ e: Float, _ k: Float) -> Float {
    let h = max(k - abs(d - e), 0) / k
    return min(d, e) - h * h * k / 4
}

func carve(_ d: Float, _ e: Float, _ k: Float) -> Float { -join(-d, e, k) }

func skull(_ point: Point) -> Float {
    let p = Point(abs(point.x), point.y, point.z)
    var d = ellipsoid(p, [0, 0.40, -0.18], [0.75, 0.72, 0.95])
    d = join(d, ellipsoid(p, [0, 0.42, 0.38], [0.60, 0.50, 0.44]), 0.25)  // forehead
    d = join(d, rod(p, [0.10, 0.17, 0.80], [0.52, 0.13, 0.60], 0.085, 0.08), 0.14)  // brow
    d = join(d, rod(p, [0.60, 0.10, 0.52], [0.60, -0.22, 0.50], 0.07, 0.07), 0.08)  // outer eye rim
    d = join(d, rod(p, [0.24, -0.30, 0.66], [0.60, -0.26, 0.48], 0.10, 0.105), 0.12)  // cheekbone
    d = join(d, rod(p, [0.62, -0.24, 0.44], [0.66, -0.14, -0.12], 0.055, 0.045), 0.08)  // cheek arch
    d = join(d, rod(p, [0, 0.12, 0.80], [0, -0.07, 0.90], 0.06, 0.045), 0.10)  // nose bridge
    d = join(d, ellipsoid(p, [0, -0.45, 0.50], [0.33, 0.30, 0.32]), 0.12)  // upper jaw
    d = carve(d, ellipsoid(p, [0.315, -0.045, 0.78], [0.215, 0.185, 0.42]), 0.05)  // eye socket
    d = carve(d, rod(p, [0.02, -0.15, 0.90], [0.09, -0.35, 0.80], 0.055, 0.115), 0.03)  // nose
    d = carve(d, ellipsoid(p, [0.93, 0.08, 0.30], [0.20, 0.36, 0.36]), 0.12)  // temple
    d = carve(d, ellipsoid(p, [0.56, -0.55, 0.42], [0.17, 0.21, 0.36]), 0.08)  // hollow cheek

    var jaw = rod(p, [0.62, -0.26, -0.06], [0.57, -0.80, 0.04], 0.085, 0.105)
    jaw = join(jaw, rod(p, [0.57, -0.80, 0.04], [0.24, -1.10, 0.52], 0.105, 0.12), 0.08)
    jaw = join(jaw, rod(p, [0.24, -1.10, 0.52], [0, -1.12, 0.60], 0.125, 0.135), 0.08)
    jaw = join(jaw, ellipsoid(p, [0, -0.98, 0.50], [0.27, 0.13, 0.17]), 0.08)
    d = min(d, jaw)

    for i in 0..<4 {
        let angle = (Float(i) + 0.5) * 0.34, width = 0.050 - 0.003 * Float(i)
        let x = 0.345 * sin(angle), z = 0.44 + 0.37 * cos(angle)
        d = min(d, rod(p, [x, -0.65, z], [x, -0.735, z + 0.005], width, width))
        d = min(d, rod(p, [0.95 * x, -0.855, z - 0.01], [0.95 * x, -0.92, z - 0.03], 0.93 * width, 0.93 * width))
    }
    return d
}

// MARK: - Rendering

struct Camera {
    let yaw: Float
    static let pitch: Float = 0.05

    /// From the viewer's axes to the skull's.
    func toModel(_ v: Point) -> Point {
        let (sp, cp) = (sin(Self.pitch), cos(Self.pitch)), (sy, cy) = (sin(yaw), cos(yaw))
        let t = Point(v.x, cp * v.y - sp * v.z, sp * v.y + cp * v.z)
        return Point(cy * t.x - sy * t.z, t.y, sy * t.x + cy * t.z)
    }
}

func brightness(x: Float, y: Float, camera: Camera) -> Float {
    let distance = { (v: Point) in skull(camera.toModel(v)) }
    var position = Point(x, y, 2.6), hit = false
    for _ in 0..<90 {
        let d = distance(position)
        if d < 0.002 { hit = true; break }
        position.z -= 0.7 * d
        if position.z < -2 { break }
    }
    guard hit else { return 0 }

    let e: Float = 0.003
    let normal = normalize(Point(
        distance(position + [e, 0, 0]) - distance(position - [e, 0, 0]),
        distance(position + [0, e, 0]) - distance(position - [0, e, 0]),
        distance(position + [0, 0, e]) - distance(position - [0, 0, e])))
    let light = normalize(Point(-0.45, 0.62, 0.65))
    let key = max(0, dot(normal, light))

    var shadow: Float = 1, travelled: Float = 0.03
    for _ in 0..<40 where travelled < 2 && shadow > 0.01 {
        let d = distance(position + normal * 0.01 + light * travelled)
        shadow = min(shadow, max(0, 9 * d / travelled))
        travelled += max(0.02, d * 0.7)
    }
    // How much of the surroundings the point can see, so that hollows are dark.
    var open: Float = 1
    for (step, weight) in zip([0.06, 0.14, 0.28, 0.45] as [Float], [0.4, 0.4, 0.4, 0.4] as [Float]) {
        open -= 0.85 * weight * max(0, 1 - distance(position + normal * step) / step)
    }
    open = max(0, open)
    let rim = pow(max(0, 1 - normal.z), 2.5)
    var b = (0.10 + 0.86 * pow(key, 1.35) * (0.25 + 0.75 * shadow)) * pow(open, 2.1) + 0.55 * rim * open
    let face = min(1, max(0, (0.42 - y) / 0.45))  // The face needs more light than the crown to be readable.
    b = pow(min(1, max(0, b)), 1 - 0.28 * face) * (0.80 + 0.55 * face)
    if open < 0.45 { b *= 0.35 + open }
    return min(1, max(0.03, b))
}

@main
struct BakeSkull {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            print("usage: BakeSkull <output file>")
            exit(2)
        }
        // These must match SkullMap in Sources/SkullMap.swift.
        let columns = 112, rows = 132, angles = 17, widest: Float = 0.62
        var bytes = [UInt8](repeating: 0, count: columns * rows * angles)
        bytes.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let output = buffer
            DispatchQueue.concurrentPerform(iterations: rows * angles) { job in
                let row = job % rows, angle = job / rows
                let camera = Camera(yaw: -widest + 2 * widest * Float(angle) / Float(angles - 1))
                for column in 0..<columns {
                    let x = -1.12 + 2.24 * (Float(column) + 0.5) / Float(columns)
                    let y = 1.30 - 2.65 * (Float(row) + 0.5) / Float(rows)
                    output[job * columns + column] = UInt8((brightness(x: x, y: y, camera: camera) * 255).rounded())
                }
            }
        }
        try Data(bytes).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        print("Wrote \(bytes.count) bytes to \(CommandLine.arguments[1])")
    }
}
