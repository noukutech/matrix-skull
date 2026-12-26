// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

// The saver only opens files that it knows. Run by OptionsTests.
import Foundation

@MainActor
enum BundledFilesTests {
    static func expect(_ condition: Bool, _ message: String, line: Int = #line) {
        RainSimulationTests.expect(condition, message, line: line)
    }

    static func run() {
        let project = URL(fileURLWithPath: "Resources")
        for name in BundledFiles.known.keys {
            let folder = name == "skull.map" ? project : project.appendingPathComponent("Fonts")
            expect(BundledFiles.read(name, in: folder) != nil, "\(name) has changed: update its line in BundledFiles.swift")
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: "Resources/Fonts")) ?? []
        expect(files.filter { !$0.hasSuffix(".txt") }.sorted() == BundledFiles.fonts, "every font of the bundle is known, and no other")
        refusesOthers(project)
    }

    private static func refusesOthers(_ project: URL) {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("MatrixSkull-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("skull.map")
        try! manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        expect(BundledFiles.read("skull.map", in: folder) == nil, "a missing file")
        let good = try! Data(contentsOf: project.appendingPathComponent("skull.map"))
        try! good.write(to: file)
        expect(BundledFiles.read("skull.map", in: folder) == good, "a true copy opens")
        expect(BundledFiles.read("other.map", in: folder) == nil, "an unknown name does not")
        var changed = good
        changed[changed.count / 2] ^= 1
        for (what, data) in [("one changed bit", changed), ("one byte more", good + [0]), ("one byte less", good.dropLast()), ("nothing", Data())] {
            try! data.write(to: file)
            expect(BundledFiles.read("skull.map", in: folder) == nil, "refuses \(what)")
        }
        try! manager.removeItem(at: file)
        expect(mkfifo(file.path, 0o600) == 0 && BundledFiles.read("skull.map", in: folder) == nil, "a pipe neither opens nor blocks")
        try! manager.removeItem(at: file)
        try! manager.createDirectory(at: file, withIntermediateDirectories: false)
        expect(BundledFiles.read("skull.map", in: folder) == nil, "nor does a folder")
    }
}
