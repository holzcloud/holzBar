//
//  DDCSession.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The current and largest value of one control of one monitor, as the monitor reported them.
nonisolated struct DDCControlValue: Equatable, Sendable {
    /// The control.
    let control: DDCControl
    /// The raw value now.
    let current: UInt16
    /// The largest raw value the monitor accepts, never 0.
    let maximum: UInt16
}

/// What a survey found for one display.
nonisolated struct DDCDisplayReport: Equatable, Sendable {
    /// The outcome for one display.
    enum Outcome: Equatable, Sendable {
        /// The controls that read, in the order brightness, contrast, volume, mute.
        case answered([DDCControlValue])
        /// No control read. `tried` is `false` when no DDC channel could be paired with the
        /// display, so it was not asked.
        case noAnswer(tried: Bool)
        /// The display is identical to another one; it is never read or written.
        case indistinguishable
    }

    /// The display's identifier.
    let id: UInt32
    /// What the survey found.
    let outcome: Outcome
}

/// How one call into the I2C channel ended.
nonisolated enum DDCTransferResult: Equatable, Sendable {
    /// The call worked; a read carries the bytes it read, a write none.
    case done([UInt8])
    /// The call failed quickly.
    case failed
    /// The call failed only after a long wait, the way a chip address without a device behaves.
    case timedOut
}

/// The registry entries the transport found: the framebuffers that report a monitor's numbers,
/// and the DDC channel paired with each framebuffer that has one.
nonisolated struct DDCDiscovery<Handle> {
    /// Every framebuffer with all three numbers, also those without a channel, so identical
    /// monitors are recognised as such.
    let framebuffers: [DDCDisplayMatch.Framebuffer]
    /// The channel of a framebuffer, by its index in ``framebuffers``.
    let handles: [Int: Handle]
}

/// What the session needs from the hardware: a registry search, I2C writes and reads, and a
/// pause that blocks the caller.
nonisolated protocol DDCTransport {
    /// An open DDC channel.
    associatedtype Handle

    /// Searches the registry for the framebuffers and their channels.
    func discover() -> DDCDiscovery<Handle>

    /// Writes a request to a channel. A done write carries no bytes.
    func write(_ bytes: [UInt8], to handle: Handle, at address: DDCChipAddress) -> DDCTransferResult

    /// Reads `count` bytes of a reply from offset 0.
    func read(count: Int, from handle: Handle, at address: DDCChipAddress) -> DDCTransferResult

    /// Blocks for `duration`. There is no suspension point: nothing else runs on the bus meanwhile.
    func pause(_ duration: Duration)
}

