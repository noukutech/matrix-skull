// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Foundation
import QuartzCore
import os

/// Fetches the next screen buffer ahead of time on its own queue, because `nextDrawable()` can block for a second.
/// At most one is fetched or waiting at any time. Unchecked, because Metal's objects are not marked Sendable;
/// all changing state is behind the lock.
final class DrawableSource: @unchecked Sendable {
    private struct State {
        var ready: CAMetalDrawable?
        var isFetching = false
    }

    private let layer: CAMetalLayer
    private let queue = DispatchQueue(label: "io.github.noukutech.MatrixSkull.drawables", qos: .userInteractive)
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    init(layer: CAMetalLayer) {
        self.layer = layer
    }

    /// Returns a buffer of the given size if one is waiting, and starts fetching the next.
    func take(size: CGSize) -> CAMetalDrawable? {
        let (drawable, shouldFetch) = state.withLockUnchecked { state in
            let ready = state.ready
            state.ready = nil
            let shouldFetch = !state.isFetching
            state.isFetching = true
            return (ready, shouldFetch)
        }
        if shouldFetch { queue.async { self.fetch() } }
        // One fetched before a resize has the old size and is dropped here.
        guard let drawable, drawable.texture.width == Int(size.width), drawable.texture.height == Int(size.height)
        else { return nil }
        return drawable
    }

    /// May give nil after waiting a second, for example while the display sleeps. The next `take` then tries again.
    private func fetch() {
        autoreleasepool {
            let drawable = layer.nextDrawable()
            state.withLockUnchecked {
                $0.ready = drawable
                $0.isFetching = false
            }
        }
    }
}
