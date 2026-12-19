//
//  ReadoutStatusRows.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// A source of the status rows under the tiles of the System readouts tab. A source holds a
/// system listener or monitor, so it runs only while it is asked for.
nonisolated enum ReadoutStatusSource: CaseIterable, Sendable {
    /// The sound input device: the list of devices and the default.
    case input
}

/// Which status sources run.
nonisolated enum ReadoutStatusPlan {
    /// The sources that run: none while the hub is not visible (closed, or the Mac resting),
    /// whatever the choices are; while visible exactly the ones the choices ask for.
    static func sources(isVisible: Bool, showsInput: Bool, showsNetworkType: Bool) -> Set<ReadoutStatusSource> {
        guard isVisible else {
            return []
        }
        var sources = Set<ReadoutStatusSource>()
        if showsInput {
            sources.insert(.input)
        }
        return sources
    }
}
