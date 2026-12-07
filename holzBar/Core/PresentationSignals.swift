//
//  PresentationSignals.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Whether the screen is shown to someone else, for what holzBar keeps private then.
///
/// Only signals that need no permission and no polling: a display in a mirror set (read
/// when it is asked) and macOS's screen sharing agent among the running applications (read
/// when it is asked). holzBar never polls.
nonisolated enum PresentationSignals {
    /// The bundle identifier of macOS's per-user screen sharing agent, which runs while
    /// another Mac views or controls this one.
    static let screenSharingAgentBundleID = "com.apple.screensharing.agent"

    /// Whether the screen is presented: a display is mirrored or the screen is shared.
    ///
    /// - Parameters:
    ///   - mirroredDisplays: The number of active displays in a mirror set.
    ///   - runningBundleIDs: The bundle identifiers of the running applications.
    static func isPresenting(mirroredDisplays: Int, runningBundleIDs: Set<String>) -> Bool {
        mirroredDisplays > 0 || runningBundleIDs.contains(screenSharingAgentBundleID)
    }
}
