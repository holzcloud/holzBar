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
/// item may add one at any time, and nothing tells holzBar when it does. Neither is one in its
/// first moments, whose status item may not exist yet. Reads that have to be sure ask everyone
/// (``ItemReadContext/asksEveryone``), so do a read that finds the elements of the bar changed
/// (``BarElementMemory``) and every tenth round of the idle fallback, so a helper that adds an
/// item after all is found.
nonisolated struct ItemScanRoster: Sendable {
    /// Every this many rounds, the idle fallback asks everyone.
    static let everyoneEvery = 10

    /// How long after its first answer a process is not left out, so that one that just
    /// launched has had the time to make its status item. The first answer never comes before
    /// the launch, so this covers every process that launched less than this long ago, also one
    /// without a launch date.
    static let freshAge: TimeInterval = 30

    private var quiet = Set<Int32>()

    /// When each process first answered.
    private var firstAnswers = [Int32: TimeInterval]()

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
    ///   - now: When it answered, in seconds of a monotonic clock.
    mutating func noteAnswer(pid: Int32, hasItems: Bool, mayOwnItem: Bool, isConcealed: Bool, at now: TimeInterval) {
        let firstAnswer = firstAnswers[pid] ?? now
        firstAnswers[pid] = firstAnswer
        if hasItems || mayOwnItem || isConcealed || now - firstAnswer < Self.freshAge {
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
        firstAnswers = firstAnswers.filter { running.contains($0.key) }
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

/// The elements MenuBarAgent listed for the bar at the last read of the whole bar on macOS 27.
///
/// An item that comes to the bar or leaves it adds or removes an element there, also an item of
/// a process that reads leave out (``ItemScanRoster``). A read that finds the elements changed
/// therefore asks everyone. Items that only move or change their width keep their elements, so
/// such reads leave the quiet processes out.
///
/// The type knows nothing about Accessibility, so it can be tested on its own.
nonisolated struct BarElementMemory<Element: Hashable> {
    private var elements: Set<Element>?

    /// Records what the bar lists now.
    ///
    /// - Parameter current: The elements, `nil` when they could not be read. The ones read
    ///   before are then kept.
    /// - Returns: Whether an element is new or gone. Unknown counts as a change: before the
    ///   first read and when the elements could not be read.
    mutating func note(_ current: Set<Element>?) -> Bool {
        guard let current else {
            return true
        }
        defer { elements = current }
        return elements != current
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

    /// The context of a read that only takes up what a read in this context just found: it
    /// asks no one anew who was left out, so it can be answered from that read.
    var following: ItemReadContext {
        ItemReadContext(asksEveryone: false, inBackground: inBackground)
    }

    /// The context of the current task.
    @TaskLocal static var current: ItemReadContext = .standard
}
