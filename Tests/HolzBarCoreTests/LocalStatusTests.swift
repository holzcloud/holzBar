// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("LocalStatus")
struct LocalStatusTests {
    // MARK: Fixtures

    private static let shownSection = LocalStatus.SectionState(enabled: true, isHidden: false, itemCount: 4)
    private static let hiddenSection = LocalStatus.SectionState(enabled: true, isHidden: true, itemCount: 7)
    private static let offSection = LocalStatus.SectionState(enabled: false, isHidden: true, itemCount: 9)

    private static let sections = LocalStatus.Sections(
        visible: shownSection,
        hidden: hiddenSection,
        alwaysHidden: offSection
    )

    private static let system = LocalStatus.System(
        cpu: 42,
        gpu: 7,
        memory: 50,
        disk: 75,
        battery: 64,
        memoryPressure: .warning,
        thermal: .fair
    )

    /// A status with every optional part present.
    private static func full(managerOn: Bool = true) -> LocalStatus {
        LocalStatus(
            managerOn: managerOn,
            sections: sections,
            modules: ["notch-hub": true, "timers": false],
            system: system,
            input: LocalStatus.Input(count: 2, kind: .usb),
            network: .wifi
        )
    }

    private static func object(_ text: String) throws -> [String: Any] {
        let value = try JSONSerialization.jsonObject(with: Data(text.utf8))
        return try #require(value as? [String: Any])
    }

    // MARK: The text

    @Test("The text is compact, has sorted keys and is the same for the same value")
    func compactAndSorted() {
        let text = LocalStatusJSON.render(Self.full())
        #expect(text == LocalStatusJSON.render(Self.full()))
        #expect(!text.contains(" "))
        #expect(!text.contains("\n"))
        let order = ["\"input\":", "\"manager\":", "\"modules\":", "\"network\":", "\"sections\":", "\"system\":", "\"version\":"]
        let positions = order.compactMap { text.range(of: $0)?.lowerBound }
        #expect(positions.count == order.count)
        #expect(positions == positions.sorted())
    }

    @Test("Every field of the closed list is there, and the version is 1")
    func closedFields() throws {
        let object = try Self.object(LocalStatusJSON.render(Self.full()))
        #expect(Set(object.keys) == ["version", "manager", "sections", "modules", "system", "input", "network"])
        #expect(object["version"] as? Int == 1)
        #expect((object["manager"] as? [String: Any])?["on"] as? Bool == true)
        let sections = try #require(object["sections"] as? [String: Any])
        #expect(Set(sections.keys) == ["visible", "hidden", "alwaysHidden"])
        let visible = try #require(sections["visible"] as? [String: Any])
        #expect(Set(visible.keys) == ["enabled", "shown", "items"])
        #expect(visible["enabled"] as? Bool == true)
        #expect(visible["shown"] as? Bool == true)
        #expect(visible["items"] as? Int == 4)
        let system = try #require(object["system"] as? [String: Any])
        #expect(Set(system.keys) == ["cpu", "gpu", "memory", "disk", "battery", "memoryPressure", "thermal"])
        #expect(system["cpu"] as? Int == 42)
        #expect(system["memoryPressure"] as? String == "warning")
        #expect(system["thermal"] as? String == "fair")
        let input = try #require(object["input"] as? [String: Any])
        #expect(Set(input.keys) == ["count", "kind"])
        #expect(input["count"] as? Int == 2)
        #expect(input["kind"] as? String == "usb")
        #expect(object["network"] as? String == "wifi")
    }

    @Test("While the manager is off the text says so and holds no sections")
    func managerOffLeavesSectionsOut() throws {
        let object = try Self.object(LocalStatusJSON.render(Self.full(managerOn: false)))
        #expect((object["manager"] as? [String: Any])?["on"] as? Bool == false)
        #expect(object["sections"] == nil)
        // The other parts do not depend on the switch.
        #expect(object["modules"] != nil)
        #expect(object["system"] is [String: Any])
        #expect(object["input"] is [String: Any])
        #expect(object["network"] as? String == "wifi")
    }

    @Test("A part that is off is null, and the keys are still there")
    func offPartsAreNull() throws {
        let status = LocalStatus(
            managerOn: true,
            sections: Self.sections,
            modules: [:],
            system: nil,
            input: nil,
            network: nil
        )
        let object = try Self.object(LocalStatusJSON.render(status))
        #expect(object["system"] is NSNull)
        #expect(object["input"] is NSNull)
        #expect(object["network"] is NSNull)
    }

    // MARK: Sections

