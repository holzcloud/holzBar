// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("ItemChangeCadence.Source")
struct ItemChangeSourceTests {
    @Test("The quit of a helper that had an item on the bar counts as a change of the bar")
    func quitOfAnItemOwner() {
        let helper = ItemChangeCadence.Source.helper
        #expect(helper.counting(quit: [7, 8], itemOwners: [8]) == .system)
        #expect(helper.counting(quit: [7], itemOwners: [8]) == .helper)
        #expect(helper.counting(quit: [], itemOwners: [8]) == .helper)
    }

    @Test("Other events stay as they are")
    func otherEvents() {
        for source in [ItemChangeCadence.Source.system, .app(9)] {
            #expect(source.counting(quit: [8], itemOwners: [8]) == source)
        }
    }
}

@Suite("ItemChangeCadence")
struct ItemChangeCadenceTests {
    /// The times at which the events of one app, every 0.5 s from `start` to `end`, force a read.
    private static func forcedTimes(
        _ cadence: inout ItemChangeCadence,
        pid: Int32?,
        from start: TimeInterval,
        through end: TimeInterval
    ) -> [TimeInterval] {
        var forced = [TimeInterval]()
        var time = start
        while time <= end {
            if Self.isRead(cadence.noteEvent(pid: pid, at: time)) {
                forced.append(time)
            }
            time += 0.5
        }
        return forced
    }

    private static func isRead(_ decision: ItemChangeCadence.Decision) -> Bool {
        if case .readNow = decision {
            return true
        }
        return false
    }

    @Test("A busy app forces a read 5 s into its burst, then at most every 30 s")
    func busyAppForcesAtMostEveryThirtySeconds() {
        var cadence = ItemChangeCadence()
        let forced = Self.forcedTimes(&cadence, pid: 7, from: 0, through: 70)
        #expect(forced == [5, 35, 65])
        #expect(cadence.forcedReads == 3)
        // The bursts after the reads at 5 and 35 were each held back once.
        #expect(cadence.heldBack == 2)
    }

    @Test("Each held-back burst counts once")
    func heldBackCountsOncePerBurst() {
        var cadence = ItemChangeCadence()
        _ = Self.forcedTimes(&cadence, pid: 7, from: 0, through: 5)
        #expect(cadence.heldBack == 0)
        _ = Self.forcedTimes(&cadence, pid: 7, from: 5.5, through: 20)
        #expect(cadence.heldBack == 1)
        // A quiet second: the debounced read ends the burst.
        cadence.didRead()
        _ = Self.forcedTimes(&cadence, pid: 7, from: 22, through: 30)
        #expect(cadence.heldBack == 2)
        #expect(cadence.forcedReads == 1)
    }

    @Test("Another app forces its own read while the first is held back")
    func secondAppForcesItsOwnRead() {
        var cadence = ItemChangeCadence()
        var forced7 = [TimeInterval]()
        var forced9 = [TimeInterval]()
        var time = 0.0
        while time <= 20 {
            if Self.isRead(cadence.noteEvent(pid: 7, at: time)) {
                forced7.append(time)
            }
            if time >= 6, Self.isRead(cadence.noteEvent(pid: 9, at: time)) {
                forced9.append(time)
            }
            time += 0.5
        }
        #expect(forced7 == [5])
        // Within 5 s of its first event at 6, although app 7 forced one at 5.
        #expect(forced9.count == 1)
        #expect(forced9.allSatisfy { $0 > 6 && $0 <= 11 })
        #expect(cadence.forcedReads == 2)
    }

    @Test("Events without an app keep today's 5 s rule")
    func eventsWithoutAnAppKeepTheFiveSecondRule() {
        var cadence = ItemChangeCadence()
        let forced = Self.forcedTimes(&cadence, pid: nil, from: 0, through: 20)
        #expect(forced == [5, 10.5, 16])
        #expect(cadence.heldBack == 0)
    }

    @Test("A busy app plus helper launches every 3 s forces no more than every 30 s")
    func helpersDoNotBypassTheGap() {
        var cadence = ItemChangeCadence()
        var forced = [TimeInterval]()
        var time = 0.0
        while time <= 70 {
            if Self.isRead(cadence.noteEvent(.app(7), at: time)) {
                forced.append(time)
            }
            if time.truncatingRemainder(dividingBy: 3) == 0 {
                #expect(cadence.noteEvent(.helper, at: time) == .ignore)
            }
            time += 0.5
        }
        #expect(forced == [5, 35, 65])
        #expect(cadence.forcedReads == 3)
    }

