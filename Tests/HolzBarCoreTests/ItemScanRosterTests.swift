// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("ItemScanRoster")
struct ItemScanRosterTests {
    /// A time well past the first moments of a process that answered at time 0.
    private static let later = ItemScanRoster.freshAge + 1

    /// A roster that has heard of process 7 at time 0 and once more past its first moments.
    private static func roster(
        hasItems: Bool = false,
        mayOwnItem: Bool = false,
        isConcealed: Bool = false
    ) -> ItemScanRoster {
        var roster = ItemScanRoster()
        for time in [0, later] {
            roster.noteAnswer(pid: 7, hasItems: hasItems, mayOwnItem: mayOwnItem, isConcealed: isConcealed, at: time)
        }
        return roster
    }

    private static func skips(_ roster: ItemScanRoster, pid: Int32 = 7, isConcealed: Bool = false) -> Bool {
        roster.skips(pid: pid, asksEveryone: false, isConcealed: isConcealed)
    }

    @Test("A process without an item that cannot own one is skipped, unless everyone is asked")
    func quietProcess() {
        let roster = Self.roster()
        #expect(Self.skips(roster))
        #expect(!roster.skips(pid: 7, asksEveryone: true, isConcealed: false))
        #expect(roster.skippable == 1)
    }

    @Test("A process that was never heard is asked")
    func unknownProcess() {
        #expect(!Self.skips(Self.roster(), pid: 8))
        #expect(!Self.skips(ItemScanRoster()))
    }

    @Test("A process with an item, one that may own one and a concealed one are never skipped")
    func neverSkipped() {
        for roster in [Self.roster(hasItems: true), Self.roster(mayOwnItem: true), Self.roster(isConcealed: true)] {
            #expect(!Self.skips(roster))
            #expect(roster.skippable == 0)
        }
    }

    @Test("A process concealed since its last answer is asked")
    func concealedSinceItsAnswer() {
        #expect(!Self.skips(Self.roster(), isConcealed: true))
    }

    @Test("A process is not skipped in its first moments, when its item may not exist yet")
    func freshProcess() {
        var roster = ItemScanRoster()
        for time in [100, 100.4, 100 + ItemScanRoster.freshAge - 1] {
            roster.noteAnswer(pid: 7, hasItems: false, mayOwnItem: false, isConcealed: false, at: time)
            #expect(!Self.skips(roster))
        }
        roster.noteAnswer(pid: 7, hasItems: false, mayOwnItem: false, isConcealed: false, at: 100 + ItemScanRoster.freshAge)
        #expect(Self.skips(roster))
    }

    @Test("A reused process identifier starts over in its first moments")
    func reusedIdentifierIsFresh() {
        var roster = Self.roster()
        roster.retain(running: [])
        roster.noteAnswer(pid: 7, hasItems: false, mayOwnItem: false, isConcealed: false, at: Self.later + 1)
        #expect(!Self.skips(roster))
    }

    @Test("A later answer with an item takes a skipped process off the list")
    func laterAnswerWithAnItem() {
        var roster = Self.roster()
        roster.noteAnswer(pid: 7, hasItems: true, mayOwnItem: false, isConcealed: false, at: Self.later)
        #expect(!Self.skips(roster))
        #expect(roster.skippable == 0)
    }

    @Test("A process whose items changed when asked alone is asked again")
    func forgottenProcess() {
        var roster = Self.roster()
        roster.forget(pid: 7)
        #expect(!Self.skips(roster))
    }

    @Test("Processes that quit are forgotten, so a reused identifier is asked")
    func retainsRunningProcesses() {
        var roster = Self.roster()
        for time in [0, Self.later] {
            roster.noteAnswer(pid: 8, hasItems: false, mayOwnItem: false, isConcealed: false, at: time)
        }
        roster.retain(running: [8])
        #expect(!Self.skips(roster))
        #expect(Self.skips(roster, pid: 8))
        #expect(roster.skippable == 1)
    }

    /// Notes each listing in turn and returns which of them counted as a change.
    private static func changes(_ listings: [Set<Int>?]) -> [Bool] {
        var memory = BarElementMemory<Int>()
        return listings.map { memory.note($0) }
    }

    @Test("A new or gone element of the bar is a change; the same elements are none")
    func barElements() {
        let changes = Self.changes([[1, 2], [2, 1], [1, 2, 3], [1, 2], [1, 4], [1, 4]])
        #expect(changes == [true, false, true, true, true, false])
    }

    @Test("Elements that could not be read count as a change and keep the ones read before")
    func unreadableBarElements() {
        #expect(Self.changes([nil, [1], nil, [1]]) == [true, true, true, false])
    }

    @Test("Every tenth round of the idle fallback asks everyone")
    func fallbackRounds() {
        #expect(ItemScanRoster.everyoneEvery == 10)
        #expect((1...30).filter { ItemScanRoster.fallbackAsksEveryone(round: $0) } == [10, 20, 30])
        #expect(!ItemScanRoster.fallbackAsksEveryone(round: 0))
    }

    @Test("The four contexts differ in whom they ask and at which priority")
    func contexts() {
        let contexts: [ItemReadContext] = [.standard, .background, .everyone, .everyoneInBackground]
        #expect(contexts.map(\.asksEveryone) == [false, false, true, true])
        #expect(contexts.map(\.inBackground) == [false, true, false, true])
    }

    @Test("The read that follows one asks nobody left out anew and keeps the priority")
    func followingContexts() {
        let contexts: [ItemReadContext] = [.standard, .background, .everyone, .everyoneInBackground]
        #expect(contexts.map(\.following) == [.standard, .background, .standard, .background])
    }

    @Test("A context holds for its operation and the tasks started in it")
    func taskLocalContext() async {
        #expect(ItemReadContext.current == .standard)
        await ItemReadContext.$current.withValue(.background) {
            #expect(ItemReadContext.current == .background)
            async let child = ItemReadContext.current
            let inChild = await child
            #expect(inChild == .background)
            let inTask = await Task { ItemReadContext.current }.value
            #expect(inTask == .background)
        }
        #expect(ItemReadContext.current == .standard)
    }
}
