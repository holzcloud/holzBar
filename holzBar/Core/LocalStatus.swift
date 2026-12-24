//
//  LocalStatus.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// What holzBar says about itself and this Mac to a script or a shortcut on the same Mac.
///
/// The value has a closed list of fields and no free text: a flag, a count, a whole percent or
/// a case of an enum. No member holds a name, so no name of an app, a menu bar item, a profile, a
/// network or a device can reach the text, whatever the app state holds. The module identifiers
/// are the one place with strings: they are the compiled-in identifiers of ``ModuleCatalog``,
/// and anything else is dropped when the status is made and again when it is rendered.
nonisolated struct LocalStatus: Equatable, Sendable {
    /// The state of one menu bar section.
    nonisolated struct SectionState: Equatable, Sendable {
        /// Whether the section is turned on. The visible section always is.
        let enabled: Bool
        /// Whether the section's items are shown now. A section that is turned off is not shown.
        let shown: Bool
        /// How many items the section holds; 0 for a section that is turned off.
        let items: Int

        init(enabled: Bool, isHidden: Bool, itemCount: Int) {
            self.enabled = enabled
            shown = enabled && !isHidden
            items = enabled ? max(itemCount, 0) : 0
        }
    }

    /// The three sections.
    nonisolated struct Sections: Equatable, Sendable {
        let visible: SectionState
        let hidden: SectionState
        let alwaysHidden: SectionState
    }

    /// The readings of the System readouts module as whole percents and two named levels. A value
    /// that is not read, not available or outside its range is `nil`.
    nonisolated struct System: Equatable, Sendable {
        let cpu: Int?
        let gpu: Int?
        let memory: Int?
        /// The used share of the startup volume.
        let disk: Int?
        let battery: Int?
        let memoryPressure: ReadoutPressure?
        let thermal: ReadoutThermal?

        init(
            cpu: Int? = nil,
            gpu: Int? = nil,
            memory: Int? = nil,
            disk: Int? = nil,
            battery: Int? = nil,
            memoryPressure: ReadoutPressure? = nil,
            thermal: ReadoutThermal? = nil
        ) {
            func percent(_ value: Int?) -> Int? {
                value.flatMap { (0...100).contains($0) ? $0 : nil }
            }
            self.cpu = percent(cpu)
            self.gpu = percent(gpu)
            self.memory = percent(memory)
            self.disk = percent(disk)
            self.battery = percent(battery)
            self.memoryPressure = memoryPressure
            self.thermal = thermal
        }

        /// The readings the tiles that are on hold. A tile that is off, that this Mac has none of
        /// or whose value is missing gives `nil`, exactly as the tab shows an en dash for it. The
        /// thermal state comes with the CPU tile's thermal line and the memory pressure with the
        /// memory tile, as in the tab.
        static func make(from input: ReadoutTileInput, stored: [String]?) -> System {
            let contents = ReadoutTiles.contents(input, stored: stored)
            func content(_ kind: ReadoutTileKind) -> ReadoutTileContent? {
                contents.first { $0.kind == kind }
            }
            func percent(_ kind: ReadoutTileKind) -> Int? {
                guard case .percent(let value)? = content(kind)?.value else {
                    return nil
                }
                return value
            }
            var disk: Int?
            if let tile = content(.disk), tile.value != .unavailable, let used = tile.fraction {
                disk = ReadoutTiles.percent(used)
            }
            var pressure: ReadoutPressure?
            if let tile = content(.memory), tile.value != .unavailable {
                pressure = input.pressure
            }
            return System(
                cpu: percent(.cpu),
                gpu: percent(.gpu),
                memory: percent(.memory),
                disk: disk,
                battery: percent(.battery),
                memoryPressure: pressure,
                thermal: ReadoutTileChoice.isOn(ReadoutTileChoice.thermalID, stored: stored)
                    ? content(.cpu)?.spokenThermal : nil
            )
        }
    }

    /// The kind of a sound input, never its name.
    nonisolated enum InputKind: String, CaseIterable, Sendable {
        case builtIn
        case usb
        case bluetooth
        case display
        case virtual
        case other

        init(_ transport: AudioTransport) {
            switch transport {
            case .builtIn: self = .builtIn
            case .usb: self = .usb
            case .bluetooth: self = .bluetooth
            case .hdmi, .displayPort: self = .display
            case .aggregate, .virtual: self = .virtual
            case .airPlay, .other: self = .other
            }
        }
    }

    /// The sound inputs as a count and the kind of the current one.
    nonisolated struct Input: Equatable, Sendable {
        let count: Int
        let kind: InputKind?

        init(count: Int, kind: InputKind?) {
            self.count = max(count, 0)
            self.kind = kind
        }

        /// The count of the inputs the tab lists and the kind of the default input, which may be
        /// one the list leaves out. No name is read from the devices.
        static func make(devices: [AudioInputDevice], currentUID: String?) -> Input {
            let current = currentUID.flatMap { uid in devices.first { $0.uid == uid } }
            return Input(
                count: AudioInputList.rows(devices, currentUID: nil).count,
                kind: current.map { InputKind($0.transport) }
            )
        }
    }

    /// Whether the menu bar manager is on (the master switch).
    let managerOn: Bool
    /// The sections. Left out of the text while the manager is off.
    let sections: Sections
    /// Which modules are on, by their compiled-in identifier.
    let modules: [String: Bool]
    /// `nil` while the System readouts module is off.
    let system: System?
    /// `nil` while the module or its Input row is off.
    let input: Input?
    /// `nil` while the module or its Network row is off, or when no answer came in time.
    let network: NetworkType?

    /// The identifiers that belong to ``ModuleCatalog``; any other is dropped.
    init(
        managerOn: Bool,
        sections: Sections,
        modules: [String: Bool],
        system: System?,
        input: Input?,
        network: NetworkType?
    ) {
        let known = Set(ModuleCatalog.all.map(\.id))
        self.managerOn = managerOn
        self.sections = sections
        self.modules = modules.filter { known.contains($0.key) }
        self.system = system
        self.input = input
        self.network = network
    }
}

