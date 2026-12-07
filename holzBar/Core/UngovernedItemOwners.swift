//
//  UngovernedItemOwners.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The processes whose menu bar items holzBar never moves by itself.
///
/// Wine, and CrossOver which is built on it, show the system-tray icons of Windows programs in
/// the macOS menu bar. All of them belong to one Wine process, the Windows shell `explorer.exe`,
/// which hosts the Windows tray and has no bundle identifier, so below macOS 27 its items carry
/// its process name as their namespace. Wine places these icons again by itself, so holzBar's
/// automatic passes (restoring sections, placing new items, ordering, repairing) would fight it
/// in a loop. The user can still move such an item: a drag, the Layout pane, a profile, or
/// opening it from the Shelf, search or a group.
///
/// macOS 27's item provider reads only processes with a bundle, so the list matters below
/// macOS 27 only.
nonisolated enum UngovernedItemOwners {
    /// The process names, in lower case.
    static let processNames: Set<String> = ["explorer.exe"]

    /// Whether `namespace` is one of ``processNames``, ignoring case.
    static func contains(namespace: String) -> Bool {
        processNames.contains(namespace.lowercased())
    }

    /// Whether a pass may move an item into place.
    ///
    /// - Parameters:
    ///   - isUngoverned: Whether the item belongs to one of ``processNames``.
    ///   - arrangedByUser: Whether the pass applies the user's own arrangement (a profile, the
    ///     Layout pane) rather than an automatic one.
    static func allowsReconciling(isUngoverned: Bool, arrangedByUser: Bool) -> Bool {
        arrangedByUser || !isUngoverned
    }
}
