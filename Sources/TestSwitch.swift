// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import Foundation

/// Settings from the environment for the test host. In a release build they are always nil, whatever the environment
/// says, so that nobody can switch Metal off or point an installed saver at other options.
enum TestSwitch {
    static var seed: String? { value("MATRIXSKULL_SEED") }
    static var optionsName: String? { value("MATRIXSKULL_OPTIONS_NAME") }
    static var metalFault: String? { value("MATRIXSKULL_METAL_FAULT") }

    /// Asks each time, because a test can start and end a fault while the saver runs.
    @inline(__always)
    private static func value(_ name: StaticString) -> String? {
        #if TEST_HOOKS
        return getenv(name.description).map { String(cString: $0) }
        #else
        return nil
        #endif
    }
}
