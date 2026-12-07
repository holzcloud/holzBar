// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

/// A monitor behind a fake I2C channel.
final class FakeMonitor {
    /// The addresses it answers at; any other address times out.
    var addresses: Set<DDCChipAddress> = [.standard]
    /// How often the same request must be written in a row before it is answered.
    var writesNeeded = 2
    /// The capabilities string, or `nil` when the monitor never answers a capabilities request.
    var capabilities: String? = "(prot(monitor)type(lcd)vcp(10 12 62 8D)mccs_ver(2.1))"
    /// The values, current and maximum.
    var values: [DDCControl: (current: UInt16, maximum: UInt16)] = [
        .brightness: (30, 100), .contrast: (50, 100), .volume: (20, 100), .mute: (2, 2),
    ]
    /// Controls it reports as unsupported.
    var unsupported = Set<DDCControl>()
    /// Whether it answers anything at all (DDC/CI off in its menu gives null messages).
    var answers = true
    /// Writes that fail quickly before writes work again.
    var failingWrites = 0

    private var lastRequest: [UInt8]?
    private var repeats = 0

    func write(_ bytes: [UInt8], at address: DDCChipAddress) -> DDCTransferResult {
        guard addresses.contains(address) else {
            return .timedOut
        }
        if failingWrites > 0 {
            failingWrites -= 1
            return .failed
        }
        repeats = bytes == lastRequest ? repeats + 1 : 1
        lastRequest = bytes
        if bytes[1] == 0x03, repeats >= writesNeeded, let control = DDCControl(rawValue: bytes[2]) {
            let value = UInt16(bytes[3]) << 8 | UInt16(bytes[4])
            values[control] = (value, values[control]?.maximum ?? 100)
        }
        return .done([])
    }

    func read(count: Int, at address: DDCChipAddress) -> DDCTransferResult {
        guard addresses.contains(address) else {
            return .timedOut
        }
        var reply: [UInt8] = [0x6E, 0x80, 0xBE]
        if answers, repeats >= writesNeeded, let request = lastRequest {
            reply = self.reply(to: request) ?? reply
        }
        lastRequest = nil
        repeats = 0
        return .done(reply + [UInt8](repeating: 0, count: max(0, count - reply.count)))
    }

    private func reply(to request: [UInt8]) -> [UInt8]? {
        switch request[1] {
        case 0x01:
            guard let control = DDCControl(rawValue: request[2]) else {
                return nil
            }
            if unsupported.contains(control) {
                return Self.frame([0x02, 0x01, control.rawValue, 0, 0, 0, 0, 0])
            }
            guard let value = values[control] else {
                return Self.frame([0x02, 0x01, control.rawValue, 0, 0, 0, 0, 0])
            }
            return Self.frame([
                0x02, 0x00, control.rawValue, 0x00,
                UInt8(value.maximum >> 8), UInt8(value.maximum & 0xFF),
                UInt8(value.current >> 8), UInt8(value.current & 0xFF),
            ])
        case 0xF3:
            guard let capabilities else {
                return nil
            }
            let text = Array(capabilities.utf8)
            let offset = Int(request[2]) << 8 | Int(request[3])
            let data = offset < text.count ? Array(text[offset..<min(offset + 32, text.count)]) : []
            return Self.frame([0xE3, request[2], request[3]] + data)
        default:
            return nil
        }
    }

    private static func frame(_ body: [UInt8]) -> [UInt8] {
        let head: [UInt8] = [0x6E, 0x80 | UInt8(body.count)]
        let bytes = head + body
        return bytes + [bytes.reduce(0x50, ^)]
    }
}

/// A transport over fake monitors, which records what was sent.
final class FakeTransport: DDCTransport {
    typealias Handle = Int

    var monitors: [Int: FakeMonitor] = [:]
    var discovery = DDCDiscovery<Int>(framebuffers: [], handles: [:])
    private(set) var searches = 0
    private(set) var writes: [(bytes: [UInt8], handle: Int, address: DDCChipAddress)] = []
    private(set) var paused: Duration = .zero

    func discover() -> DDCDiscovery<Int> {
        searches += 1
        return discovery
    }