/// The text of the status: one compact JSON object with sorted keys, the same bytes for the same
/// value.
nonisolated enum LocalStatusJSON {
    /// The version of the field list. A field is added, never renamed or removed, within a version.
    static let version = 1

    /// A JSON value of the few kinds the status holds.
    private indirect enum Value {
        case null
        case bool(Bool)
        case int(Int)
        case word(String)
        case object([String: Value])

        var text: String {
            switch self {
            case .null: "null"
            case .bool(let flag): flag ? "true" : "false"
            case .int(let number): String(number)
            case .word(let word): "\"\(word)\""
            case .object(let fields):
                "{" + fields.keys.sorted().map { "\"\($0)\":\(fields[$0]?.text ?? "null")" }.joined(separator: ",") + "}"
            }
        }
    }

    /// The text of a status.
    static func render(_ status: LocalStatus) -> String {
        var fields: [String: Value] = [
            "version": .int(version),
            "manager": .object(["on": .bool(status.managerOn)]),
            "modules": modules(status.modules),
            "system": systemObject(status.system),
            "input": input(status.input),
            "network": status.network.map { .word(word($0)) } ?? .null,
        ]
        if status.managerOn {
            fields["sections"] = .object([
                "visible": section(status.sections.visible),
                "hidden": section(status.sections.hidden),
                "alwaysHidden": section(status.sections.alwaysHidden),
            ])
        }
        return Value.object(fields).text
    }

    // MARK: Parts

    private static func section(_ state: LocalStatus.SectionState) -> Value {
        .object([
            "enabled": .bool(state.enabled),
            "shown": .bool(state.shown),
            "items": .int(state.items),
        ])
    }

    /// Every identifier of the catalog and nothing else; a module the status does not name is off.
    private static func modules(_ switches: [String: Bool]) -> Value {
        var fields = [String: Value]()
        for module in ModuleCatalog.all {
            fields[module.id] = .bool(switches[module.id] ?? false)
        }
        return .object(fields)
    }

    private static func systemObject(_ system: LocalStatus.System?) -> Value {
        guard let system else {
            return .null
        }
        return .object([
            "cpu": system.cpu.map(Value.int) ?? .null,
            "gpu": system.gpu.map(Value.int) ?? .null,
            "memory": system.memory.map(Value.int) ?? .null,
            "disk": system.disk.map(Value.int) ?? .null,
            "battery": system.battery.map(Value.int) ?? .null,
            "memoryPressure": system.memoryPressure.map { .word(word($0)) } ?? .null,
            "thermal": system.thermal.map { .word(word($0)) } ?? .null,
        ])
    }

    private static func input(_ input: LocalStatus.Input?) -> Value {
        guard let input else {
            return .null
        }
        return .object([
            "count": .int(input.count),
            "kind": input.kind.map { .word($0.rawValue) } ?? .null,
        ])
    }

    // MARK: Words

    /// The words of the closed sets. A raw value of another type never reaches the text.
    private static func word(_ type: NetworkType) -> String {
        switch type {
        case .wifi: "wifi"
        case .ethernet: "ethernet"
        case .other: "other"
        case .offline: "offline"
        }
    }

    private static func word(_ pressure: ReadoutPressure) -> String {
        switch pressure {
        case .normal: "normal"
        case .warning: "warning"
        case .critical: "critical"
        }
    }

    private static func word(_ thermal: ReadoutThermal) -> String {
        switch thermal {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        }
    }
}
