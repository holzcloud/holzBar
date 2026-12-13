// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("ItemAskRule")
struct ItemAskRuleTests {
    private static let waitedFor: [ItemReadContext] = [.standard, .everyone]
    private static let background: [ItemReadContext] = [.background, .everyoneInBackground]

    /// Seconds since a concealment change at which the bar still moves: the change just landed,
    /// or landed after the read began.
    private static let settling: [TimeInterval] = [0, 0.00006, 0.399, -0.2]

    @Test("The first read is side by side, although a concealment change just landed", arguments: waitedFor, settling)
    func firstReadDoesNotSettle(context: ItemReadContext, sinceBarChange: TimeInterval) {
        #expect(ItemAskRule.asksSideBySide(context: context, hasFullRead: false, sinceBarChange: sinceBarChange))
    }

    @Test("Later reads ask one by one while the bar settles", arguments: waitedFor, settling)
    func laterReadsSettle(context: ItemReadContext, sinceBarChange: TimeInterval) {
        #expect(!ItemAskRule.asksSideBySide(context: context, hasFullRead: true, sinceBarChange: sinceBarChange))
    }

    @Test(
        "A read somebody waits for is side by side on a settled bar",
        arguments: waitedFor, [ItemAskRule.settleWindow, 5, .infinity]
    )
    func settledReadsAreSideBySide(context: ItemReadContext, sinceBarChange: TimeInterval) {
        #expect(ItemAskRule.asksSideBySide(context: context, hasFullRead: true, sinceBarChange: sinceBarChange))
    }

    @Test("A read nobody waits for asks one by one", arguments: background, [false, true])
    func backgroundReadsAskOneByOne(context: ItemReadContext, hasFullRead: Bool) {
        for sinceBarChange in Self.settling + [5, .infinity] {
            #expect(!ItemAskRule.asksSideBySide(context: context, hasFullRead: hasFullRead, sinceBarChange: sinceBarChange))
        }
    }
}
