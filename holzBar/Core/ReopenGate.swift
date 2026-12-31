//
//  ReopenGate.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: ignoring reopen requests that are not the user's, follows
//  MonitorControl (https://github.com/MonitorControl/MonitorControl, MIT License)
//

import Foundation

/// Decides whether a reopen of the running app opens Settings.
///
/// A reopen opens Settings only when it comes from a user launch: every identity that could be
/// read from the event (the sender and, when the system relayed the event, the original sender)
/// must be one of ``launchers``. A reopen with no readable identity is ignored, and so is one
/// that arrives less than ``minimumInterval`` after the last reopen that opened Settings.
///
/// The gate holds no state and reads no clock: the caller passes the current time and the
/// time Settings was last opened by a reopen.
nonisolated enum ReopenGate {
    /// Why a reopen was ignored. The raw values are fixed words that are safe to log.
    enum Reason: String, Equatable, Sendable {
        case unknownSender = "unknown sender"
        case notUserLaunch = "not a user launch"
        case rateLimited = "rate limited"
    }

    /// What to do with one reopen.
    enum Decision: Equatable, Sendable {
        case openSettings
        case ignore(Reason)
    }

    /// The bundle identifiers of the apps through which a user launches holzBar: the Dock,
    /// the Finder, Spotlight, the Apps app (macOS 26 and later) and Launchpad (macOS 14 and 15).
    static let launchers: [String] = [
        "com.apple.dock",
        "com.apple.finder",
        "com.apple.Spotlight",
        "com.apple.apps.launcher",
        "com.apple.launchpad.launcher",
        // macOS 27 runs Spotlight's UI inside the Siri AI app (com.apple.campo).
        "com.apple.campo",
    ]

    /// The shortest time between two reopens that open Settings.
    static let minimumInterval: Duration = .seconds(2)

    /// The launchers, lowercased, for comparison without regard to case.
    private static let lowercasedLaunchers = Set(launchers.map { $0.lowercased() })

    /// Whether a bundle identifier is one of the launchers, without regard to case.
    static func isLauncher(_ bundleIdentifier: String) -> Bool {
        lowercasedLaunchers.contains(bundleIdentifier.lowercased())
    }

    /// Decides one reopen.
    ///
    /// - Parameters:
    ///   - sender: The bundle identifier of the process that sent the event, or `nil` when it
    ///     could not be determined.
    ///   - originalSender: The bundle identifier of the process on whose behalf the event was
    ///     sent, or `nil` when it could not be determined.
    ///   - now: The current time.
    ///   - lastOpened: When a reopen last opened Settings, or `nil` if none has.
    static func decide(
        sender: String?,
        originalSender: String?,
        now: ContinuousClock.Instant,
        lastOpened: ContinuousClock.Instant?
    ) -> Decision {
        let identities = [sender, originalSender].compactMap(\.self)
        guard !identities.isEmpty else {
            return .ignore(.unknownSender)
        }
        guard identities.allSatisfy(isLauncher) else {
            return .ignore(.notUserLaunch)
        }
        if let lastOpened, now - lastOpened < minimumInterval {
            return .ignore(.rateLimited)
        }
        return .openSettings
    }
}
