//
//  OrderRestorePlan.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The decisions of the restore of the saved item order on macOS 27 that need no clock and no
/// bar: which items take part, which moves a section needs, whether a pass goes on after a move
/// and how a pass is counted. `OrderRestore27` reads the Mac, asks these and acts; the guard
/// (``OrderRestoreGuard``) decides about time and budgets.
nonisolated enum OrderRestorePlan {
    /// Whether an item takes part in the order: it is on screen, and it is none of holzBar's
    /// control items, no item of a UUID namespace (they are renamed per launch), no item macOS
    /// holds or that cannot be dragged, no item shown temporarily and no placeholder that still
    /// carries its launch title. The same exclusions as the saved order.
    static func takesPart(
        isOnScreen: Bool,
        isControlItem: Bool,
        isInUUIDNamespace: Bool,
        isHeldByMacOS: Bool,
        isTemporarilyShown: Bool,
        isProvisionalPlaceholder: Bool
    ) -> Bool {
        isOnScreen && !isControlItem && !isInUUIDNamespace && !isHeldByMacOS
            && !isTemporarilyShown && !isProvisionalPlaceholder
    }

    /// The moves that bring each section into the saved order, with as few as possible, one section
    /// after the other in `sectionOrder`. A section is compared with the saved order alone, so an
    /// anchor never lies in another section and an item never changes its section. An entry whose
    /// section is `nil` (an item the cache does not know) takes no part, and a section without
    /// entries has no steps.
    ///
    /// - Parameters:
    ///   - entries: The items on the bar from left to right: the identity key and the section.
    ///   - sectionOrder: The sections in the order their moves are made.
    ///   - saved: The saved order of the identity keys.
    static func steps<Section: Hashable>(
        entries: [(key: String, section: Section?)],
        sectionOrder: [Section],
        saved: [String]
    ) -> [(section: Section, step: ItemOrder.Step)] {
        var keysBySection = [Section: [String]]()
        for entry in entries {
            if let section = entry.section {
                keysBySection[section, default: []].append(entry.key)
            }
        }
        var result = [(section: Section, step: ItemOrder.Step)]()
        for section in sectionOrder {
            guard let keys = keysBySection[section] else {
                continue
            }
            for step in ItemOrder.plan(current: keys, wanted: saved) {
                result.append((section, step))
            }
        }
        return result
    }

    /// Whether a pass goes on after the moves so far. The first move needs no new look; after it
    /// the guard is asked again: not when the user arranged something (a hold), started a drag or
    /// pressed a button, or the state of the Mac no longer allows it. A wait for the quiet time,
    /// the cooldown or the budget does not stop a pass whose moves are planned already.
    ///
    /// - Parameters:
    ///   - movesTried: The moves made or refused so far.
    ///   - verdict: The guard's verdict now; only asked once a move was tried.
    static func mayContinue(movesTried: Int, verdict: () -> OrderRestoreGuard.Verdict) -> Bool {
        guard movesTried > 0 else {
            return true
        }
        switch verdict() {
        case .go: return true
        case let .wait(reason, _): return reason != .userHold
        case .stopped: return false
        }
    }

    /// How the guard counts a pass.
    enum Outcome: Equatable, Sendable {
        /// A move failed, or every move was refused: it counts toward turning the restore off.
        case failed
        /// The user was busy: no failure.
        case interrupted
        /// Moves were made, or none was needed.
        case good
    }

    /// The outcome of a pass: a failure when a move failed or every move was refused (and the user
    /// did not interrupt), an interruption when the user was busy, a good pass otherwise.
    static func outcome(moved: Int, refused: Int, isInterrupted: Bool, hasFailed: Bool) -> Outcome {
        if hasFailed || (moved == 0 && refused > 0 && !isInterrupted) {
            .failed
        } else if isInterrupted {
            .interrupted
        } else {
            .good
        }
    }

    /// Whether the guard is asked again after a pass: a move landed (the bar is read anew first),
    /// the user was busy or the pass failed. A pass that made nothing and met nothing ends here.
    static func asksAgain(moved: Int, isInterrupted: Bool, hasFailed: Bool) -> Bool {
        moved > 0 || isInterrupted || hasFailed
    }
}
