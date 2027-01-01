// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("ItemImageFolder")
struct ItemImageFolderTests {
    /// A folder of its own for one test, standing in for the user's Library.
    private struct Sandbox {
        let root: URL
        var caches: URL { root.appending(path: "Caches", directoryHint: .isDirectory) }
        var applicationSupport: URL { root.appending(path: "Application Support", directoryHint: .isDirectory) }
        var cached: URL { caches.appending(path: "com.holzcloud.holzBar/ItemImages", directoryHint: .isDirectory) }
        var legacyParent: URL { applicationSupport.appending(path: "holzBar", directoryHint: .isDirectory) }
        var legacy: URL { legacyParent.appending(path: "ItemImages", directoryHint: .isDirectory) }

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func write(_ names: [String], in folder: URL, content: String = "x") throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in names {
                try Data(content.utf8).write(to: folder.appending(path: name))
            }
        }

        func link(_ link: URL, to target: URL) throws {
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                atPath: String(link.path(percentEncoded: false).dropLast(link.hasDirectoryPath ? 1 : 0)),
                withDestinationPath: target.path(percentEncoded: false)
            )
        }

        func contents(of folder: URL) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
        }

        func exists(_ url: URL) -> Bool {
            FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        }

        @discardableResult
        func removeStoredImages() throws -> Int {
            try ItemImageFolder.removeStoredImages(
                cachesDirectory: caches,
                applicationSupportDirectory: applicationSupport,
                bundleIdentifier: "com.holzcloud.holzBar"
            )
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test("Both folders of stored pictures are deleted, and nothing next to them")
    func bothFoldersAreDeleted() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try sandbox.write(["index.json", "version.txt", "0123456789abcdef.png"], in: sandbox.cached)
        try sandbox.write(["a.png"], in: sandbox.legacy)
        try sandbox.write(["Other"], in: sandbox.cached.deletingLastPathComponent())
        try sandbox.write(["Scripts.json"], in: sandbox.legacyParent)

        #expect(try sandbox.removeStoredImages() == 2)

        #expect(!sandbox.exists(sandbox.cached))
        #expect(!sandbox.exists(sandbox.legacy))
        #expect(try sandbox.contents(of: sandbox.cached.deletingLastPathComponent()) == ["Other"])
        #expect(try sandbox.contents(of: sandbox.legacyParent) == ["Scripts.json"])
    }

    @Test("An old index that names paths outside the folder deletes nothing there")
    func indexNamesAreNotFollowed() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let documents = sandbox.root.appending(path: "Downloads", directoryHint: .isDirectory)
        try sandbox.write(["keep.txt"], in: documents)
        let index = """
        {"a:Item-0":{"fileName":"../../../Downloads/keep.txt","scale":2},"b:Item-0":{"fileName":"../../../Downloads","scale":2}}
        """
        try sandbox.write(["index.json"], in: sandbox.cached, content: index)

        #expect(try sandbox.removeStoredImages() == 1)

        #expect(try sandbox.contents(of: documents) == ["keep.txt"])
    }

    @Test("A link in the folder's place is removed, not followed")
    func linkIsNotFollowed() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let documents = sandbox.root.appending(path: "Downloads", directoryHint: .isDirectory)
        try sandbox.write(["keep.txt"], in: documents)
        try sandbox.link(sandbox.cached, to: documents)

        #expect(try sandbox.removeStoredImages() == 1)

        #expect(try sandbox.contents(of: documents) == ["keep.txt"])
        #expect(try sandbox.contents(of: sandbox.cached.deletingLastPathComponent()).isEmpty)
    }

    @Test("Nothing is deleted below a folder that is a link")
    func linkedParentIsLeftAlone() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let documents = sandbox.root.appending(path: "Documents", directoryHint: .isDirectory)
        try sandbox.write(["keep.txt"], in: documents.appending(path: "ItemImages", directoryHint: .isDirectory))
        try sandbox.link(sandbox.cached.deletingLastPathComponent(), to: documents)

        #expect(try sandbox.removeStoredImages() == 0)

        #expect(try sandbox.contents(of: documents.appending(path: "ItemImages")) == ["keep.txt"])
    }

    @Test("Nothing happens without stored pictures")
    func nothingToDelete() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }

        #expect(try sandbox.removeStoredImages() == 0)
        #expect(try sandbox.contents(of: sandbox.root).isEmpty)
    }

    @Test("The old holzBar folder goes when the pictures were all it held")
    func emptyOldFolderIsRemoved() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try sandbox.write(["a.png"], in: sandbox.legacy)

        try sandbox.removeStoredImages()

        #expect(!sandbox.exists(sandbox.legacyParent))
        #expect(sandbox.exists(sandbox.applicationSupport))
    }
}