    @Test("A section that is off is not shown and counts no item; a negative count is none")
    func sectionRules() {
        let off = LocalStatus.SectionState(enabled: false, isHidden: false, itemCount: 12)
        #expect(!off.shown)
        #expect(off.items == 0)
        let hidden = LocalStatus.SectionState(enabled: true, isHidden: true, itemCount: 3)
        #expect(!hidden.shown)
        #expect(hidden.items == 3)
        let shown = LocalStatus.SectionState(enabled: true, isHidden: false, itemCount: -5)
        #expect(shown.shown)
        #expect(shown.items == 0)
    }

    // MARK: Modules

    @Test("The text lists every module of the catalog and nothing else")
    func modulesAreTheCatalog() throws {
        let status = LocalStatus(
            managerOn: true,
            sections: Self.sections,
            modules: ["notch-hub": true, "com.apple.Safari": true, "Work profile": true],
            system: nil,
            input: nil,
            network: nil
        )
        #expect(Set(status.modules.keys) == ["notch-hub"])
        let object = try Self.object(LocalStatusJSON.render(status))
        let modules = try #require(object["modules"] as? [String: Any])
        #expect(Set(modules.keys) == Set(ModuleCatalog.all.map(\.id)))
        #expect(modules["notch-hub"] as? Bool == true)
        #expect(modules["timers"] as? Bool == false)
    }

    // MARK: System values

    @Test("A value outside 0 to 100 is null")
    func outOfRangeIsNull() {
        let system = LocalStatus.System(cpu: -1, gpu: 101, memory: 100, disk: 0, battery: nil)
        #expect(system.cpu == nil)
        #expect(system.gpu == nil)
        #expect(system.memory == 100)
        #expect(system.disk == 0)
        #expect(system.battery == nil)
    }

    @Test("The values are those of the tiles that are on, and only those")
    func systemFromTiles() {
        var input = ReadoutTileInput()
        input.cpuLoad = 0.42
        input.thermal = .fair
        input.gpuEnabled = true
        input.gpuPercent = 7
        input.memory = MemoryUse(used: 8, total: 16)
        input.pressure = .warning
        input.diskSpace = DiskSpace(available: 250, total: 1000, quickAvailable: nil)
        input.hasBattery = true
        input.power = PowerReading(percent: 64, state: .onBattery, timeToEmpty: nil, timeToFull: nil, adapterWatts: nil)
        let all = LocalStatus.System.make(from: input, stored: nil)
        #expect(all == Self.system)

        // A tile that is off gives nothing, and its pressure and thermal state with it.
        let some = LocalStatus.System.make(from: input, stored: ["cpu", "disk"])
        #expect(some.cpu == 42)
        #expect(some.disk == 75)
        #expect(some.memory == nil)
        #expect(some.memoryPressure == nil)
        #expect(some.battery == nil)
        #expect(some.gpu == nil)
        #expect(some.thermal == nil)

        // With the thermal line off the state is not read.
        let noThermal = LocalStatus.System.make(from: input, stored: ["cpu", "memory"])
        #expect(noThermal.thermal == nil)
        #expect(noThermal.memoryPressure == .warning)

        // Nothing stored and nothing read: every value is null.
        let empty = LocalStatus.System.make(from: ReadoutTileInput(), stored: nil)
        #expect(empty == LocalStatus.System())
    }

    @Test("The GPU is null unless its part reported a value")
    func gpuNeedsAReport() {
        var input = ReadoutTileInput()
        input.gpuEnabled = true
        #expect(LocalStatus.System.make(from: input, stored: nil).gpu == nil)
        input.gpuUnavailable = true
        input.gpuPercent = 50
        #expect(LocalStatus.System.make(from: input, stored: nil).gpu == nil)
        input.gpuEnabled = false
        input.gpuUnavailable = false
        #expect(LocalStatus.System.make(from: input, stored: nil).gpu == nil)
    }

    @Test("A status call leaves the GPU unread, so even a known load is reported as null")
    func statusLeavesGPUUnread() {
        var input = ReadoutTileInput()
        input.cpuLoad = 0.42
        input.gpuEnabled = false
        input.gpuPercent = 50
        let system = LocalStatus.System.make(from: input, stored: nil)
        #expect(system.gpu == nil)
        #expect(system.cpu == 42)
    }

    // MARK: Sound input