/// The module's DDC/CI logic over a transport: surveys, reads, read-backs and writes.
///
/// It keeps what it learned in this bus's life: the channels of the last registry search, the
/// largest value each control reported, the chip address each display answers at, which
/// displays answered, and the controls each display's capabilities string lists for the current
/// hub opening. A write goes only to a control that was read before, at the address that
/// answered. It never logs and never stores anything.
nonisolated struct DDCSession<Transport: DDCTransport> {
    private struct ControlKey: Hashable {
        let display: UInt32
        let control: DDCControl
    }

    /// A capabilities read that ended: the controls to read, or `nil` when the string gave none.
    private struct Candidates {
        let controls: [DDCControl]?
    }

    /// How an exchange of one request and its reply ended.
    private enum Exchange<Value> {
        case value(Value)
        case unsupported
        /// No valid reply. `unreachable` is true when every address asked timed out.
        case noReply(unreachable: Bool)
        case cancelled
    }

    /// What a reply says.
    private enum Interpretation<Value> {
        case accept(Value)
        case unsupported
        case retry
    }

    let transport: Transport

    private var discovery: DDCDiscovery<Transport.Handle>?
    private var displays = [DDCDisplayMatch.Display]()
    private var displayIDs: Set<UInt32>?
    private var match = DDCDisplayMatch.Result(pairs: [:], indistinguishable: [])
    private var maxima = [ControlKey: UInt16]()
    private var addresses = [UInt32: DDCAddressKnowledge]()
    private var capabilities = [UInt32: Candidates]()
    private var capabilitiesOpening: Int?
    private var answeredBefore = Set<UInt32>()

    init(transport: Transport) {
        self.transport = transport
    }

    // MARK: Survey

    /// One report per display, in the given order; fewer only when the task is cancelled.
    mutating func survey(_ displays: [DDCDisplayMatch.Display], opening: Int) -> [DDCDisplayReport] {
        let ids = Set(displays.map(\.id))
        self.displays = displays
        if ids != displayIDs || discovery == nil {
            displayIDs = ids
            maxima.removeAll()
            addresses.removeAll()
            capabilities.removeAll()
            capabilitiesOpening = opening
            searchRegistry()
        } else {
            rematch()
        }
        if opening != capabilitiesOpening {
            capabilities.removeAll()
            capabilitiesOpening = opening
        }
        var reports = [DDCDisplayReport]()
        for display in displays {
            if Task.isCancelled {
                break
            }
            guard let outcome = surveyOutcome(for: display.id) else {
                break
            }
            if case .answered = outcome {
                answeredBefore.insert(display.id)
            }
            reports.append(DDCDisplayReport(id: display.id, outcome: outcome))
        }
        return reports
    }

    /// The outcome for one display, or `nil` when the task was cancelled.
    private mutating func surveyOutcome(for id: UInt32) -> DDCDisplayReport.Outcome? {
        if match.indistinguishable.contains(id) {
            return .indistinguishable
        }
        guard let handle = handle(for: id) else {
            return .noAnswer(tried: false)
        }
        guard let outcome = readControls(of: id, on: handle) else {
            return nil
        }
        guard outcome == .noAnswer(tried: true), answeredBefore.contains(id) else {
            return outcome
        }
        // It answered before: its channel may have gone stale after a sleep or a dock
        // re-enumeration. One new search, one more try.
        if capabilities[id]?.controls == nil {
            capabilities[id] = nil
        }
        searchRegistry()
        if match.indistinguishable.contains(id) {
            return .indistinguishable
        }
        guard let fresh = self.handle(for: id) else {
            return .noAnswer(tried: false)
        }
        return readControls(of: id, on: fresh)
    }

    /// Reads the controls of one display: those its capabilities string lists, or brightness
    /// first and the others only when it answers. `nil` when the task was cancelled.
    private mutating func readControls(of id: UInt32, on handle: Transport.Handle) -> DDCDisplayReport.Outcome? {
        let candidates: [DDCControl]?
        if let cached = capabilities[id] {
            candidates = cached.controls
        } else {
            switch readCapabilities(of: id, on: handle) {
            case .value(let controls):
                capabilities[id] = Candidates(controls: controls)
                candidates = controls
            case .noReply(unreachable: true):
                // Not a single call reached the display: asking it for values would only wait
                // the same way again.
                capabilities[id] = Candidates(controls: nil)
                return .noAnswer(tried: true)
            case .noReply, .unsupported:
                capabilities[id] = Candidates(controls: nil)
                candidates = nil
            case .cancelled:
                return nil
            }
        }
        var values = [DDCControlValue]()
        if let candidates {
            for control in candidates {
                switch readValue(control, of: id, on: handle) {
                case .value(let value):
                    values.append(value)
                case .cancelled:
                    return nil
                case .unsupported, .noReply:
                    continue
                }
            }
        } else {
            switch readValue(.brightness, of: id, on: handle) {
            case .value(let value):
                values.append(value)
            case .unsupported:
                break
            case .noReply:
                return .noAnswer(tried: true)
            case .cancelled:
                return nil
            }
            for control in DDCControl.allCases where control != .brightness {
                switch readValue(control, of: id, on: handle) {
                case .value(let value):
                    values.append(value)
                case .cancelled:
                    return nil
                case .unsupported, .noReply:
                    continue
                }
            }
        }
        let confirmed = Set(values.map(\.control))
        return DDCCapabilities.rows(confirmed: confirmed).isEmpty ? .noAnswer(tried: true) : .answered(values)
    }

    // MARK: Reads and writes

    /// Reads a control of a paired display, or `nil`.
    mutating func read(_ control: DDCControl, of id: UInt32) -> DDCControlValue? {
        guard let handle = handle(for: id), case .value(let value) = readValue(control, of: id, on: handle) else {
            return nil
        }
        return value
    }

    /// Reads a control after a write. When that gives nothing for a control read before, the
    /// registry is searched again and the control read once more.
    mutating func readBack(_ control: DDCControl, of id: UInt32) -> DDCControlValue? {
        if let value = read(control, of: id) {
            return value
        }
        guard !Task.isCancelled, maxima[ControlKey(display: id, control: control)] != nil else {
            return nil
        }
        searchRegistry()
        return read(control, of: id)
    }

    /// Sets a control of a display that is paired and whose control was read before, to a value
    /// within the maximum it reported. A send that fails is tried once more after a new registry
    /// search. `true` only when a send worked.
    mutating func write(_ control: DDCControl, raw: UInt16, to id: UInt32) -> Bool {
        guard
            let maximum = maxima[ControlKey(display: id, control: control)],
            let value = DDCLevel.writable(raw: raw, for: control, maximum: maximum),
            let address = addresses[id]?.writeAddress,
            let handle = handle(for: id)
        else {
            return false
        }
        let request = DDCPacket.setVCP(control, value: value)
        if send(request, on: handle, at: address) == nil {
            transport.pause(DDCTiming.writeRecovery)
            return true
        }
        searchRegistry()
        guard let fresh = self.handle(for: id) else {
            return false
        }
        let sent = send(request, on: fresh, at: address) == nil
        transport.pause(DDCTiming.writeRecovery)
        return sent
    }

    // MARK: Exchanges

    private mutating func readValue(
        _ control: DDCControl,
        of id: UInt32,
        on handle: Transport.Handle
    ) -> Exchange<DDCControlValue> {
        let exchange: Exchange<(current: UInt16, maximum: UInt16)> = self.exchange(
            DDCPacket.getVCP(control),
            replyLength: DDCPacket.valueReplyLength,
            replyWait: DDCTiming.valueReplyWait,
            display: id,
            handle: handle
        ) { bytes in
            switch DDCReply.parse(bytes, expecting: control) {
            case let .value(current, maximum): .accept((current, maximum))
            case .unsupported: .unsupported
            case .nullMessage, .invalid: .retry
            }
        }
        switch exchange {
        case .value(let reply):
            maxima[ControlKey(display: id, control: control)] = reply.maximum
            return .value(DDCControlValue(control: control, current: reply.current, maximum: reply.maximum))
        case .unsupported:
            return .unsupported
        case .noReply(let unreachable):
            return .noReply(unreachable: unreachable)
        case .cancelled:
            return .cancelled
        }
    }

    /// The controls the capabilities string lists, read fragment by fragment from offset 0.
    /// `.value(nil)` when some fragments read but the string names none of the four controls.
    private mutating func readCapabilities(of id: UInt32, on handle: Transport.Handle) -> Exchange<[DDCControl]?> {
        var assembler = DDCCapabilities.Assembler()
        var fragments = 0
        while !assembler.isComplete {
            let offset = assembler.nextOffset
            let exchange: Exchange<[UInt8]> = self.exchange(
                DDCPacket.capabilitiesRequest(offset: offset),
                replyLength: DDCPacket.capabilitiesReplyLength,
                replyWait: DDCTiming.capabilitiesReplyWait,
                display: id,
                handle: handle
            ) { bytes in
                DDCCapabilities.fragment(bytes, expectingOffset: offset).map { .accept($0) } ?? .retry
            }
            switch exchange {
            case .value(let fragment):
                assembler.append(fragment)
                fragments += 1
            case .cancelled:
                return .cancelled
            case .noReply(let unreachable):
                if fragments == 0 {
                    return .noReply(unreachable: unreachable)
                }
                return .value(DDCCapabilities.candidates(listed: DDCCapabilities.parse(assembler.text)))
            case .unsupported:
                return .unsupported
            }
        }
        return .value(DDCCapabilities.candidates(listed: DDCCapabilities.parse(assembler.text)))
    }

    /// Sends a request and reads its reply, at each address the display may answer at, until a
    /// reply is accepted, the attempts are used up or the task is cancelled. The address that
    /// answers is remembered for the display.
    private mutating func exchange<Value>(
        _ request: [UInt8],
        replyLength: Int,
        replyWait: Duration,
        display id: UInt32,
        handle: Transport.Handle,
        interpret: ([UInt8]) -> Interpretation<Value>
    ) -> Exchange<Value> {
        let knowledge = addresses[id] ?? .unknown
        var asked = [DDCChipAddress]()
        var unreachable = true
        for address in knowledge.readAddresses {
            asked.append(address)
            var timedOut = false
            for attempt in 0..<DDCTiming.attempts {
                if Task.isCancelled {
                    return .cancelled
                }
                if attempt > 0 {
                    transport.pause(DDCTiming.retryWait)
                }
                if let failure = send(request, on: handle, at: address) {
                    timedOut = failure == .timedOut
                    if timedOut {
                        break
                    }
                    continue
                }
                transport.pause(replyWait)
                let result = transport.read(count: replyLength, from: handle, at: address)
                guard case .done(let bytes) = result else {
                    timedOut = result == .timedOut
                    if timedOut {
                        break
                    }
                    continue
                }
                switch interpret(bytes) {
                case .accept(let value):
                    addresses[id] = knowledge.after(answeredAt: address, asked: asked)
                    return .value(value)
                case .unsupported:
                    addresses[id] = knowledge.after(answeredAt: address, asked: asked)
                    return .unsupported
                case .retry:
                    continue
                }
            }
            if !timedOut {
                unreachable = false
            }
        }
        addresses[id] = knowledge.after(answeredAt: nil, asked: asked)
        return .noReply(unreachable: unreachable)
    }

    /// Writes a request ``DDCTiming/requestRepeats`` times. `nil` when every write worked,
    /// otherwise how the first failing one ended.
    private func send(_ request: [UInt8], on handle: Transport.Handle, at address: DDCChipAddress) -> DDCTransferResult? {
        for index in 0..<DDCTiming.requestRepeats {
            if index > 0 {
                transport.pause(DDCTiming.repeatGap)
            }
            let result = transport.write(request, to: handle, at: address)
            guard case .done = result else {
                return result
            }
        }
        return nil
    }

    // MARK: Registry

    private mutating func searchRegistry() {
        discovery = transport.discover()
        rematch()
    }

    private mutating func rematch() {
        match = DDCDisplayMatch.match(displays: displays, framebuffers: discovery?.framebuffers ?? [])
    }

    private func handle(for id: UInt32) -> Transport.Handle? {
        guard let index = match.pairs[id] else {
            return nil
        }
        return discovery?.handles[index]
    }
}
