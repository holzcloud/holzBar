//
//  ItemSpacingAvailability.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Where the Item spacing setting is offered.
///
/// AppKit reads `NSStatusItemSpacing` and `NSStatusItemSelectionPadding` once per process, and
/// whether macOS 27 honours them at all is not measured yet. Until a Mac shows it does, the
/// setting is off on macOS 27 and says so (fail safe); Reset stays usable there
/// to clear keys written on macOS 26.
nonisolated enum ItemSpacingAvailability {
    /// Whether macOS 27 honours the spacing keys; flip it when a check on a Mac shows they work.
    ///
    /// Not measured on a Mac yet, so it stays `false`, the fail-safe default.
    static let worksOnMacOS27 = false

    /// Whether the setting takes effect on the given major version of macOS.
    static func isAvailable(macOSMajor: Int) -> Bool {
        macOSMajor < 27 || worksOnMacOS27
    }
}
