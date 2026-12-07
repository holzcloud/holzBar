// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarMacOS27Core

@Suite("OwnItemsCarry27")
struct OwnItemsCarry27Tests {
    @Test("A read that missed holzBar's bar carries the last items")
    func missingBarCarries() {
        #expect(OwnItemsCarry27.carriesLastRead(barReturned: false, lastReadItemCount: 3))
        #expect(OwnItemsCarry27.carriesLastRead(barReturned: false, lastReadItemCount: 1))
    }

    @Test("A read that returned the bar is an answer, even an empty one")
    func returnedBarReplaces() {
        #expect(!OwnItemsCarry27.carriesLastRead(barReturned: true, lastReadItemCount: 3))
        #expect(!OwnItemsCarry27.carriesLastRead(barReturned: true, lastReadItemCount: 0))
    }

    @Test("Nothing is carried when the last read had no items")
    func nothingToCarry() {
        #expect(!OwnItemsCarry27.carriesLastRead(barReturned: false, lastReadItemCount: 0))
        #expect(!OwnItemsCarry27.carriesLastRead(barReturned: false, lastReadItemCount: -1))
        #expect(!OwnItemsCarry27.carriesLastRead(barReturned: true, lastReadItemCount: -1))
    }
}
