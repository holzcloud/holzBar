//
//  Relaunch.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The hand-off between an instance of holzBar that relaunches itself and the new instance.
///
/// The old instance starts the new one with its process identifier in the environment, then
/// quits. The new instance waits until the old one has quit, for at most ``waitTimeout``,
/// before it sets up, so it never registers hotkeys or status items while the old instance
/// still holds them.
nonisolated enum Relaunch {
    /// The environment variable that names the previous instance's process identifier.
    static let previousInstanceKey = "HOLZBAR_PREVIOUS_INSTANCE"

    /// How long the new instance waits for the previous one to quit.
    static let waitTimeout: Duration = .seconds(10)

    /// What the new instance does about Screen Recording once it has set up.
    ///
    /// macOS answers only one request for it in each process, and after `tccutil` removed
    /// the app's entry, only a new process can put the app back into the list, switched off.
    enum ScreenRecordingRequest: String {
        /// Ask, so that holzBar is listed again.
        case register
        /// Ask and open the pane of System Settings.
        case grant
    }

    /// The environment variable that names the request the new instance makes.
    static let screenRecordingKey = "HOLZBAR_SCREEN_RECORDING"

    /// The environment that hands the previous instance over to the new one.
    ///
    /// - Parameter previousPID: The process identifier of the instance that relaunches.
    /// - Parameter screenRecording: What the new instance asks for, if anything.
    static func environment(
        previousPID: pid_t,
        screenRecording: ScreenRecordingRequest? = nil
    ) -> [String: String] {
        var environment = [previousInstanceKey: String(previousPID)]
        environment[screenRecordingKey] = screenRecording?.rawValue
        return environment
    }

    /// The Screen Recording request named in `environment`, or `nil`.
    static func screenRecordingRequest(in environment: [String: String]) -> ScreenRecordingRequest? {
        environment[screenRecordingKey].flatMap(ScreenRecordingRequest.init(rawValue:))
    }

    /// The previous instance's process identifier named in `environment`.
    ///
    /// - Parameter environment: The new instance's environment.
    /// - Returns: The process identifier, or `nil` when the environment names none or a
    ///   value that is not a positive 32-bit integer.
    static func previousPID(in environment: [String: String]) -> pid_t? {
        guard
            let value = environment[previousInstanceKey],
            let pid = Int32(value),
            pid > 0
        else {
            return nil
        }
        return pid
    }
}
