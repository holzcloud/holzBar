// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("DDCPacket")
struct DDCPacketTests {
    @Test("The four controls carry their MCCS codes, in card order, and nothing else")
    func controls() {
        #expect(DDCControl.allCases == [.brightness, .contrast, .volume, .mute])
        #expect(DDCControl.allCases.map(\.rawValue) == [0x10, 0x12, 0x62, 0x8D])
        #expect(DDCControl(rawValue: 0x60) == nil)
    }

    @Test("The frames match the vectors computed from the standard's checksum rule")
    func vectors() {
        #expect(DDCPacket.getVCP(.brightness) == [0x82, 0x01, 0x10, 0xAC])
        #expect(DDCPacket.capabilitiesRequest(offset: 0) == [0x83, 0xF3, 0x00, 0x00, 0x4F])
        #expect(DDCPacket.capabilitiesRequest(offset: 32) == [0x83, 0xF3, 0x00, 0x20, 0x6F])
        #expect(DDCPacket.setVCP(.brightness, value: 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A])
        #expect(DDCPacket.setVCP(.mute, value: 1) == [0x84, 0x03, 0x8D, 0x00, 0x01, 0x34])
    }

    @Test("Every frame's checksum is the XOR of both addresses and every byte before it")
    func checksumRule() {
        var frames = [[UInt8]]()
        for control in DDCControl.allCases {
            frames.append(DDCPacket.getVCP(control))
            for value: UInt16 in [0, 1, 2, 50, 100, 255, 256, 0x1234, .max] {
                frames.append(DDCPacket.setVCP(control, value: value))
            }
        }
        for offset: UInt16 in [0, 32, 64, 101, 0x0100, .max] {
            frames.append(DDCPacket.capabilitiesRequest(offset: offset))
        }
        for frame in frames {
            let whole = frame.reduce(DDCPacket.displayWriteAddress ^ DDCPacket.hostAddress, ^)
            #expect(whole == 0)
            #expect(frame[0] == 0x80 | UInt8(frame.count - 2))
        }
    }

    @Test("Values and offsets are big-endian")
    func bigEndian() {
        let set = DDCPacket.setVCP(.volume, value: 0x1234)
        #expect(Array(set[2...4]) == [0x62, 0x12, 0x34])
        let request = DDCPacket.capabilitiesRequest(offset: 0x0120)
        #expect(Array(request[2...3]) == [0x01, 0x20])
    }

    @Test("The reply sizes fit a Get VCP reply and a full capabilities fragment")
    func replySizes() {
        #expect(DDCPacket.valueReplyLength == 11)
        #expect(DDCPacket.capabilitiesReplyLength == 38)
    }

    @Test("The module's waits keep their values, and the wake wait is longer than the settle")
    func moduleTiming() {
        #expect(DDCTiming.settle == .milliseconds(300))
        #expect(DDCTiming.readingIndicatorDelay == .milliseconds(150))
        #expect(DDCTiming.wakeWait == .seconds(3))
        #expect(DDCTiming.wakeWait > DDCTiming.settle)
    }

    @Test("A request is sent more than once, with the reply waits of the standard")
    func transferTiming() {
        #expect(DDCTiming.requestRepeats >= 2)
        #expect(DDCTiming.attempts >= 1)
        #expect(DDCTiming.valueReplyWait >= .milliseconds(40))
        #expect(DDCTiming.capabilitiesReplyWait >= .milliseconds(50))
        #expect(DDCTiming.writeRecovery >= .milliseconds(50))
    }

    @Test("A read that asks both addresses stays within the read budget")
    func worstCaseRead() {
        let addresses = DDCChipAddress.allCases.count
        #expect(DDCTiming.worstCaseRead(replyWait: DDCTiming.valueReplyWait, addresses: addresses) <= DDCTiming.readBudget)
        #expect(DDCTiming.worstCaseRead(replyWait: DDCTiming.capabilitiesReplyWait, addresses: addresses) <= DDCTiming.readBudget)
    }

    @Test("The standard chip address comes first")
    func chipAddresses() {
        #expect(DDCChipAddress.standard.rawValue == 0x37)
        #expect(DDCChipAddress.allCases.first == .standard)
    }

    @Test("An unknown display is asked at both addresses, a known one only where it answered")
    func addressKnowledge() {
        let unknown = DDCAddressKnowledge.unknown
        #expect(unknown.readAddresses == [.standard, .alternate])
        #expect(unknown.writeAddress == nil)
        #expect(DDCAddressKnowledge.known(.alternate).readAddresses == [.alternate])
        #expect(DDCAddressKnowledge.known(.alternate).writeAddress == .alternate)
        #expect(DDCAddressKnowledge.alternateRuledOut.readAddresses == [.standard])
        #expect(DDCAddressKnowledge.alternateRuledOut.writeAddress == nil)
    }

    @Test("A read that answers fixes the address; one that does not rules the other one out")
    func addressLearning() {
        let unknown = DDCAddressKnowledge.unknown
        #expect(unknown.after(answeredAt: .standard, asked: [.standard]) == .known(.standard))
        #expect(unknown.after(answeredAt: .alternate, asked: [.standard, .alternate]) == .known(.alternate))
        #expect(unknown.after(answeredAt: nil, asked: [.standard, .alternate]) == .alternateRuledOut)
        #expect(unknown.after(answeredAt: nil, asked: [.standard]) == .unknown)
        #expect(DDCAddressKnowledge.known(.standard).after(answeredAt: nil, asked: [.standard]) == .known(.standard))
        #expect(DDCAddressKnowledge.alternateRuledOut.after(answeredAt: .standard, asked: [.standard]) == .known(.standard))
    }
}
