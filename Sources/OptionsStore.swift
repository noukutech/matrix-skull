// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import ScreenSaver

/// Keeps the options where macOS keeps those of every screen saver, separately for each user and Mac.
enum OptionsStore {
    /// The test host uses a name of its own, so that it neither sees nor changes the real options.
    private static let name = TestSwitch.optionsName ?? "io.github.noukutech.MatrixSkull"
    private static let key = "options"
    static let changed = Notification.Name("\(name).optionsChanged")

    static func load() -> RainOptions {
        let defaults = ScreenSaverDefaults(forModuleWithName: name)
        defaults?.synchronize()
        return RainOptions(stored: defaults?.dictionary(forKey: key))
    }

    /// Says whether macOS could write them.
    static func save(_ options: RainOptions) -> Bool {
        guard let defaults = ScreenSaverDefaults(forModuleWithName: name) else { return false }
        let earlier = defaults.object(forKey: key)
        // Nothing stored means the defaults, also those of later versions.
        if options == RainOptions() { defaults.removeObject(forKey: key) } else { defaults.set(options.stored, forKey: key) }
        guard defaults.synchronize() else {
            // Or this process would go on with options that are lost when it ends.
            defaults.set(earlier, forKey: key)
            defaults.synchronize()
            return false
        }
        DistributedNotificationCenter.default().postNotificationName(changed, object: nil, deliverImmediately: true)
        return true
    }
}
