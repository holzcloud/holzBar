//
//  MoveBackoff.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: the backoff of automatic moves, follows
//  Thaw by thaw-app (https://github.com/thaw-app/Thaw)
//

import Foundation

/// Pauses holzBar's automatic item moves when they run away.
///
/// holzBar moves items by itself: new items into their section, Live Activities into view,
/// shown items back, the dividers into order, a profile's layout, a repair. Two failures make
/// that harmful: macOS or an app keeps putting one item back, so holzBar drags it again and
/// again (each drag takes the pointer), or the bar refuses moves, so every attempt holds the
/// pointer for its whole time budget. The back-off counts both signals over a sliding window
/// and, past a limit, pauses automatic moves. Each further pause is twice as long, up to
/// ``longestPause``; a quiet ``resetInterval`` after a pause ends starts over at
/// ``firstPause``. The user's own moves are never limited and end a pause at once.
///
/// Every method takes the current time, so the type never reads a clock and can be tested
/// without waiting.
nonisolated struct MoveBackoff: Sendable {
    /// How far back the signals count. 45 seconds covers one launch's placement, order and
    /// repair passes, which follow each other within seconds, while a slow trickle of
    /// unrelated moves over minutes never adds up.
    static let window = Duration.seconds(45)

    /// Automatic moves of one item allowed in the ``window``; one more trips the back-off. A
    /// normal launch moves an item up to three times (placement, order pass, repair).
    static let itemMoveLimit = 3

    /// Failed automatic moves in the ``window`` that trip the back-off: twice the per-item
    /// limit, because one pass can move several items and each may fail once for a good reason.
    static let failureLimit = 6

    /// The first pause: as long as the ``window``, so the signals that caused it have left the
    /// window when it ends.
    static let firstPause = Duration.seconds(45)

    /// The longest pause: 12 minutes. Repeated trips double the pause up to it; a bar that
    /// keeps fighting back gets a few attempts an hour, never none.
    static let longestPause = Duration.seconds(720)

    /// The quiet time after a pause ended from which the next trip starts over at
    /// ``firstPause``: 7 minutes, well beyond the first pause, so only a bar that has calmed
    /// down is forgiven.
    static let resetInterval = Duration.seconds(420)

    /// When automatic moves are allowed again, or `nil` when they were never paused or a user
    /// move ended the pause. A pause that ran out by time stays here; compare it with the time
    /// through ``allowsAutomaticMove(at:)``.
    private(set) var pausedUntil: ContinuousClock.Instant?

    /// The times of the recent automatic moves, per item.
    private var moves = [String: [ContinuousClock.Instant]]()

    /// The times of the recent failed automatic moves.
    private var failures = [ContinuousClock.Instant]()

    /// The length of the last pause, from which the next one grows.
    private var lastPause: Duration?

    /// When the last pause was due to end.
    private var lastPauseEnd: ContinuousClock.Instant?

    init() {}

    /// Whether an automatic move may run at `now`. The end of a pause is included.
    func allowsAutomaticMove(at now: ContinuousClock.Instant) -> Bool {
        guard let pausedUntil else {
            return true
        }
        return now >= pausedUntil
    }

    /// Counts an automatic move of the item `identifier` at `now`.
    ///
    /// - Returns: `true` when this move tripped the back-off; the caller then does not run it.
    @discardableResult
    mutating func recordAutomaticMove(identifier: String, at now: ContinuousClock.Instant) -> Bool {
        // Items whose moves all left the window are dropped, so the table stays small.
        moves = moves.compactMapValues { times in
            let recent = Self.recent(times, at: now)
            return recent.isEmpty ? nil : recent
        }
        moves[identifier, default: []].append(now)
        guard let times = moves[identifier], times.count > Self.itemMoveLimit else {
            return false
        }
        trip(at: now)
        return true
    }

    /// Counts a failed automatic move at `now`.
    ///
    /// - Returns: `true` when this failure tripped the back-off.
    @discardableResult
    mutating func recordFailure(at now: ContinuousClock.Instant) -> Bool {
        failures = Self.recent(failures, at: now)
        failures.append(now)
        guard failures.count >= Self.failureLimit else {
            return false
        }
        trip(at: now)
        return true
    }

    /// Records a move the user made: the counts start over and a pause ends at once. The pause
    /// length reached so far stays, so a bar that keeps fighting is not forgiven by one drag.
    mutating func recordUserMove() {
        moves.removeAll()
        failures.removeAll()
        pausedUntil = nil
    }

    /// Starts a pause at `now` and clears the counts that caused it.
    private mutating func trip(at now: ContinuousClock.Instant) {
        let length: Duration
        if let lastPause, let lastPauseEnd, now - lastPauseEnd < Self.resetInterval {
            length = min(lastPause * 2, Self.longestPause)
        } else {
            length = Self.firstPause
        }
        let end = now + length
        lastPause = length
        lastPauseEnd = end
        pausedUntil = end
        moves.removeAll()
        failures.removeAll()
    }

    /// The times of `times` that lie within the ``window`` before `now`.
    private static func recent(_ times: [ContinuousClock.Instant], at now: ContinuousClock.Instant) -> [ContinuousClock.Instant] {
        times.filter { now - $0 < window }
    }
}
