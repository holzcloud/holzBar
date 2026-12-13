//
//  ConcealmentFollowUp27.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics
import Foundation

/// Decides whether a concealment update needs its follow-up, the read of the bar and the checks
/// that run once the bar has settled.
///
/// Only an update that Settings alone started may skip it, because Settings never touches the
/// bar. Every other trigger can change the bar without changing the target (a section move of an
/// item that stays unconcealed, a drag, an item macOS draws again), so it always follows up.
nonisolated struct ConcealmentFollowUp27: Sendable {
    /// What a follow-up's checks look at, apart from the assertions.
    struct Basis: Equatable, Sendable {
        /// The sets the update asks the assertions to conceal.
        let target: [Set<String>]

        /// The display with the active menu bar: the checks look at the bar there.
        let activeDisplayID: CGDirectDisplayID?

        /// The displays with their frames: what a notch covers depends on them.
        let displayFrames: [CGDirectDisplayID: CGRect]

        /// Whether the active space is fullscreen: a fullscreen space swaps the bar holzBar's own
        /// item lives in.
        let isFullscreen: Bool
    }

    /// The basis of the last follow-up that ran; `nil` before the first.
    private var lastBasis: Basis?

    init() {}

    /// Whether the update needs its follow-up. When it does, its basis becomes the last one.
    ///
    /// - Parameters:
    ///   - basis: The basis taken when the update was queued.
    ///   - barMayHaveChanged: Whether the update activated or released an assertion, renewed
    ///     them or failed.
    ///   - onlySettingsChanged: Whether Settings alone started the update.
    mutating func needsFollowUp(basis: Basis, barMayHaveChanged: Bool, onlySettingsChanged: Bool) -> Bool {
        guard !onlySettingsChanged || barMayHaveChanged || basis != lastBasis else {
            return false
        }
        lastBasis = basis
        return true
    }
}
