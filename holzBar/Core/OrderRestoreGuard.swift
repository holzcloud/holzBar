//
//  OrderRestoreGuard.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The guards of the restore of the saved item order on macOS 27.
///
/// The restore drags items with a synthetic ⌘-drag, which takes the pointer, so it must never
/// work against the user's hand and never answer an app that keeps moving its own item. This
/// type holds the rules and nothing else: it says whether a pass may start now (``verdict(_:at:)``),
/// which of the planned moves it may make (``filter(_:at:)``), and counts what happened. Every
/// method takes the time, so the type never reads a clock and the tests need no waiting. It keeps
/// counts and identity keys in memory only; nothing is stored or logged from here.
///
/// The numbers are binding:
///
/// - The bar must be quiet for ``quietTime`` after its last change, because a reshuffle of macOS
///   (a wake, a display change) is still going on.
/// - The user's own arrangement holds the restore for ``userHold`` and as long as it is not saved:
///   the order the user made becomes the saved order first, and then there is nothing to restore.
/// - Nothing happens while a drag runs, a mouse button is down or the system is not settled.
/// - A pass makes at most ``movesPerPass`` moves, and two passes are ``passCooldown`` apart.
/// - An item moves at most ``itemMoveLimit`` times within ``window`` and at most
///   ``sessionItemLimit`` times in a session, then it is left alone; all moves together are at
///   most ``windowMoveLimit`` within ``window``.
/// - ``failureLimit`` failed passes in a row turn the restore off for the session.
nonisolated struct OrderRestoreGuard: Sendable {
    /// How long the bar must stand still after its last change.
    static let quietTime = Duration.seconds(2)
    /// How long the restore waits after an arrangement by the user.
    static let userHold = Duration.seconds(15)
    /// The most moves one pass makes.
    static let movesPerPass = 3
    /// The time between the starts of two passes.
    static let passCooldown = Duration.seconds(30)
    /// The most moves of one item within ``window``; one more is never made.
    static let itemMoveLimit = 2
    /// The window the move limits count in.
    static let window = Duration.seconds(600)
    /// The most moves of one item in a session.
    static let sessionItemLimit = 5
    /// The most moves of all items within ``window``.
    static let windowMoveLimit = 6
    /// Failed passes in a row that turn the restore off for the session.
    static let failureLimit = 3

    /// What the caller knows at the moment it asks.
    struct Conditions: Equatable, Sendable {
        /// Whether the system is macOS 27.
        var isSupported: Bool
        /// Whether the setting is on.
        var settingIsOn: Bool
        /// Whether holzBar manages the menu bar.
        var managerIsOn: Bool
        /// Whether an arrangement of the user waits to be saved as the saved order.
        var hasPendingOrderSave: Bool
        /// Whether the system has settled after a wake, an unlock or a display change.
        var isSettled: Bool
        /// Whether an item is being dragged on the bar.
        var isDragging: Bool
        /// Whether a mouse button is down.
        var buttonIsDown: Bool
    }

    /// Why the restore does not run now. The raw values are the fixed words of the logs.
    enum Reason: String, Equatable, Sendable {
        case unsupported
        case settingOff
        case managerOff
        case offForSession
        case dragging
        case buttonDown
        case unsavedArrangement
        case notSettled
        case quiet
        case userHold
        case cooldown
        case moveBudget
    }

    /// What the guard says about starting a pass.
    enum Verdict: Equatable, Sendable {
        /// A pass may start.
        case go
        /// Not now, and the next event asks again.
        case stopped(Reason)
        /// Not before the given instant; one wait until then asks again.
        case wait(Reason, until: ContinuousClock.Instant)
    }

    private var lastBarChange: ContinuousClock.Instant?
    private var lastArrangement: ContinuousClock.Instant?
    private var lastPass: ContinuousClock.Instant?
    private var recentMoves = [String: [ContinuousClock.Instant]]()
    private var allMoves = [ContinuousClock.Instant]()
    private var sessionMoves = [String: Int]()
    private var failedPasses = 0

    /// The keys that are left alone for the rest of the session.
    private(set) var givenUp = Set<String>()
    /// Whether three failed passes in a row turned the restore off for the session.
    private(set) var isOffForSession = false

    init() {}

    // MARK: Events

    /// The order of the items on the bar changed in a read.
    mutating func noteBarChange(at now: ContinuousClock.Instant) {
        lastBarChange = now
    }

    /// The user arranged something: a drag, a drop in Layout, an applied arrangement.
    mutating func noteUserArrangement(at now: ContinuousClock.Instant) {
        lastArrangement = now
    }

    /// Forgets everything: the times, the counts, the given-up items and the off state.
    mutating func reset() {
        self = OrderRestoreGuard()
    }

    // MARK: Verdict

    /// Whether a pass may start at `now`.
    ///
    /// The fixed conditions come first, in the order of ``Reason``; of the waits that have an end
    /// the one that ends last is returned, so one wake is enough.
    func verdict(_ conditions: Conditions, at now: ContinuousClock.Instant) -> Verdict {
        if !conditions.isSupported {
            return .stopped(.unsupported)
        }
        if !conditions.settingIsOn {
            return .stopped(.settingOff)
        }
        if !conditions.managerIsOn {
            return .stopped(.managerOff)
        }
        if isOffForSession {
            return .stopped(.offForSession)
        }
        if conditions.isDragging {
            return .stopped(.dragging)
        }
        if conditions.buttonIsDown {
            return .stopped(.buttonDown)
        }
        if conditions.hasPendingOrderSave {
            return .stopped(.unsavedArrangement)
        }
        if !conditions.isSettled {
            return .stopped(.notSettled)
        }
        var latest: (reason: Reason, end: ContinuousClock.Instant)?
        func consider(_ reason: Reason, _ end: ContinuousClock.Instant?) {
            guard let end, end > now else {
                return
            }
            if latest == nil || end > (latest?.end ?? end) {
                latest = (reason, end)
            }
        }
        consider(.quiet, lastBarChange.map { $0 + Self.quietTime })
        consider(.userHold, lastArrangement.map { $0 + Self.userHold })
        consider(.cooldown, lastPass.map { $0 + Self.passCooldown })
        if movesLeft(at: now) == 0 {
            consider(.moveBudget, allMoves.filter { now - $0 < Self.window }.min().map { $0 + Self.window })
        }
        if let latest {
            return .wait(latest.reason, until: latest.end)
        }
        return .go
    }

    // MARK: Filter

    /// The steps of a plan a pass may make at `now`: in the order of the plan, without an item
    /// that is left alone, without an item that already moved ``itemMoveLimit`` times within
    /// ``window`` (it is left alone from now on), and at most ``movesPerPass`` and what is left
    /// of the ``windowMoveLimit`` moves of the window.
    func filter(_ steps: [ItemOrder.Step], at now: ContinuousClock.Instant) -> [ItemOrder.Step] {
        let limit = min(Self.movesPerPass, movesLeft(at: now))
        guard limit > 0 else {
            return []
        }
        var result = [ItemOrder.Step]()
        for step in steps where !isLeftAlone(step.key, at: now) {
            result.append(step)
            if result.count == limit {
                break
            }
        }
        return result
    }

    /// Whether an item is left alone at `now`: given up, or moved too often to be moved again.
    private func isLeftAlone(_ key: String, at now: ContinuousClock.Instant) -> Bool {
        if givenUp.contains(key) || sessionMoves[key, default: 0] >= Self.sessionItemLimit {
            return true
        }
        let recent = (recentMoves[key] ?? []).filter { now - $0 < Self.window }
        return recent.count >= Self.itemMoveLimit
    }

    /// How many more moves the window allows.
    private func movesLeft(at now: ContinuousClock.Instant) -> Int {
        max(0, Self.windowMoveLimit - allMoves.filter { now - $0 < Self.window }.count)
    }

    // MARK: Counts

    /// A move of the item `key` landed at `now`. An item that reached a limit is given up.
    mutating func recordMove(key: String, at now: ContinuousClock.Instant) {
        allMoves = allMoves.filter { now - $0 < Self.window }
        allMoves.append(now)
        // Items whose moves all left the window are dropped, so the table stays small.
        recentMoves = recentMoves.compactMapValues { times in
            let inWindow = times.filter { now - $0 < Self.window }
            return inWindow.isEmpty ? nil : inWindow
        }
        recentMoves[key, default: []].append(now)
        sessionMoves[key, default: 0] += 1
        if recentMoves[key, default: []].count >= Self.itemMoveLimit || sessionMoves[key, default: 0] >= Self.sessionItemLimit {
            givenUp.insert(key)
        }
    }

    /// A pass ended at `now`: it sets the cooldown. A failed pass counts toward ``failureLimit``,
    /// a good one resets the count.
    mutating func recordPass(failed: Bool, at now: ContinuousClock.Instant) {
        lastPass = now
        if failed {
            failedPasses += 1
            if failedPasses >= Self.failureLimit {
                isOffForSession = true
            }
        } else {
            failedPasses = 0
        }
    }

    /// A pass ended at `now` because the user was busy or the bar was not ready: it sets the
    /// cooldown but is neither a failure nor a success.
    mutating func recordInterruptedPass(at now: ContinuousClock.Instant) {
        lastPass = now
    }
}
