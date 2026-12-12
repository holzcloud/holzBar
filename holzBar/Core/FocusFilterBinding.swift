//
//  FocusFilterBinding.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Remembers what a Focus filter changed, so the layout comes back when the Focus ends.
///
/// The system calls the filter with a profile when a Focus turns on, and with none when it
/// turns off. A profile that the user applied meanwhile is left alone.
nonisolated struct FocusFilterBinding: Equatable, Sendable {
    /// The profile the filter applied, while its Focus is on.
    private(set) var applied: String?
    /// The profile that was active before the filter applied its own.
    private(set) var previous: String?

    /// What a call of the filter asks of the profiles.
    struct Change: Equatable, Sendable {
        /// The profile to apply, or `nil` for none.
        var profile: String?
        /// Whether the profile that waits to be applied is dropped.
        var dropsWaiting = false
    }

    /// Records the call of the filter while a profile may still wait to be applied.
    ///
    /// The waiting profile is the one that is about to be the current one. When the Focus
    /// ends while its own profile still waits, the wait is dropped, and only a profile
    /// from before the Focus that is not the current one yet is applied in its place.
    ///
    /// - Parameters:
    ///   - requested: The profile of the filter, or `nil` when its Focus turned off.
    ///   - current: The profile that is applied now.
    ///   - waiting: The profile that waits to be applied, or `nil` for none.
    mutating func change(requested: String?, current: String?, waiting: String?) -> Change {
        guard requested == nil, let waiting, waiting == applied else {
            return Change(profile: profileToApply(requested: requested, current: waiting ?? current))
        }
        let before = previous
        applied = nil
        previous = nil
        return Change(profile: before == current ? nil : before, dropsWaiting: true)
    }

    /// Records the call of the filter and says which profile to apply, if any.
    ///
    /// - Parameters:
    ///   - requested: The profile of the filter, or `nil` when its Focus turned off.
    ///   - current: The profile that is applied now.
    /// - Returns: The name of the profile to apply, or `nil` for none.
    mutating func profileToApply(requested: String?, current: String?) -> String? {
        if let requested {
            // Another Focus replacing this one keeps the profile from before the first.
            if applied == nil {
                previous = current
            }
            applied = requested
            return requested == current ? nil : requested
        }
        defer {
            applied = nil
            previous = nil
        }
        guard let applied, applied == current, let previous, previous != current else {
            return nil
        }
        return previous
    }
}
