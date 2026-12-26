// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Foundation

/// Brightness maps of the skull seen from several angles, made by Tools/BakeSkull.swift.
struct SkullMap {
    static let columns = 112
    static let rows = 132
    /// Width divided by height of the area that one map shows.
    static let aspect = 2.24 / 2.65
    static let angles = 17
    private static let widest = 0.62
    /// Cells of the skull's grid that the map covers from left to right.
    static let gridColumns = aspect * Skull.rowsInMap / Skull.cellAspect
    /// Darker parts are not counted as part of the silhouette.
    private static let visible: Float = 0.05

    /// The skull from one angle. Positions are fractions of the map, from the top left.
    struct View {
        fileprivate(set) var values = [Float](repeating: 0, count: columns * rows)

        /// Brightness from 0 to 1; 0 where there is no skull.
        @inline(__always)
        func value(x: Double, y: Double) -> Float {
            let column = x * Double(columns) - 0.5, row = y * Double(rows) - 0.5
            guard column >= 0, row >= 0, column < Double(columns - 1), row < Double(rows - 1) else { return 0 }
            let c = Int(column), r = Int(row), index = r * columns + c
            let fx = Float(column - Double(c)), fy = Float(row - Double(r))
            let top = values[index] * (1 - fx) + values[index + 1] * fx
            let bottom = values[index + columns] * (1 - fx) + values[index + columns + 1] * fx
            return top * (1 - fy) + bottom * fy
        }

        /// The same for the middle of a cell of the skull's grid.
        @inline(__always)
        func value(column: Float, row: Float) -> Float {
            value(
                x: 0.5 + (Double(column) + 0.5 - Double(Skull.columns) / 2) / gridColumns,
                y: (Double(row) + 0.5) / Skull.rowsInMap)
        }
    }

    /// All angles one after the other, each row by row.
    let bytes: [UInt8]
    /// The visible part seen from the front, in fractions of the map.
    private(set) var silhouette = (left: 0.0, top: 0.0, right: 1.0, bottom: 1.0)

    /// Refuses any other size, because `view` reads without checking each position.
    init?(data: Data) {
        guard data.count == Self.columns * Self.rows * Self.angles else { return nil }
        bytes = Array(data)
        let front = view(yaw: 0).values
        let lit = front.indices.filter { front[$0] > Self.visible }
        let columns = lit.map { $0 % Self.columns }, rows = lit.map { $0 / Self.columns }
        guard let left = columns.min(), let right = columns.max(), let top = rows.min(), let bottom = rows.max()
        else { return nil }
        silhouette = (
            Double(left) / Double(Self.columns), Double(top) / Double(Self.rows), Double(right + 1) / Double(Self.columns),
            Double(bottom + 1) / Double(Self.rows))
    }

    /// Height of a row of the skull's grid, from 0 at the top of the silhouette to 1 at its bottom.
    func v(row: Int) -> Double {
        ((Double(row) + 0.5) / Skull.rowsInMap - silhouette.top) / (silhouette.bottom - silhouette.top)
    }

    /// The two pictures to mix for an angle, and how much of the second.
    func mix(yaw: Double) -> (first: Int, amount: Float) {
        let position = min(1, max(0, (yaw / Self.widest + 1) / 2)) * Double(Self.angles - 1)
        let first = min(Self.angles - 2, Int(position))
        return (first, Float(position - Double(first)))
    }

    func view(yaw: Double) -> View {
        let (first, mix) = mix(yaw: yaw)
        let size = Self.columns * Self.rows
        var view = View()
        bytes.withUnsafeBufferPointer { bytes in
            view.values.withUnsafeMutableBufferPointer { values in
                for index in 0..<size {
                    let a = Float(bytes[first * size + index]), b = Float(bytes[(first + 1) * size + index])
                    values[index] = (a + (b - a) * mix) / 255
                }
            }
        }
        return view
    }
}
