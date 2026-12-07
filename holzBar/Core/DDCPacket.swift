//
//  DDCPacket.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: DDC/CI on Apple silicon, follows
//  MonitorControl (https://github.com/MonitorControl/MonitorControl, MIT License) and
//  m1ddc by waydabber (https://github.com/waydabber/m1ddc, MIT License)
//

import Foundation

/// The monitor controls the module reads and sets over DDC/CI, by their MCCS VCP code.
///
/// These four are the only codes a request can ever carry: there is no case for the input
/// source, and no request can be built from a raw code. The declaration order is the order in
/// which a monitor's card lists them.
nonisolated enum DDCControl: UInt8, CaseIterable, Sendable {
    /// Luminance.
    case brightness = 0x10
    /// Contrast.
    case contrast = 0x12
    /// The speaker volume.
    case volume = 0x62
    /// Audio mute: 1 mutes, 2 unmutes.
    case mute = 0x8D
}

/// The waits of the module and of one DDC/CI transfer.
///
/// The first three are the module's own: how long it waits before reading a control back
/// after a write, before it shows a spinner, and after a wake or a display change. The others
/// shape one transfer on the bus. They follow the DDC/CI 1.1 rules for the host (wait at least
/// 40 ms before reading the reply to a Get VCP request, 50 ms before reading a capabilities
/// reply, 50 ms after a Set VCP request before the next message) and were checked against a
/// monitor that answers a request only after it was sent twice in a row.
nonisolated enum DDCTiming {
    /// The wait after the last write before the control is read back.
    static let settle: Duration = .milliseconds(300)

    /// How long a survey may run before the cards show a spinner.
    static let readingIndicatorDelay: Duration = .milliseconds(150)

    /// No transfer for this long after the Mac wakes or a display changes.
    static let wakeWait: Duration = .seconds(3)

    /// How many times a request is written before its reply is read. A monitor that answers
    /// the first request finds the same request again, which changes nothing: a Get VCP or
    /// capabilities request only asks, and a Set VCP request sets the same value twice.
    static let requestRepeats = 2

    /// The pause between two writes of the same request.
    static let repeatGap: Duration = .milliseconds(10)

    /// The wait between the last write of a Get VCP request and the read of its reply.
    static let valueReplyWait: Duration = .milliseconds(40)

    /// The wait between the last write of a capabilities request and the read of its reply.
    static let capabilitiesReplyWait: Duration = .milliseconds(50)

    /// The pause after a Set VCP request before the bus sends anything else.
    static let writeRecovery: Duration = .milliseconds(50)

    /// How many times one address is asked for one reply before it counts as not answering.
    static let attempts = 3

    /// The pause between two attempts.
    static let retryWait: Duration = .milliseconds(10)

    /// What one call into the I2C channel is allowed in the worst-case estimates below. Such
    /// a call took about 2 to 4 ms on the measured Mac.
    static let transferCallAllowance: Duration = .milliseconds(5)

    /// The longest one read of a value or of one capabilities fragment may take on the bus,
    /// so a monitor that never answers cannot hold it for long.
    static let readBudget: Duration = .milliseconds(500)

    /// The worst case of one attempt: every write, the pauses between them, the reply wait
    /// and the read.
    static func worstCaseAttempt(replyWait: Duration) -> Duration {
        transferCallAllowance * (requestRepeats + 1) + repeatGap * (requestRepeats - 1) + replyWait
    }

    /// The worst case of reading one reply from `addresses` chip addresses, each asked
    /// ``attempts`` times.
    static func worstCaseRead(replyWait: Duration, addresses: Int) -> Duration {
        (worstCaseAttempt(replyWait: replyWait) * attempts + retryWait * (attempts - 1)) * addresses
    }
}

