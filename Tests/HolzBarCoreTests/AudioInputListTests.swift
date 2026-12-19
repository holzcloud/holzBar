// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("AudioInputList")
struct AudioInputListTests {
    private func device(
        _ uid: String,
        name: String? = nil,
        channels: Int = 1,
        hidden: Bool = false,
        transport: AudioTransport = .builtIn
    ) -> AudioInputDevice {
        AudioInputDevice(uid: uid, name: name ?? uid, inputChannels: channels, isHidden: hidden, transport: transport)
    }

    @Test("Aggregate, virtual, hidden, input-less and duplicate devices are not listed")
    func filters() {
        let devices = [
            device("mic", name: "MacBook Pro Microphone"),
            device("pods", name: "AirPods", transport: .bluetooth),
            device("aggregate", name: "Aggregate", transport: .aggregate),
            device("loopback", name: "Loopback", transport: .virtual),
            device("hidden", name: "Hidden", hidden: true),
            device("speakers", name: "Speakers", channels: 0),
            device("pods", name: "AirPods again", transport: .bluetooth),
        ]
        let rows = AudioInputList.rows(devices, currentUID: "mic")
        #expect(rows.map(\.name) == ["AirPods", "MacBook Pro Microphone"])
        #expect(rows.map(\.id) == ["pods", "mic"])
    }

    @Test("The current UID marks exactly one row, an unknown or missing one marks none")
    func currentRow() {
        let devices = [device("a"), device("b"), device("c")]
        #expect(AudioInputList.rows(devices, currentUID: "b").map(\.isCurrent) == [false, true, false])
        #expect(AudioInputList.rows(devices, currentUID: "zzz").allSatisfy { !$0.isCurrent })
        #expect(AudioInputList.rows(devices, currentUID: nil).allSatisfy { !$0.isCurrent })
    }

    @Test("Rows sort by name in the Finder's order and never move the current one to the top")
    func ordering() {
        let devices = [device("1", name: "zeta"), device("2", name: "Alpha"), device("3", name: "beta")]
        #expect(AudioInputList.rows(devices, currentUID: "1").map(\.name) == ["Alpha", "beta", "zeta"])
        #expect(AudioInputList.rows(devices, currentUID: "2").map(\.name) == ["Alpha", "beta", "zeta"])
        let numbered = [device("1", name: "Input 10"), device("2", name: "Input 2")]
        #expect(AudioInputList.rows(numbered, currentUID: nil).map(\.name) == ["Input 2", "Input 10"])
    }

    @Test("Two devices with the same name sort by UID")
    func tieBreak() {
        let devices = [device("uid-b", name: "Same"), device("uid-a", name: "Same")]
        #expect(AudioInputList.rows(devices, currentUID: nil).map(\.id) == ["uid-a", "uid-b"])
    }

    @Test("A long name is cut to the same length as the output list's")
    func longName() {
        let name = String(repeating: "x", count: 120)
        let rows = AudioInputList.rows([device("a", name: name)], currentUID: nil)
        #expect(rows.first?.name.count == AudioOutputList.maximumNameLength)
        #expect(AudioInputList.currentName([device("a", name: name)], currentUID: "a")?.count == 80)
    }

    @Test("The current name is found even when the device is not listed, and is nil without a match")
    func currentName() {
        let devices = [
            device("mic", name: "Microphone"),
            device("agg", name: "Aggregate", transport: .aggregate),
        ]
        #expect(AudioInputList.currentName(devices, currentUID: "mic") == "Microphone")
        #expect(AudioInputList.currentName(devices, currentUID: "agg") == "Aggregate")
        #expect(AudioInputList.currentName(devices, currentUID: "zzz") == nil)
        #expect(AudioInputList.currentName(devices, currentUID: nil) == nil)
        #expect(AudioInputList.currentName([], currentUID: "mic") == nil)
    }

    @Test("The symbol follows the transport, a microphone where there is none of its own")
    func symbols() {
        #expect(AudioInputList.symbol(for: .builtIn) == "laptopcomputer")
        #expect(AudioInputList.symbol(for: .bluetooth) == "headphones")
        #expect(AudioInputList.symbol(for: .hdmi) == "display")
        #expect(AudioInputList.symbol(for: .airPlay) == "airplayaudio")
        #expect(AudioInputList.symbol(for: .usb) == "mic")
        #expect(AudioInputList.symbol(for: .other) == "mic")
        let rows = AudioInputList.rows([device("a", transport: .usb)], currentUID: nil)
        #expect(rows.first?.symbol == "mic")
    }

    @Test("The picker is offered from two rows on")
    func offersPicker() {
        let one = AudioInputList.rows([device("a")], currentUID: "a")
        let two = AudioInputList.rows([device("a"), device("b")], currentUID: "a")
        #expect(!AudioInputList.offersPicker([]))
        #expect(!AudioInputList.offersPicker(one))
        #expect(AudioInputList.offersPicker(two))
    }

    @Test("A switch is read back with the output switch's rule")
    func readBack() {
        let start = Date(timeIntervalSince1970: 1_000)
        let pending = AudioOutputSwitch(targetUID: "b", startedAt: start)
        #expect(pending.state(currentUID: "a", now: start.addingTimeInterval(1)) == .pending)
        #expect(pending.state(currentUID: "b", now: start.addingTimeInterval(1)) == .done)
        #expect(pending.state(currentUID: "a", now: start.addingTimeInterval(AudioOutputList.switchTimeout)) == .gaveUp)
    }
}
