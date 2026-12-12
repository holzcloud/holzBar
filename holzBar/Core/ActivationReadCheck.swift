//
//  ActivationReadCheck.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Whether an application switch can have changed the bar as a whole, so that every process has
/// to be read again. Otherwise the activated app is asked alone.
///
/// Each condition guards one way a switch moves items:
///
/// - Accessibility gives frames only for the display with the active menu bar, so a menu bar
///   that moved to another display has to be read there.
/// - A crowded bar folds items behind the overflow control, and they come back when there is
///   room again. So a read that showed the control, or left items folded, is not trusted.
/// - A wide application menu crowds the bar, so a menu that ends close to the items counts.
///
/// Anything unknown counts as a change.
nonisolated enum ActivationReadCheck {
    /// What the last read of the whole bar held.
    nonisolated struct LastRead: Equatable, Sendable {
        /// The display with the active menu bar at that read.
        let displayID: UInt32?
        /// Whether the system overflow control was on that display's bar.
        let showedOverflowControl: Bool
        /// How many items were folded behind it.
        let foldedCount: Int
        /// Where the run of items starts on that display, in global x.
        let itemsLeftEdge: Double?
    }

    /// How close to the items the application menu may end before it counts as crowding them:
    /// about two item widths.
    static let menuMargin: Double = 40

    /// Whether the switch needs a read of the whole bar.
    ///
    /// - Parameters:
    ///   - lastRead: The last read of the whole bar, `nil` before the first.
    ///   - activeDisplayID: The display with the active menu bar now.
    ///   - applicationMenuMaxX: Where the application menu on that display ends, in global x.
    static func needsRead(
        lastRead: LastRead?,
        activeDisplayID: UInt32?,
        applicationMenuMaxX: Double?
    ) -> Bool {
        guard let lastRead, let activeDisplayID, lastRead.displayID == activeDisplayID else {
            return true
        }
        if lastRead.showedOverflowControl || lastRead.foldedCount > 0 {
            return true
        }
        guard let leftEdge = lastRead.itemsLeftEdge, let applicationMenuMaxX else {
            return true
        }
        return applicationMenuMaxX + menuMargin >= leftEdge
    }
}

/// The processes activated since the last read that followed an activation.
///
/// That read waits for a pause, and several apps may be activated meanwhile, each of which may
/// have added its item as it came to the front, so all of them are asked.
nonisolated struct ActivatedApps: Sendable {
    private var pids = Set<Int32>()

    /// Whether a process that is not known was activated.
    private var hasUnknown = false

    /// Records an activation, `nil` when the activated process is not known.
    mutating func note(_ pid: Int32?) {
        if let pid {
            pids.insert(pid)
        } else {
            hasUnknown = true
        }
    }

    /// The processes to ask, and starts over. `nil` when there is none or one of them is not
    /// known, which calls for a read of the whole bar.
    mutating func take() -> Set<Int32>? {
        defer { self = ActivatedApps() }
        return hasUnknown || pids.isEmpty ? nil : pids
    }
}
