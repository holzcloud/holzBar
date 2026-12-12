//
//  ItemAskRule.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Whether a read of the whole bar on macOS 27 asks its processes side by side or one after
/// another, after MenuBarAgent, which it always asks first and alone.
///
/// Side by side, a read takes far less than the sum of the waits for every process, so a read
/// somebody waits for asks that way. A read nobody waits for is in no hurry: it asks one after
/// another, on its own queue and at utility priority, where a caller that queues behind it
/// raises it. Workers on another queue could not be raised that way.
///
/// While MenuBarAgent moves the bar, every read asks one after another. That rule needs a read
/// of the whole bar to have finished: the first one at launch starts right after the first
/// concealment change has landed, and there is nothing to show until it is done.
nonisolated enum ItemAskRule {
    /// How long after a concealment change landed a read still asks one process after another.
    /// MenuBarAgent animates the bar for about 250 ms then, and several requests at once on top
    /// of that might make it stutter. Whether they do is still to be measured by recording the
    /// bar during reads; the result decides whether this rule stays, or the width shrinks.
    static let settleWindow: TimeInterval = 0.4

    /// Whether the read asks side by side.
    ///
    /// - Parameters:
    ///   - context: The read's context.
    ///   - hasFullRead: Whether a read of the whole bar has finished before.
    ///   - sinceBarChange: The seconds from the last concealment change to the start of the
    ///     read, negative when the change landed after it.
    static func asksSideBySide(context: ItemReadContext, hasFullRead: Bool, sinceBarChange: TimeInterval) -> Bool {
        guard !context.inBackground else {
            return false
        }
        return !hasFullRead || sinceBarChange >= settleWindow
    }
}