    @Test("The input is a count and the kind of the current device, never a name")
    func inputKindAndCount() {
        func device(_ uid: String, _ name: String, _ transport: AudioTransport, channels: Int = 1, hidden: Bool = false)
            -> AudioInputDevice {
            AudioInputDevice(uid: uid, name: name, inputChannels: channels, isHidden: hidden, transport: transport)
        }
        let devices = [
            device("a", "Anna's AirPods", .bluetooth),
            device("b", "MacBook Microphone", .builtIn),
            device("c", "Loopback", .virtual),
            device("d", "Speakers", .builtIn, channels: 0),
            device("e", "Hidden", .usb, hidden: true),
        ]
        let input = LocalStatus.Input.make(devices: devices, currentUID: "a")
        #expect(input == LocalStatus.Input(count: 2, kind: .bluetooth))
        // The default may be a device the list leaves out; its kind still counts.
        #expect(LocalStatus.Input.make(devices: devices, currentUID: "c").kind == .virtual)
        // No current device, or one that is not there, has no kind.
        #expect(LocalStatus.Input.make(devices: devices, currentUID: nil).kind == nil)
        #expect(LocalStatus.Input.make(devices: devices, currentUID: "zz").kind == nil)
        #expect(LocalStatus.Input.make(devices: [], currentUID: nil) == LocalStatus.Input(count: 0, kind: nil))
    }

    @Test("Every transport has a kind, and the display transports are one")
    func transportKinds() {
        #expect(LocalStatus.InputKind(.builtIn) == .builtIn)
        #expect(LocalStatus.InputKind(.usb) == .usb)
        #expect(LocalStatus.InputKind(.bluetooth) == .bluetooth)
        #expect(LocalStatus.InputKind(.hdmi) == .display)
        #expect(LocalStatus.InputKind(.displayPort) == .display)
        #expect(LocalStatus.InputKind(.aggregate) == .virtual)
        #expect(LocalStatus.InputKind(.virtual) == .virtual)
        #expect(LocalStatus.InputKind(.airPlay) == .other)
        #expect(LocalStatus.InputKind(.other) == .other)
    }

    // MARK: No names

    private static let closedWords: Set<String> = {
        var words: Set<String> = ["wifi", "ethernet", "other", "offline"]
        words.formUnion(ReadoutPressure.allCases.map { "\($0)" })
        words.formUnion(ReadoutThermal.allCases.map { "\($0)" })
        words.formUnion(LocalStatus.InputKind.allCases.map(\.rawValue))
        return words
    }()

    private static let closedKeys: Set<String> = {
        var keys: Set<String> = ["version", "manager", "on", "sections", "visible", "hidden", "alwaysHidden"]
        keys.formUnion(["enabled", "shown", "items", "modules", "system", "input", "network", "count", "kind"])
        keys.formUnion(["cpu", "gpu", "memory", "disk", "battery", "memoryPressure", "thermal"])
        keys.formUnion(ModuleCatalog.all.map(\.id))
        return keys
    }()

    /// Every key and every string below a value, with the path's depth not mattering.
    private static func keysAndWords(_ value: Any, keys: inout Set<String>, words: inout Set<String>) {
        if let object = value as? [String: Any] {
            for (key, inner) in object {
                keys.insert(key)
                keysAndWords(inner, keys: &keys, words: &words)
            }
        } else if let word = value as? String {
            words.insert(word)
        }
    }

    @Test("Names fed into every input never reach the text")
    func noNameCanAppear() throws {
        let names = ["Work profile", "HomeNet-5G", "Anna's AirPods", "Safari", "com.apple.Safari", "Rule: night"]
        let devices = names.enumerated().map { index, name in
            AudioInputDevice(uid: "device-\(index)", name: name, inputChannels: 1, isHidden: false, transport: .bluetooth)
        }
        let status = LocalStatus(
            managerOn: true,
            sections: Self.sections,
            modules: Dictionary(uniqueKeysWithValues: names.map { ($0, true) }),
            system: Self.system,
            input: LocalStatus.Input.make(devices: devices, currentUID: "device-2"),
            network: .wifi
        )
        let text = LocalStatusJSON.render(status)
        for name in names {
            #expect(!text.contains(name))
        }
        let object = try Self.object(text)
        var keys = Set<String>()
        var words = Set<String>()
        Self.keysAndWords(object, keys: &keys, words: &words)
        #expect(keys.isSubset(of: Self.closedKeys))
        #expect(words.isSubset(of: Self.closedWords))
        #expect(!words.isEmpty)
    }

    @Test("The status type has no free-text member")
    func noFreeTextMember() {
        // Every optional part is present, so every member type is looked at. The modules map is
        // the one member with strings; its keys are checked against the catalog above.
        let status = Self.full()
        let members = Mirror(reflecting: status).children.filter { $0.label != "modules" }
        #expect(members.count == 5)
        for member in members {
            #expect(!Self.holdsText(member.value), "member \(member.label ?? "?") holds text")
        }
    }

    /// Whether a value, or anything inside it, is a string or a type that names one.
    private static func holdsText(_ value: Any) -> Bool {
        if value is String || value is Substring || value is Character {
            return true
        }
        if "\(type(of: value))".contains("String") {
            return true
        }
        return Mirror(reflecting: value).children.contains { holdsText($0.value) }
    }
}