/// The bytes of the DDC/CI requests the module sends, as VESA DDC/CI 1.1 defines them.
///
/// On the wire a request is `[0x6E, 0x51, 0x80 | n, opcode, data..., checksum]`: the display's
/// write address, the host's source address, a length byte counting the opcode and the data,
/// and the XOR of every byte before the checksum. The I2C channel sends the first two bytes
/// itself (the chip address and the data address of the transfer), so a frame here starts with
/// the length byte, and its checksum still takes in both addresses.
nonisolated enum DDCPacket {
    /// The 8-bit address a display is written to.
    static let displayWriteAddress: UInt8 = 0x6E

    /// The source address of the host, sent as the data address of every write.
    static let hostAddress: UInt8 = 0x51

    /// The bytes read for a Get VCP reply: address, length, opcode, result, code, type, the
    /// maximum and the current value (two bytes each) and the checksum.
    static let valueReplyLength = 11

    /// The bytes read for a capabilities reply: address, length, opcode, a two-byte offset, at
    /// most 32 data bytes and the checksum.
    static let capabilitiesReplyLength = 38

    private static let getVCPOpcode: UInt8 = 0x01
    private static let setVCPOpcode: UInt8 = 0x03
    private static let capabilitiesOpcode: UInt8 = 0xF3

    /// The request for the current and largest value of a control.
    static func getVCP(_ control: DDCControl) -> [UInt8] {
        frame(opcode: getVCPOpcode, data: [control.rawValue])
    }

    /// The request that sets a control, the value big-endian.
    static func setVCP(_ control: DDCControl, value: UInt16) -> [UInt8] {
        frame(opcode: setVCPOpcode, data: [control.rawValue, UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    /// The request for the fragment of the capabilities string at `offset`, big-endian.
    static func capabilitiesRequest(offset: UInt16) -> [UInt8] {
        frame(opcode: capabilitiesOpcode, data: [UInt8(offset >> 8), UInt8(offset & 0xFF)])
    }

    /// The XOR of the two addresses and every byte of the message.
    static func checksum(of message: [UInt8]) -> UInt8 {
        message.reduce(displayWriteAddress ^ hostAddress, ^)
    }

    private static func frame(opcode: UInt8, data: [UInt8]) -> [UInt8] {
        let message = [0x80 | UInt8(1 + data.count), opcode] + data
        return message + [checksum(of: message)]
    }
}

/// The chip address a transfer goes to, as the 7-bit address byte the I2C channel takes.
///
/// A monitor answers DDC/CI at the standard address 0x37 (0x6E and 0x6F on the wire). Some
/// display paths of Macs with Apple silicon answer only at 0xB7 instead. The module asks the
/// standard address first and the other one only when the standard address gave no valid
/// reply at all, once per display, and then keeps to the address that answered.
nonisolated enum DDCChipAddress: UInt8, CaseIterable, Sendable {
    /// The DDC/CI address of a monitor.
    case standard = 0x37
    /// The address some display paths of Apple silicon Macs answer at.
    case alternate = 0xB7
}

/// What the bus knows about the address of one display.
nonisolated enum DDCAddressKnowledge: Equatable, Sendable {
    /// Nothing yet: a read asks the standard address and then the other one.
    case unknown
    /// The display answered at this address; every transfer goes there.
    case known(DDCChipAddress)
    /// Neither address answered once; reads ask only the standard address until one answers.
    case alternateRuledOut

    /// The addresses a read asks, in order.
    var readAddresses: [DDCChipAddress] {
        switch self {
        case .unknown: [.standard, .alternate]
        case .known(let address): [address]
        case .alternateRuledOut: [.standard]
        }
    }

    /// The address a write goes to, or `nil` while no address has answered: a write never
    /// probes.
    var writeAddress: DDCChipAddress? {
        if case .known(let address) = self {
            return address
        }
        return nil
    }

    /// The knowledge after a read: the address that answered, or, when none did, the other
    /// address ruled out after it was tried.
    func after(answeredAt address: DDCChipAddress?, asked: [DDCChipAddress]) -> DDCAddressKnowledge {
        if let address {
            return .known(address)
        }
        if case .known = self {
            return self
        }
        return asked.contains(.alternate) ? .alternateRuledOut : self
    }
}
