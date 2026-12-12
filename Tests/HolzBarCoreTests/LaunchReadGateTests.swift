//
//  LaunchReadGateTests.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Testing

@testable import HolzBarCore

@Suite("Launch read gate")
struct LaunchReadGateTests {
    @Test("Before the launch work ended no event may act, afterwards every one may")
    func actsOnlyAfterTheLaunchWork() {
        var gate = LaunchReadGate()
        let itemsBefore = gate.note(.items)
        let layoutBefore = gate.note(.layoutShown)
        let launchBefore = gate.note(.applicationLaunch)
        #expect(!itemsBefore)
        #expect(!layoutBefore)
        #expect(!launchBefore)
        #expect(!gate.isLaunchWorkDone)

        _ = gate.finishLaunch()

        let itemsAfter = gate.note(.items)
        let layoutAfter = gate.note(.layoutShown)
        let launchAfter = gate.note(.applicationLaunch)
        #expect(itemsAfter)
        #expect(layoutAfter)
        #expect(launchAfter)
        #expect(gate.isLaunchWorkDone)
    }

    @Test("With nothing noted the follow-up reads and restores nothing")
    func nothingNoted() {
        var gate = LaunchReadGate()
        let followUp = gate.finishLaunch()
        #expect(!followUp.readsItems)
        #expect(!followUp.asksEveryone)
        #expect(!followUp.restoresLaunchedApps)
        #expect(followUp == .none)
    }

    @Test("An items event reads again without asking everyone")
    func itemsEvent() {
        var gate = LaunchReadGate()
        _ = gate.note(.items)
        let followUp = gate.finishLaunch()
        #expect(followUp.readsItems)
        #expect(!followUp.asksEveryone)
        #expect(!followUp.restoresLaunchedApps)
    }

    @Test("A shown Layout pane reads again and asks everyone")
    func layoutEvent() {
        var gate = LaunchReadGate()
        _ = gate.note(.layoutShown)
        let followUp = gate.finishLaunch()
        #expect(followUp.readsItems)
        #expect(followUp.asksEveryone)
        #expect(!followUp.restoresLaunchedApps)
    }

    @Test("A launched application restores launched apps")
    func applicationLaunchEvent() {
        var gate = LaunchReadGate()
        _ = gate.note(.applicationLaunch)
        let followUp = gate.finishLaunch()
        #expect(followUp.restoresLaunchedApps)
        #expect(!followUp.readsItems)
        #expect(!followUp.asksEveryone)
    }

    @Test("Several events of each kind make one follow-up")
    func severalEvents() {
        var gate = LaunchReadGate()
        for _ in 0..<3 {
            _ = gate.note(.applicationLaunch)
            _ = gate.note(.layoutShown)
            _ = gate.note(.items)
        }
        let followUp = gate.finishLaunch()
        #expect(followUp == LaunchReadGate.FollowUp(readsItems: true, asksEveryone: true, restoresLaunchedApps: true))
    }

    @Test("A second end of the launch work asks for nothing")
    func finishedTwice() {
        var gate = LaunchReadGate()
        _ = gate.note(.items)
        _ = gate.finishLaunch()
        _ = gate.note(.layoutShown)
        let second = gate.finishLaunch()
        #expect(second == .none)
        #expect(gate.isLaunchWorkDone)
    }
}
