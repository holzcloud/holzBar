//
//  ItemImageFolder.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Deletes the menu bar item pictures that earlier versions kept on disk.
///
/// The pictures show other apps' items (message counts, VPN state, names), which a process
/// without Screen Recording could read from the files. holzBar holds them in memory only
/// now, and removes what is left in the caches (`~/Library/Caches/<bundle>/ItemImages`) and,
/// from older versions, in `~/Library/Application Support/holzBar/ItemImages`.
///
/// Only those two folders are deleted, whatever their files or an old index in them name.
nonisolated enum ItemImageFolder {
    /// Deletes both folders, and the old `holzBar` folder in Application Support when nothing
    /// else is left in it.
    ///
    /// A symbolic link in the folder's place is removed, not followed, and nothing is deleted
    /// below a folder that is itself a link.
    ///
    /// - Parameters:
    ///   - cachesDirectory: The user's caches folder.
    ///   - applicationSupportDirectory: The user's Application Support folder.
    ///   - bundleIdentifier: holzBar's bundle identifier, which names its caches folder.
    ///   - fileManager: The file manager to use.
    /// - Returns: How many folders were deleted.
    @discardableResult
    static func removeStoredImages(
        cachesDirectory: URL,
        applicationSupportDirectory: URL,
        bundleIdentifier: String,
        fileManager: FileManager = .default
    ) throws -> Int {
        let cached = cachesDirectory.appending(path: "\(bundleIdentifier)/ItemImages")
        let legacy = applicationSupportDirectory.appending(path: "holzBar/ItemImages")
        var removed = 0
        var firstError: Error?
        for folder in [cached, legacy] {
            guard type(of: folder.deletingLastPathComponent(), fileManager) == .typeDirectory, type(of: folder, fileManager) != nil else {
                continue
            }
            do {
                try fileManager.removeItem(atPath: path(folder))
                removed += 1
            } catch {
                firstError = firstError ?? error
            }
        }
        let parent = legacy.deletingLastPathComponent()
        if
            type(of: parent, fileManager) == .typeDirectory,
            try fileManager.contentsOfDirectory(atPath: path(parent)).isEmpty
        {
            try fileManager.removeItem(atPath: path(parent))
        }
        if let firstError {
            throw firstError
        }
        return removed
    }

    /// The path without a trailing slash: POSIX follows a link named with one.
    private static func path(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// The type of the file at the place itself, not of what a link there points to; `nil`
    /// when there is nothing.
    private static func type(of url: URL, _ fileManager: FileManager) -> FileAttributeType? {
        (try? fileManager.attributesOfItem(atPath: path(url)))?[.type] as? FileAttributeType
    }
}
