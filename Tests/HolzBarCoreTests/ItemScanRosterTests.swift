// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("ItemScanRoster")
struct ItemScanRosterTests {
    /// A roster that has heard one answer of process 7.
    private static func roster(
        hasItems: Bool = false,
        mayOwnItem: Bool = false,
        isConcealed: Bool = false
    ) -> ItemScanRoster {
        var roster = ItemScanRoster()
        roster.noteAnswer(pid: 7, hasItems: hasItems, mayOwnItem: mayOwnItem, isConcealed: isConcealed)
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

    @Test("A later answer with an item takes a skipped process off the list")
    func laterAnswerWithAnItem() {
        var roster = Self.roster()
        roster.noteAnswer(pid: 7, hasItems: true, mayOwnItem: false, isConcealed: false)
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
        roster.noteAnswer(pid: 8, hasItems: false, mayOwnItem: false, isConcealed: false)
        roster.retain(running: [8])
        #expect(!Self.skips(roster))
        #expect(Self.skips(roster, pid: 8))
        #expect(roster.skippable == 1)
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