    func write(_ bytes: [UInt8], to handle: Int, at address: DDCChipAddress) -> DDCTransferResult {
        writes.append((bytes, handle, address))
        return monitors[handle]?.write(bytes, at: address) ?? .failed
    }

    func read(count: Int, from handle: Int, at address: DDCChipAddress) -> DDCTransferResult {
        monitors[handle]?.read(count: count, at: address) ?? .failed
    }

    func pause(_ duration: Duration) {
        paused += duration
    }

    func clear() {
        writes.removeAll()
        paused = .zero
    }

    /// The writes that were Set VCP requests.
    var setRequests: [[UInt8]] {
        writes.map(\.bytes).filter { $0[1] == 0x03 }
    }
}

@Suite("DDCSession")
struct DDCSessionTests {
    static let numbers = DDCDisplayMatch.Framebuffer(vendor: 1, product: 2, serial: 3)
    static let display = DDCDisplayMatch.Display(id: 7, vendor: 1, model: 2, serial: 3, isBuiltIn: false)

    /// A session with one paired monitor on handle 1.
    static func make(_ monitor: FakeMonitor = FakeMonitor()) -> (DDCSession<FakeTransport>, FakeTransport) {
        let transport = FakeTransport()
        transport.monitors[1] = monitor
        transport.discovery = DDCDiscovery(framebuffers: [numbers], handles: [0: 1])
        return (DDCSession(transport: transport), transport)
    }

