//
//  LocalStatusReader.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Reads the status that a shortcut or a script asks for, as one text.
///
/// A call reads once and finishes within ``timeout``: it builds the sections, the module switches
/// and the master switch from holzBar's own state, and reads the system values, the sound input
/// and the network type only while the System readouts module is on and the tile or row of that
/// value is on. Nothing is read otherwise, nothing stays registered afterwards and the call asks
/// for no permission. A second call that comes while one runs takes the first one's result.
///
/// The text holds no name: it is made from a ``LocalStatus``, which has no free-text member. The
/// items of a section are only counted, and the sound devices only counted and sorted by kind.
/// Nothing is logged or stored.
@MainActor
enum LocalStatusReader {
    /// The longest a call waits for the system values.
    static let timeout = Duration.seconds(6)

    /// The read that is running, so a second call joins it.
    private static var running: Task<String, Never>?

    /// The status text. The caller has checked that holzBar is set up.
    static func read(appState: AppState) async -> String {
        if let running {
            return await running.value
        }
        let task = Task { @MainActor in
            let text = await build(appState)
            running = nil
            return text
        }
        running = task
        return await task.value
    }

    // MARK: Building

    private static func build(_ appState: AppState) async -> String {
        let managerOn = appState.settings.general.managesMenuBar
        let readoutsOn = appState.modules.isEnabled(ReadoutsSettings.moduleID)
        let readouts = appState.settings.readouts
        let wantsInput = readoutsOn && readouts.showsInput
        let wantsNetwork = readoutsOn && readouts.showsNetworkType

        // The sound input and the network type are read at the same time as the system values.
        async let input = wantsInput ? inputStatus() : nil
        async let network = wantsNetwork ? NetworkTypeMonitor.readOnce() : nil
        let system = readoutsOn ? await systemStatus(appState) : nil

        let status = LocalStatus(
            managerOn: managerOn,
            sections: managerOn ? sections(appState) : closedSections,
            modules: Dictionary(
                uniqueKeysWithValues: ModuleCatalog.all.map { ($0.id, appState.modules.isEnabled($0.id)) }
            ),
            system: system,
            input: await input,
            network: await network
        )
        return LocalStatusJSON.render(status)
    }

    // MARK: Sections

    /// What the text says while the manager is off; the text leaves the sections out then.
    private static let closedSections = LocalStatus.Sections(
        visible: LocalStatus.SectionState(enabled: true, isHidden: false, itemCount: 0),
        hidden: LocalStatus.SectionState(enabled: false, isHidden: true, itemCount: 0),
        alwaysHidden: LocalStatus.SectionState(enabled: false, isHidden: true, itemCount: 0)
    )

    /// The state of the three sections. Items are counted from the cache, never named, and
    /// holzBar's own control items are not counted.
    private static func sections(_ appState: AppState) -> LocalStatus.Sections {
        let cache = appState.itemManager.itemCache
        func state(_ name: MenuBarSection.Name) -> LocalStatus.SectionState {
            let section = appState.menuBarManager.section(withName: name)
            return LocalStatus.SectionState(
                enabled: section?.isEnabled ?? false,
                isHidden: section?.isHidden ?? true,
                itemCount: cache[name].filter { !$0.isControlItem }.count
            )
        }
        return LocalStatus.Sections(
            visible: state(.visible),
            hidden: state(.hidden),
            alwaysHidden: state(.alwaysHidden)
        )
    }

    // MARK: Sound input

    /// The count of the sound inputs and the kind of the current one, read once.
    private static func inputStatus() async -> LocalStatus.Input {
        let reading = await InputDevices.read()
        return LocalStatus.Input.make(devices: reading.devices, currentUID: reading.currentUID)
    }

    // MARK: System values

    /// The readings of the tiles that are on, from one consumer that is removed in every case.
    private static func systemStatus(_ appState: AppState) async -> LocalStatus.System {
        let readouts = appState.settings.readouts
        let stored = readouts.enabledTiles
        let metrics = ReadoutTilePlan.metrics(
            stored: stored,
            readsGPU: readouts.readsGPU,
            hasBattery: SystemReadoutsRuntime.hasInternalBattery,
            splitsCores: false
        )
        var input = ReadoutTileInput()
        if !metrics.isEmpty {
            let request = ReadoutRequest(
                metrics: metrics,
                intervalSeconds: readouts.tileRefreshSeconds,
                needsBaseline: ReadoutTilePlan.needsBaseline(metrics)
            )
            input = await collect(request, appState: appState)
        }
        input.showsThermalLine = readouts.showsThermalLine
        // The GPU tile exists only with both its own switch and Read GPU load on; whether the part
        // switched itself off is the monitor's flag, never a value.
        input.gpuEnabled = readouts.readsGPU && readouts.isOn(.gpu)
        input.gpuUnavailable = appState.systemMonitor.gpuIsUnavailable
        return LocalStatus.System.make(from: input, stored: stored)
    }

    /// Registers one consumer, waits for the deliveries that carry the values (two when a load or a
    /// rate needs its baseline) but not longer than ``timeout``, and removes the consumer.
    private static func collect(_ request: ReadoutRequest, appState: AppState) async -> ReadoutTileInput {
        let id = "status.\(UUID().uuidString)"
        let collector = Collector(deliveriesNeeded: request.needsBaseline ? 2 : 1)
        let timer = Task {
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            collector.finish()
        }
        let input = await withCheckedContinuation { (continuation: CheckedContinuation<ReadoutTileInput, Never>) in
            collector.continuation = continuation
            appState.systemMonitor.register(id, kind: .background, request: request) { sample in
                collector.receive(sample)
            }
        }
        timer.cancel()
        appState.systemMonitor.unregister(id)
        return input
    }
}

/// The deliveries of one status read, turned into readings the way the tiles turn them.
@MainActor
private final class Collector {
    var continuation: CheckedContinuation<ReadoutTileInput, Never>?

    private let deliveriesNeeded: Int
    private var deliveries = 0
    private var reading = ReadoutTileInput()
    private var baseline = ReadoutBaseline()

    init(deliveriesNeeded: Int) {
        self.deliveriesNeeded = deliveriesNeeded
    }

    func receive(_ sample: ReadoutSample) {
        guard continuation != nil else {
            return
        }
        reading.apply(sample, readsCores: false, baseline: &baseline, clusterLevels: [])
        deliveries += 1
        if deliveries >= deliveriesNeeded {
            finish()
        }
    }

    /// Resumes the waiting call with what has been read so far. Later calls do nothing.
    func finish() {
        continuation?.resume(returning: reading)
        continuation = nil
    }
}
