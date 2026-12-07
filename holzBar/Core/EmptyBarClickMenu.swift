//
//  EmptyBarClickMenu.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Decides whose menu a right-click on empty menu bar space opens: macOS's or holzBar's.
///
/// holzBar can open its own menu for a right-click (or Control-click) on empty menu bar space.
/// From macOS 27.2 the menu bar agent opens a menu of its own for the same click, and two menus
/// would fight. There a plain right-click is left to macOS, and holzBar's menu opens only with
/// ⌥ Option held. Before 27.2 a right-click opens holzBar's menu as it always did. The first
/// version is the maintainer's observation (27.2); earlier 27 releases were not available to
/// test.
nonisolated enum EmptyBarClickMenu {
    /// The first macOS version whose menu bar opens its own menu for the click.
    private static let firstSystemMenuVersion = (major: 27, minor: 2)

    /// Whether macOS `major.minor` opens its own menu for a right-click on empty menu bar space.
    static func systemOpensOwnMenu(major: Int, minor: Int) -> Bool {
        (major, minor) >= firstSystemMenuVersion
    }

    /// Whether a right-click on empty menu bar space opens holzBar's menu on macOS
    /// `major.minor`: always with ⌥ Option held, otherwise only where macOS opens none.
    static func opensHolzBarMenu(optionHeld: Bool, major: Int, minor: Int) -> Bool {
        optionHeld || !systemOpensOwnMenu(major: major, minor: minor)
    }

    /// Whether this Mac's macOS opens its own menu for the click.
    static var systemOpensOwnMenu: Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return systemOpensOwnMenu(major: version.majorVersion, minor: version.minorVersion)
    }

    /// Whether a right-click on empty menu bar space opens holzBar's menu on this Mac.
    static func opensHolzBarMenu(optionHeld: Bool) -> Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return opensHolzBarMenu(optionHeld: optionHeld, major: version.majorVersion, minor: version.minorVersion)
    }
}