    @Test("A monitor that lists the four controls answers all four, in card order")
    func answersListed() {
        var (session, transport) = Self.make()
        let reports = session.survey([Self.display], opening: 1)
        #expect(reports == [DDCDisplayReport(id: 7, outcome: .answered([
            DDCControlValue(control: .brightness, current: 30, maximum: 100),
            DDCControlValue(control: .contrast, current: 50, maximum: 100),
            DDCControlValue(control: .volume, current: 20, maximum: 100),
            DDCControlValue(control: .mute, current: 2, maximum: 2),
        ]))])
        #expect(transport.searches == 1)
        #expect(transport.writes.allSatisfy { $0.address == .standard })
    }

    @Test("A monitor that answers only a repeated request is still read")
    func repeatedRequest() {
        let monitor = FakeMonitor()
        monitor.writesNeeded = DDCTiming.requestRepeats
        var (session, _) = Self.make(monitor)
        let result1 = session.read(.brightness, of: 7)
        #expect(result1 == nil)
        _ = session.survey([Self.display], opening: 1)
        let result2 = session.read(.brightness, of: 7)
        #expect(result2?.current == 30)
    }

    @Test("Only the listed controls are read")
    func onlyListed() {
        let monitor = FakeMonitor()
        monitor.capabilities = "(vcp(10 60 14(01 05)))"
        var (session, transport) = Self.make(monitor)
        let reports = session.survey([Self.display], opening: 1)
        #expect(reports.first?.outcome == .answered([DDCControlValue(control: .brightness, current: 30, maximum: 100)]))
        let codes = Set(transport.writes.map(\.bytes).filter { $0[1] == 0x01 }.map { $0[2] })
        #expect(codes == [0x10])
    }

    @Test("The capabilities string is read once per opening")
    func capabilitiesCache() {
        var (session, transport) = Self.make()
        _ = session.survey([Self.display], opening: 1)
        transport.clear()
        _ = session.survey([Self.display], opening: 1)
        #expect(!transport.writes.contains { $0.bytes[1] == 0xF3 })
        _ = session.survey([Self.display], opening: 2)
        #expect(transport.writes.contains { $0.bytes[1] == 0xF3 })
        #expect(transport.searches == 1)
    }

    @Test("Without a capabilities string brightness is read first, and a silent monitor is asked nothing more")
    func fallbackSilent() {
        let monitor = FakeMonitor()
        monitor.capabilities = nil
        monitor.answers = false
        var (session, transport) = Self.make(monitor)
        let reports = session.survey([Self.display], opening: 1)
        #expect(reports.first?.outcome == .noAnswer(tried: true))
        let codes = Set(transport.writes.map(\.bytes).filter { $0[1] == 0x01 }.map { $0[2] })
        #expect(codes == [0x10])
    }

    @Test("Without a capabilities string a monitor that answers brightness is asked for the rest")
    func fallbackAnswers() {
        let monitor = FakeMonitor()
        monitor.capabilities = nil
        monitor.unsupported = [.contrast]
        var (session, _) = Self.make(monitor)
        let reports = session.survey([Self.display], opening: 1)
        #expect(reports.first?.outcome == .answered([
            DDCControlValue(control: .brightness, current: 30, maximum: 100),
            DDCControlValue(control: .volume, current: 20, maximum: 100),
            DDCControlValue(control: .mute, current: 2, maximum: 2),
        ]))
    }

    @Test("A monitor that only reports mute does not answer")
    func muteOnly() {
        let monitor = FakeMonitor()
        monitor.capabilities = "(vcp(8D))"
        var (session, _) = Self.make(monitor)
        let result3 = session.survey([Self.display], opening: 1)
        #expect(result3.first?.outcome == .noAnswer(tried: true))
    }

    @Test("Identical displays are never touched, unpaired ones are not asked")
    func indistinguishableAndUnpaired() {
        var (session, transport) = Self.make()
        let twin = DDCDisplayMatch.Display(id: 8, vendor: 1, model: 2, serial: 3, isBuiltIn: false)
        let stranger = DDCDisplayMatch.Display(id: 9, vendor: 4, model: 5, serial: 6, isBuiltIn: false)
        let reports = session.survey([Self.display, twin, stranger], opening: 1)
        #expect(reports.map(\.id) == [7, 8, 9])
        #expect(reports.map(\.outcome) == [.indistinguishable, .indistinguishable, .noAnswer(tried: false)])
        #expect(transport.writes.isEmpty)
        let result4 = session.write(.brightness, raw: 10, to: 7)
        #expect(!result4)
        #expect(transport.writes.isEmpty)
    }

    @Test("A control is written only after it was read, within its maximum")
    func writeAfterRead() {
        let monitor = FakeMonitor()
        monitor.values[.brightness] = (10, 50)
        var (session, transport) = Self.make(monitor)
        let result5 = session.write(.brightness, raw: 20, to: 7)
        #expect(!result5)
        #expect(transport.writes.isEmpty)
        _ = session.survey([Self.display], opening: 1)
        transport.clear()
        let result6 = session.write(.brightness, raw: 80, to: 7)
        #expect(result6)
        #expect(transport.setRequests.allSatisfy { $0 == DDCPacket.setVCP(.brightness, value: 50) })
        #expect(transport.setRequests.count == DDCTiming.requestRepeats)
        #expect(transport.paused >= DDCTiming.writeRecovery)
        #expect(monitor.values[.brightness]?.current == 50)
    }

    @Test("Mute is written only as 1 or 2")
    func muteValues() {
        var (session, transport) = Self.make()
        _ = session.survey([Self.display], opening: 1)
        transport.clear()
        let result7 = session.write(.mute, raw: 5, to: 7)
        #expect(!result7)
        #expect(transport.writes.isEmpty)
        let result8 = session.write(.mute, raw: 1, to: 7)
        #expect(result8)
        #expect(transport.setRequests.first == DDCPacket.setVCP(.mute, value: 1))
    }

    @Test("A write that fails is sent once more after a new registry search")
    func writeRetry() {
        let monitor = FakeMonitor()
        var (session, transport) = Self.make(monitor)
        _ = session.survey([Self.display], opening: 1)
        monitor.failingWrites = 1
        let result9 = session.write(.brightness, raw: 40, to: 7)
        #expect(result9)
        #expect(transport.searches == 2)
        monitor.failingWrites = 10
        let result10 = session.write(.brightness, raw: 40, to: 7)
        #expect(!result10)
    }

    @Test("A read-back that gives nothing for a control read before searches the registry once")
    func readBackRetry() {
        var (session, transport) = Self.make()
        _ = session.survey([Self.display], opening: 1)
        // The channel moved: the old handle is gone, the new search finds handle 2.
        let moved = transport.monitors.removeValue(forKey: 1)
        transport.monitors[2] = moved
        transport.discovery = DDCDiscovery(framebuffers: [Self.numbers], handles: [0: 2])
        let result11 = session.readBack(.brightness, of: 7)
        #expect(result11?.current == 30)
        #expect(transport.searches == 2)
        let result12 = session.readBack(.contrast, of: 99)
        #expect(result12 == nil)
        #expect(transport.searches == 2)
    }

    @Test("A display that answered before and now does not is tried once more after a search")
    func staleChannel() {
        var (session, transport) = Self.make()
        _ = session.survey([Self.display], opening: 1)
        let moved = transport.monitors.removeValue(forKey: 1)
        transport.monitors[2] = moved
        transport.discovery = DDCDiscovery(framebuffers: [Self.numbers], handles: [0: 2])
        let reports = session.survey([Self.display], opening: 1)
        #expect(reports.first?.outcome != .noAnswer(tried: true))
        #expect(transport.searches == 2)
    }

    @Test("A new set of displays searches the registry and forgets what was read")
    func displaySetChange() {
        var (session, transport) = Self.make()
        _ = session.survey([Self.display], opening: 1)
        let other = DDCDisplayMatch.Display(id: 11, vendor: 9, model: 9, serial: 9, isBuiltIn: false)
        _ = session.survey([Self.display, other], opening: 1)
        #expect(transport.searches == 2)
        transport.discovery = DDCDiscovery(framebuffers: [], handles: [:])
        _ = session.survey([other], opening: 1)
        transport.clear()
        let result13 = session.write(.brightness, raw: 10, to: 7)
        #expect(!result13)
        #expect(transport.writes.isEmpty)
    }

    @Test("A monitor that answers only at the other address is read and written there")
    func alternateAddress() {
        let monitor = FakeMonitor()
        monitor.addresses = [.alternate]
        var (session, transport) = Self.make(monitor)
        let reports = session.survey([Self.display], opening: 1)
        guard case .answered = reports.first?.outcome else {
            Issue.record("no answer at the other address")
            return
        }
        // The standard address timed out once and was not asked again.
        #expect(transport.writes.filter { $0.address == .standard }.count == 1)
        transport.clear()
        let result14 = session.write(.brightness, raw: 10, to: 7)
        #expect(result14)
        #expect(transport.writes.allSatisfy { $0.address == .alternate })
    }

    @Test("A monitor that answers at the standard address is never asked at the other one")
    func standardOnly() {
        var (session, transport) = Self.make()
        _ = session.survey([Self.display], opening: 1)
        _ = session.read(.contrast, of: 7)
        #expect(!transport.writes.contains { $0.address == .alternate })
    }

    @Test("A silent monitor rules the other address out after one try and keeps each read short")
    func silentBound() {
        let monitor = FakeMonitor()
        monitor.answers = false
        monitor.addresses = [.standard, .alternate]
        var (session, transport) = Self.make(monitor)
        _ = session.survey([Self.display], opening: 1)
        transport.clear()
        let result15 = session.read(.brightness, of: 7)
        #expect(result15 == nil)
        #expect(!transport.writes.contains { $0.address == .alternate })
        #expect(transport.writes.count == DDCTiming.attempts * DDCTiming.requestRepeats)
        #expect(transport.paused <= DDCTiming.readBudget)
    }

    @Test("A display no call reaches is not asked for values after its capabilities")
    func unreachable() {
        let monitor = FakeMonitor()
        monitor.addresses = []
        var (session, transport) = Self.make(monitor)
        let result16 = session.survey([Self.display], opening: 1)
        #expect(result16.first?.outcome == .noAnswer(tried: true))
        #expect(transport.writes.count == DDCChipAddress.allCases.count)
    }

    @Test("A cancelled survey stops before it sends anything")
    func cancelled() async {
        let task = Task.detached { () -> (Int, Int) in
            while !Task.isCancelled {
                await Task.yield()
            }
            var (session, transport) = Self.make()
            let reports = session.survey([Self.display], opening: 1)
            return (reports.count, transport.writes.count)
        }
        task.cancel()
        let (reports, writes) = await task.value
        #expect(reports == 0)
        #expect(writes == 0)
    }
}
