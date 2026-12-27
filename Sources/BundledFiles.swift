// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation

/// The files that the saver opens from its bundle. macOS may load a bundle although its seal is broken, and font files
/// are complicated enough to attack a program with. So only files that are exactly the known ones are ever parsed;
/// for any other the saver does without, as if it were missing.
enum BundledFiles {
    /// Size and SHA-256. After a change of a file run `shasum -a 256` on it and update its line; a unit test compares them.
    static let known: [String: (size: Int, hash: String)] = [
        "skull.map": (251328, "b660669c12c664aee6298ef9fb10ff1cc9d1f21464fec89d5defdc2c5fb007f5"),
        "Audiowide-Regular.ttf": (69916, "c7c0f2b0f6fad8c623e31772ce79f94a4edb9321ffce9fce978ea892d20ae730"),
        "MajorMonoDisplay-Regular.ttf": (126788, "3f2ee71c2b8464f065bf960a148be81d68fcc13385df87737928f948208dffc6"),
        "Michroma-Regular.ttf": (64344, "b62301163788bc5b7f8fcac0b74b184e34e1827e577b499ecb724da065098f87"),
        "Orbitron.ttf": (38576, "f42db2dd16e642258e35782916eceb1dcdbea06fb958d77ad71dc5963587e8fd"),
        "Oxanium.ttf": (43536, "2ce01d946e1e1ffc8d7eecfffbda8623bedd63eaf811a20488c4b69af45babb0"),
        "ShareTechMono-Regular.ttf": (43272, "9ceab1f87414829af259c0f537573ae03ef7dd3147c0b27a36a1a0beb6732677"),
        "Syncopate-Bold.ttf": (63964, "c71f5a40a83115518443c13474e5132804f4a91ce26e26fd9718cd3814ad4b2e"),
        "Tektur.ttf": (163160, "a4c451e5336874811267c2a514efa09bca7bc8cabf32a310f0b44e111eacb933"),
    ]

    static let fonts = known.keys.filter { $0.hasSuffix(".ttf") }.sorted()

    /// The checked bytes themselves, so that nobody can exchange the file between the check and its use.
    static func read(_ name: String, in folder: URL) -> Data? {
        guard let (size, hash) = known[name] else { return nil }
        // O_NONBLOCK, because opening a pipe in the place of the file would wait for ever.
        let file = open(folder.appendingPathComponent(name).path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var status = stat()
        // The size comes first, so that a huge file is not read into memory.
        guard fstat(file, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_size == size,
              let data = try? handle.read(upToCount: size), data.count == size,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == hash
        else { return nil }
        return data
    }
}
