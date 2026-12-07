//
//  ControlCenterControl.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// A Control Center control that the user pinned into the menu bar on macOS 27.
///
/// macOS places pinned controls (Screenshot, Timer, Dark Mode, Stage Manager, the controls of
/// other apps' widget extensions, …) by itself: neither a Command-drag nor holzBar reaches them,
/// so holzBar treats them as immovable.
///
/// The title holzBar reads for such an item is the control's structured identity, its parts
/// separated by colons:
///
///     <device>:<container bundle>:<extension bundle>:<kind>[:<instance UUID>]
///
/// The device part is empty for a control of this Mac; the other three parts are never empty.
/// macOS gives every placement of a control a new instance UUID (two pinned Stage Manager
/// controls carry two UUIDs, and a control unpinned and pinned again gets a new one), so the
/// identity holzBar stores leaves the UUID out (``identityTitle(_:)``).
nonisolated enum ControlCenterControl {
    /// The bundle identifier of the process that hosts the pinned controls on macOS 27: the
    /// menu bar agent, which owns the system's own items too.
    static let namespace = "com.apple.MenuBarAgent"

    /// The separator between the parts of a control's title.
    private static let separator: Character = ":"

    /// The number of parts of a title without the instance UUID: the empty device part and the
    /// three non-empty bundle and kind parts.
    private static let identityPartCount = 4

    /// Whether `title` has the shape of a pinned control's title, with or without the instance
    /// UUID.
    static func isPinnedControlTitle(_ title: String) -> Bool {
        controlParts(of: title) != nil
    }

    /// Whether the item of `namespace` titled `title` is a pinned control.
    ///
    /// Both must match: an app cannot make its own item immovable by giving it a control's
    /// title.
    static func isPinnedControl(namespace: String, title: String) -> Bool {
        namespace == Self.namespace && isPinnedControlTitle(title)
    }

    /// The title a pinned control is known by: its title without the instance UUID.
    ///
    /// Every other title, and a control's title that has no UUID, is returned as it is, so the
    /// function can be applied twice.
    static func identityTitle(_ title: String) -> String {
        guard let parts = controlParts(of: title), parts.count > identityPartCount else {
            return title
        }
        return parts.prefix(identityPartCount).joined(separator: String(separator))
    }

    /// The parts of `title` when it has a control's shape, or `nil`.
    private static func controlParts(of title: String) -> [Substring]? {
        let parts = title.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count == identityPartCount || parts.count == identityPartCount + 1 else {
            return nil
        }
        // The device part is empty for this Mac's controls; the bundles and the kind never are.
        guard parts[0].isEmpty, parts[1..<identityPartCount].allSatisfy({ !$0.isEmpty }) else {
            return nil
        }
        if parts.count > identityPartCount, UUID(uuidString: String(parts[identityPartCount])) == nil {
            return nil
        }
        return parts
    }
}
