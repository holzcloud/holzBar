//
//  LaunchReadGate.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Holds back the events that arrive while the first read of the items and the restore of the
/// launch run.
///
/// A newer read cancels the running one, so the first read must not be overtaken: its observers
/// are registered before it starts, record here that something changed, and one follow-up read
/// runs once the launch work ended. A read that is asked for directly meanwhile follows the
/// first read (``LeadingRun``).
nonisolated struct LaunchReadGate: Equatable, Sendable {
    /// What happened.
    enum Event: Sendable {
        /// Something that may have changed the items.
        case items
        /// The Menu Bar Layout pane was shown, which lists every item.
        case layoutShown
        /// An application launched, whose items may have to go back to their sections.
        case applicationLaunch
    }

    /// What has to run once the launch work ended.
    struct FollowUp: Equatable, Sendable {
        /// Whether the items are read again.
        var readsItems = false
        /// Whether that read asks every process.
        var asksEveryone = false
        /// Whether the restore after an application launched runs.
        var restoresLaunchedApps = false

        /// Nothing to do.
        static let none = FollowUp()
    }

    /// Whether the launch work ended.
    private(set) var isLaunchWorkDone = false

    /// What the recorded events ask for.
    private var pending = FollowUp.none

    /// Notes an event.
    ///
    /// - Returns: Whether the caller may act on it now. While the launch work runs the event is
    ///   recorded instead.
    mutating func note(_ event: Event) -> Bool {
        guard !isLaunchWorkDone else {
            return true
        }
        switch event {
        case .items:
            pending.readsItems = true
        case .layoutShown:
            pending.readsItems = true
            pending.asksEveryone = true
        case .applicationLaunch:
            pending.restoresLaunchedApps = true
        }
        return false
    }

    /// Ends the launch work.
    ///
    /// - Returns: What the events recorded meanwhile ask for; nothing on a second call.
    mutating func finishLaunch() -> FollowUp {
        isLaunchWorkDone = true
        defer {
            pending = .none
        }
        return pending
    }
}
