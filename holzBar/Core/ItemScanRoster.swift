//
//  ItemScanRoster.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The processes that a read of the whole bar on macOS 27 may leave out, because they have
/// shown no item and cannot own one.
///
/// A read asks every running process through Accessibility. Most of them are helpers, such as
/// the renderers and services of a browser, which never own a menu bar item. A process is left
/// out only when its last answer had no item, it cannot own one by its bundle's place and its
/// items are not concealed (a concealed process may report none).
///
/// A process that may own an item is never left out: an application that runs without a status
/// item may add one at any time, and nothing tells holzBar when it does. Reads that have to be
/// sure ask everyone (``ItemReadContext/asksEveryone``), and so does every tenth round of the
/// idle fallback, so a helper that adds an item after all is found.
nonisolated struct ItemScanRoster: Sendable {
    /// Every this many rounds, the idle fallback asks everyone.
    static let everyoneEvery = 10

    private var quiet = Set<Int32>()

    /// How many processes a read that does not ask everyone may leave out. For diagnostics.
    var skippable: Int {
        quiet.count
    }

    /// Records what a process answered.
    ///
    /// - Parameters:
    ///   - pid: The process.
    ///   - hasItems: Whether it has items.
    ///   - mayOwnItem: Whether it may own one by its bundle's place.
    ///   - isConcealed: Whether its items are concealed.
    mutating func noteAnswer(pid: Int32, hasItems: Bool, mayOwnItem: Bool, isConcealed: Bool) {
        if hasItems || mayOwnItem || isConcealed {
            quiet.remove(pid)
        } else {
            quiet.insert(pid)
        }
    }

    /// Takes a process off the list, so the next read asks it.
    mutating func forget(pid: Int32) {
        quiet.remove(pid)
    }

    /// Forgets processes that are no longer running.
    mutating func retain(running: Set<Int32>) {
        quiet.formIntersection(running)
    }

    /// Whether a read leaves the process out.
    ///
    /// - Parameters:
    ///   - pid: The process.
    ///   - asksEveryone: Whether the read asks everyone.
    ///   - isConcealed: Whether its items are concealed now.
    func skips(pid: Int32, asksEveryone: Bool, isConcealed: Bool) -> Bool {
        !asksEveryone && !isConcealed && quiet.contains(pid)
    }

    /// Whether the given round of the idle fallback, counted from 1, asks everyone.
    static func fallbackAsksEveryone(round: Int) -> Bool {
        round > 0 && round.isMultiple(of: everyoneEvery)
    }
}

/// Whom a read of the items asks and how urgent it is.
///
/// The context travels as a task-local value from the code that asks for a read to the provider,
/// so the calls in between need not pass it on. A task created inside such a scope inherits it:
/// code that reacts to a read and may read again for the user sets ``standard`` itself.
nonisolated struct ItemReadContext: Equatable, Sendable {
    /// Whether no process is left out (``ItemScanRoster``).
    let asksEveryone: Bool
    /// Whether nobody waits for the read, so it runs at utility priority.
    let inBackground: Bool

    /// A read someone may be waiting for.
    static let standard = ItemReadContext(asksEveryone: false, inBackground: false)
    /// The idle fallback and the reads that follow changes of items.
    static let background = ItemReadContext(asksEveryone: false, inBackground: true)
    /// A read that has to be complete: the Layout pane, and the bar after it settled.
    static let everyone = ItemReadContext(asksEveryone: true, inBackground: false)
    /// The round of the idle fallback that asks everyone.
    static let everyoneInBackground = ItemReadContext(asksEveryone: true, inBackground: true)

    /// The context of the current task.
    @TaskLocal static var current: ItemReadContext = .standard
}