    @Test("A helper event neither starts, extends nor forces a burst")
    func helperEventsAreIgnored() {
        var cadence = ItemChangeCadence()
        #expect(cadence.noteEvent(.helper, at: 0) == .ignore)
        #expect(cadence.noteEvent(.helper, at: 5) == .ignore)
        #expect(cadence.forcedReads == 0)
        // The burst starts with the app's event at 6, not with a helper's.
        #expect(cadence.noteEvent(.app(7), at: 6) == .waitForQuiet)
        #expect(cadence.noteEvent(.helper, at: 8) == .ignore)
        #expect(cadence.noteEvent(.app(7), at: 10.5) == .waitForQuiet)
        #expect(cadence.noteEvent(.app(7), at: 11) == .readNow(.owners([7])))
    }

    @Test("A launch that may add an item forces at the 5 s rule while a busy app is held back")
    func systemEventsStillForce() {
        var cadence = ItemChangeCadence()
        _ = Self.forcedTimes(&cadence, pid: 7, from: 0, through: 5)
        // The busy app goes on and is held back from 10.5 on.
        _ = Self.forcedTimes(&cadence, pid: 7, from: 5.5, through: 11)
        #expect(cadence.noteEvent(.helper, at: 11.2) == .ignore)
        #expect(cadence.noteEvent(.system, at: 11.4) == .readNow(.everything))
        #expect(cadence.noteEvent(pid: nil, at: 11.6) == .waitForQuiet)
    }

    @Test("A burst of app events only ends with exactly those apps")
    func appBurstNamesItsApps() {
        var cadence = ItemChangeCadence()
        _ = cadence.noteEvent(.app(7), at: 0)
        _ = cadence.noteEvent(.app(9), at: 0.5)
        _ = cadence.noteEvent(.app(7), at: 1)
        #expect(cadence.didRead() == .owners([7, 9]))
        // The read cleared the burst, so no app is named any more.
        #expect(cadence.didRead() == .everything)
    }

    @Test("A burst with a system event ends with everything")
    func systemEventWidensTheBurst() {
        var cadence = ItemChangeCadence()
        _ = cadence.noteEvent(.app(7), at: 0)
        _ = cadence.noteEvent(.system, at: 0.5)
        _ = cadence.noteEvent(.app(9), at: 1)
        #expect(cadence.didRead() == .everything)
        // The next burst starts anew.
        _ = cadence.noteEvent(.app(7), at: 3)
        #expect(cadence.didRead() == .owners([7]))
    }

    @Test("A forced read carries the burst's scope and ends the burst")
    func forcedReadCarriesTheScope() {
        var apps = ItemChangeCadence()
        _ = apps.noteEvent(.app(7), at: 0)
        _ = apps.noteEvent(.app(9), at: 2)
        #expect(apps.noteEvent(.app(7), at: 5) == .readNow(.owners([7, 9])))
        #expect(apps.didRead() == .everything)

        var all = ItemChangeCadence()
        _ = all.noteEvent(.app(7), at: 0)
        #expect(all.noteEvent(.system, at: 5) == .readNow(.everything))
    }

    @Test("A debounced read ends the burst")
    func didReadEndsTheBurst() {
        var cadence = ItemChangeCadence()
        #expect(cadence.noteEvent(pid: 7, at: 0) == .waitForQuiet)
        #expect(cadence.noteEvent(pid: 7, at: 4) == .waitForQuiet)
        cadence.didRead()
        // A new burst starts at 5.5; 5 s after the old one's start is not enough.
        #expect(cadence.noteEvent(pid: 7, at: 5.5) == .waitForQuiet)
        #expect(cadence.noteEvent(pid: 7, at: 10) == .waitForQuiet)
        #expect(cadence.noteEvent(pid: 7, at: 10.5) == .readNow(.owners([7])))
        #expect(cadence.forcedReads == 1)
    }

    @Test("A held-back app may force again once 30 s passed, also in a later burst")
    func heldBackAppForcesAfterTheGap() {
        var cadence = ItemChangeCadence()
        _ = Self.forcedTimes(&cadence, pid: 7, from: 0, through: 5)
        cadence.didRead()
        #expect(cadence.noteEvent(pid: 7, at: 30) == .waitForQuiet)
        #expect(cadence.noteEvent(pid: 7, at: 34.5) == .waitForQuiet)
        #expect(cadence.noteEvent(pid: 7, at: 35) == .readNow(.owners([7])))
    }

    @Test("Apps whose last forced read is older than 30 s are forgotten")
    func forgetsOldApps() {
        var cadence = ItemChangeCadence()
        _ = Self.forcedTimes(&cadence, pid: 7, from: 0, through: 5)
        _ = Self.forcedTimes(&cadence, pid: 9, from: 5.5, through: 10.5)
        #expect(cadence.rememberedApps == 2)
        cadence.didRead()
        _ = cadence.noteEvent(pid: nil, at: 36)
        #expect(cadence.rememberedApps == 1)
        _ = cadence.noteEvent(pid: nil, at: 41)
        #expect(cadence.rememberedApps == 0)
    }
}
