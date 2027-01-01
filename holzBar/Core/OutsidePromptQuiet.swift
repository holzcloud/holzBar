//
//  OutsidePromptQuiet.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Keeps another app from asking for the hidden-items lock again and again.
///
/// Any app can open a `holzbar://` URL or send an Apple event, and a web page can once the
/// browser has asked. After the user turned down a question that one of them raised, no such
/// question is asked from outside for ``period``. holzBar's own hotkeys, clicks and views ask
/// as always.
nonisolated struct OutsidePromptQuiet: Equatable, Sendable {
    /// How long after a refusal nothing from outside raises the question.
    static let period: Duration = .seconds(30)

    private(set) var until: ContinuousClock.Instant?

    /// Whether a command from outside may raise the question now.
    func allowsPrompt(at now: ContinuousClock.Instant) -> Bool {
        guard let until else {
            return true
        }
        return now >= until
    }

    /// Records that the user turned down a question raised from outside.
    mutating func refused(at now: ContinuousClock.Instant) {
        until = now.advanced(by: Self.period)
    }
}
