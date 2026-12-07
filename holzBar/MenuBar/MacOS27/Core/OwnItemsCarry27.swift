//
//  OwnItemsCarry27.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

/// Decides whether holzBar's own items of the last read stand in for a read that missed them.
///
/// On macOS 27 holzBar reads every app's items through Accessibility. A read of holzBar's own
/// process can come back without its menu bar element while every other app answers. holzBar
/// is running that read, so its items cannot be gone; dropping them would make the Shelf and
/// the layout flicker and could start a section repair. A read that does return the bar is an
/// answer, even with no items, and replaces the last one (the caller keeps it).
nonisolated enum OwnItemsCarry27 {
    /// Whether the last read's own items stand in for this read.
    ///
    /// - Parameters:
    ///   - barReturned: Whether this read returned holzBar's menu bar element and its children.
    ///   - lastReadItemCount: How many own items the last read that returned the bar found.
    static func carriesLastRead(barReturned: Bool, lastReadItemCount: Int) -> Bool {
        !barReturned && lastReadItemCount > 0
    }
}
