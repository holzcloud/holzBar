//
//  SystemReadoutsRuntime.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreLocation
import Foundation
import Observation
import SwiftUI

/// What the Wi-Fi scan area of the tab shows.
enum WiFiScanState: Equatable {
    /// No scan was asked for since the hub opened.
    case idle
    /// A scan is running.
    case scanning
    /// The networks the last scan found, strongest first; empty when it found none.
    case rows([WiFiScanRow])
    /// Location Services does not allow it, so nothing was listed.
    case needsPermission
    /// There is no Wi-Fi interface, or the scan failed.
    case unavailable
}

/// The running part of the System readouts module of the Notch hub: the readout tiles and, under
/// them, the status rows (the sound input and the network type) and, when its switch is on, the
/// Wi-Fi scan.
///
/// The hub creates it only while the hub and the module are both on and calls ``shutDown()`` when
/// either goes off. It is a consumer of the shared ``SystemMonitor`` and nothing more: it measures
/// nothing itself. While the hub is open and the Mac is in use it registers one visible consumer,
/// "tiles"; it unregisters when the hub closes, when it shuts down, and when the Mac sleeps, its
/// screens sleep, it locks or the session switches with the hub still open (``ReadoutVisibility``).
/// After the Mac wakes or unlocks it registers again, after the settle delay,
/// only if the hub is still open. With the hub closed nothing of the module is measured.
///
/// The tiles show the readings as plain values through the rules of ``ReadoutTiles``; a missing,
/// stuck or impossible value shows an en dash. Readings stay in memory and are never
/// logged or stored. The status rows are not tiles and read nothing through the monitor: each runs a
/// listener or path monitor of its own, started and stopped by ``updateStatusSources()`` so that it
/// exists only while the hub is open and the Mac is in use, and a device name leaves memory when it
/// stops. The curve tiles (CPU, GPU, memory and network) also keep the last two minutes
/// of their value in a ``ReadoutHistory``, filled only by the deliveries of the open hub and kept
/// while the runtime lives, so a hub opened again within two minutes still has its earlier points.
///
/// The Wi-Fi scan runs only when the Scan button calls ``startWiFiScan()``: never on a timer, one
/// at a time and not twice within a few seconds. Its list lives in this object's memory alone and
/// is cleared when the hub closes, the Mac rests, the module goes off or the switch goes off.
@MainActor
@Observable
final class SystemReadoutsRuntime: HubModuleRuntime {
    /// The identifier of the module in ``ModuleCatalog``.
    static let identifier = ReadoutsSettings.moduleID

    /// The id of the tiles' consumer in the shared monitor.
    private static let consumerID = "tiles"

    let moduleID = SystemReadoutsRuntime.identifier
    let tint = HubTint.accent
    let offersTab = true

    /// The latest readings as the tile rules take them. Changing it redraws the tiles.
    private var reading = ReadoutTileInput()

    /// The last two minutes of the curve tiles. Changing it redraws the curves, which move left
    /// with every delivery.
    private var histories = Histories()

    @ObservationIgnored private weak var appState: AppState?
    /// The earlier readings, from which the loads and rates are made.
    @ObservationIgnored private var baseline = ReadoutBaseline()
    @ObservationIgnored private var visibility = ReadoutVisibility()
    /// What the registered consumer asks for, or `nil` while it is not registered.
    @ObservationIgnored private var registeredRequest: ReadoutRequest?
    /// The one-shot wait for the settle delay after the Mac wakes or unlocks.
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var pauseLoop: ObservationLoop?
    @ObservationIgnored private var choiceLoop: ObservationLoop?

    /// What the settings decide about the request: which tiles and how often.
    private struct Choice: Equatable {
        var tiles: [String]?
        var refreshSeconds: Int
        var readsGPU: Bool
        var showsInput: Bool
        var showsNetworkType: Bool
        var scansWiFi: Bool
    }

    /// The sound inputs the system reports, as rows. Empty while the input source is not running.
    private(set) var inputRows: [AudioInputRow] = []

    /// The name of the default input, or `nil` while it is unknown or the source is not running.
    private(set) var inputName: String?

    /// A switch of the default input that was asked for and is not read back yet.
    private(set) var inputSwitch: AudioOutputSwitch?

    /// The kind of the network, or `nil` until the first update and while the source is not running.
    private(set) var networkType: NetworkType?

    /// What the Wi-Fi scan area shows. Names of networks live here and nowhere else.
    private(set) var wifiScan = WiFiScanState.idle

    @ObservationIgnored private var scanGate = WiFiScanGate()
    /// Counts the scans and the clearings, so the result of a scan that was overtaken is dropped.
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    @ObservationIgnored private let inputListener = InputDevices.Listener()
    @ObservationIgnored private let networkMonitor = NetworkTypeMonitor()
    /// Counts the reads of the input devices, so a read that was overtaken is not applied.
    @ObservationIgnored private var inputReadGeneration = 0
    /// The wait for the read-back of a switch of the input.
    @ObservationIgnored private var inputSwitchTask: Task<Void, Never>?

    /// The histories of the tiles that draw a curve; the disk and battery tiles have none.
    private struct Histories {
        var cpu = ReadoutHistory()
        var gpu = ReadoutHistory()
        var memory = ReadoutHistory()
        var download = ReadoutHistory()
        var upload = ReadoutHistory()
    }

    /// Whether this Mac has an internal battery, asked once.
    private static let hasInternalBattery = PowerSources.internalBattery() != nil

    /// The shortest height of the network curve's scale: 10 kB/s, so a trickle stays a trickle.
    private static let networkScale = ReadoutHistoryScale.rate(floor: 10_000)

    /// Follows the hub and the Mac's rest. Registers at once when the hub is open already (the hub
    /// creates the runtime after it opens, so the first open would be missed otherwise).
    init(appState: AppState) {
        self.appState = appState
        apply(.paused(appState.systemActivityMonitor.isPaused))
        apply(.shown(appState.notchHub.isOpen))
        pauseLoop = ObservationLoop.observe({ [weak appState] in
            appState?.systemActivityMonitor.isPaused ?? false
        }, onChange: { [weak self] isPaused in
            self?.apply(.paused(isPaused))
        })
        choiceLoop = ObservationLoop.observe({ [weak appState] in
            let readouts = appState?.settings.readouts
            return Choice(
                tiles: readouts?.enabledTiles,
                refreshSeconds: readouts?.tileRefreshSeconds ?? ReadoutTileRefresh.defaultSeconds,
                readsGPU: readouts?.readsGPU ?? false,
                showsInput: readouts?.showsInput ?? false,
                showsNetworkType: readouts?.showsNetworkType ?? false,
                scansWiFi: readouts?.scansWiFi ?? false
            )
        }, onChange: { [weak self] _ in
            self?.choiceDidChange()
        })
    }

    // MARK: Hub interface

    var tiles: [HubTile] {
        guard let readouts = appState?.settings.readouts else {
            return []
        }
        var current = reading
        current.showsThermalLine = readouts.showsThermalLine
        // The GPU tile exists only with both its own switch and Read GPU load on; whether
        // the part switched itself off is the monitor's flag, never a value.
        current.gpuEnabled = readouts.readsGPU && readouts.isOn(.gpu)
        current.gpuUnavailable = appState?.systemMonitor.gpuIsUnavailable ?? false
        let locale = Locale.autoupdatingCurrent
        let now = ContinuousClock.now
        // The curves judge gaps by the interval the monitor really reads at, which Low Power Mode
        // doubles.
        let refreshSeconds = ReadoutSchedule.effectiveSeconds(
            forInterval: readouts.tileRefreshSeconds,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        return ReadoutTiles.contents(current, stored: readouts.enabledTiles).map {
            let drawn = curve(of: $0.kind, now: now, refreshSeconds: refreshSeconds)
            return ReadoutTileBuilder.tile(
                for: $0,
                input: current,
                rateUnit: readouts.rateUnit,
                locale: locale,
                history: drawn?.history,
                summary: drawn?.summary
            )
        }
    }

    /// The mini curve of a tile and what the last two minutes did, or `nil` for a tile without a
    /// curve. CPU, GPU and memory share a fixed scale from 0 to 100 percent; the network's
    /// download and upload share one scale from 0 to the window's peak.
    private func curve(
        of kind: ReadoutTileKind,
        now: ContinuousClock.Instant,
        refreshSeconds: Int
    ) -> (history: HubTileHistory, summary: ReadoutHistorySummary?)? {
        switch kind {
        case .cpu:
            return fraction(histories.cpu, now: now, refreshSeconds: refreshSeconds)
        case .gpu:
            return fraction(histories.gpu, now: now, refreshSeconds: refreshSeconds)
        case .memory:
            return fraction(histories.memory, now: now, refreshSeconds: refreshSeconds)
        case .network:
            let top = ReadoutHistory.top(
                of: [histories.download, histories.upload],
                scale: Self.networkScale,
                now: now
            )
            let history = HubTileHistory(
                primary: histories.download.segments(now: now, refreshSeconds: refreshSeconds, top: top),
                secondary: histories.upload.segments(now: now, refreshSeconds: refreshSeconds, top: top)
            )
            return (history, histories.download.summary(now: now, top: top))
        case .disk, .battery:
            return nil
        }
    }

    private func fraction(
        _ history: ReadoutHistory,
        now: ContinuousClock.Instant,
        refreshSeconds: Int
    ) -> (history: HubTileHistory, summary: ReadoutHistorySummary?) {
        (
            HubTileHistory(primary: history.segments(now: now, refreshSeconds: refreshSeconds, top: 1)),
            history.summary(now: now, top: 1)
        )
    }

    var preferredContentHeight: Double? {
        let count = tiles.count
        let rows = statusRowCount
        guard count > 0 || rows > 0 else {
            return nil
        }
        guard rows > 0 else {
            return NotchHubGeometry.contentHeight(overviewTileCount: count)
        }
        // The status rows sit under the tiles; what does not fit scrolls.
        let tilesHeight = count > 0 ? NotchHubGeometry.contentHeight(overviewTileCount: count) : 0
        let rowsHeight = Double(rows) * (ReadoutStatusRowsView.cardHeight + ReadoutStatusRowsView.gap)
        return NotchHubGeometry.contentHeight(overviewTileCount: nil, preferred: tilesHeight + rowsHeight)
    }

    func makeBody(host: any HubHost) -> AnyView {
        AnyView(SystemReadoutsBody(runtime: self, host: host))
    }

    func hubVisibilityDidChange(isOpen: Bool) {
        apply(.shown(isOpen))
    }

    func shutDown() {
        pauseLoop?.cancel()
        pauseLoop = nil
        choiceLoop?.cancel()
        choiceLoop = nil
        settleTask?.cancel()
        settleTask = nil
        unregister()
        stopInput()
        stopNetworkType()
        clearWiFiScan()
        histories = Histories()
    }

    /// Whether the user switched at least one tile on.
    fileprivate var hasChosenTiles: Bool {
        guard let readouts = appState?.settings.readouts else {
            return false
        }
        return ReadoutTileKind.allCases.contains { kind in
            // The GPU tile exists only while Read GPU load is on.
            (kind != .gpu || readouts.readsGPU) && readouts.isOn(kind)
        }
    }

    /// How many status rows the settings switched on, the scan's header and its list included.
    private var statusRowCount: Int {
        var count = (showsInputRow ? 1 : 0) + (showsNetworkTypeRow ? 1 : 0)
        if showsWiFiScan {
            count += 1
            if case .rows(let rows) = wifiScan {
                // A network is a line of 32 pt, a card with its gap 40 pt.
                count += (rows.count * 4 + 4) / 5
            } else if wifiScan != .idle {
                count += 1
            }
        }
        return count
    }

    /// Whether the user switched at least one status row on.
    fileprivate var hasChosenRows: Bool {
        showsInputRow || showsNetworkTypeRow || showsWiFiScan
    }

    /// Whether the Wi-Fi scan switch is on.
    var showsWiFiScan: Bool {
        appState?.settings.readouts.scansWiFi ?? false
    }

    /// Whether the input row is on.
    var showsInputRow: Bool {
        appState?.settings.readouts.showsInput ?? false
    }

    /// Whether the network type row is on.
    var showsNetworkTypeRow: Bool {
        appState?.settings.readouts.showsNetworkType ?? false
    }

    // MARK: Visibility

    /// Feeds an event to the visibility rule and does what it says.
    private func apply(_ event: ReadoutVisibility.Event) {
        defer {
            updateStatusSources()
        }
        switch visibility.handle(event, at: .now) {
        case .keep:
            break
        case .register:
            settleTask?.cancel()
            settleTask = nil
            register()
        case .unregister:
            settleTask?.cancel()
            settleTask = nil
            unregister()
        case .waitUntil(let instant):
            settleTask?.cancel()
            settleTask = Task { [weak self] in
                do {
                    try await Task.sleep(until: instant, clock: ContinuousClock())
                } catch {
                    return
                }
                self?.apply(.settleElapsed)
            }
        }
    }

    /// A tile switch or the refresh changed: while registered, ask the monitor again.
    private func choiceDidChange() {
        updateStatusSources()
        guard visibility.isVisible else {
            return
        }
        register()
    }

    // MARK: Status rows

    /// Starts the status sources the choices ask for while the hub is visible and stops the others.
    /// Each source follows the visibility and the choices, not the tiles: a choice with no tile
    /// that reads leaves them running.
    private func updateStatusSources() {
        let wanted = ReadoutStatusPlan.sources(
            isVisible: visibility.isVisible,
            showsInput: showsInputRow,
            showsNetworkType: showsNetworkTypeRow
        )
        if wanted.contains(.input) {
            startInput()
        } else {
            stopInput()
        }
        if wanted.contains(.networkType) {
            startNetworkType()
        } else {
            stopNetworkType()
        }
        if !(visibility.isVisible && showsWiFiScan) {
            clearWiFiScan()
        }
    }

    // MARK: Wi-Fi scan

    /// Runs one scan for the networks nearby. Only the Scan button calls it. It does nothing
    /// unless the switch is on and the hub is open, while a scan runs, or within the gap after
    /// the last start. Without Location Services it shows the permission line and scans nothing.
    func startWiFiScan() {
        guard showsWiFiScan, visibility.isVisible, let monitor = appState?.automation.wifiMonitor else {
            return
        }
        guard scanGate.begin(now: ProcessInfo.processInfo.systemUptime) else {
            return
        }
        monitor.refreshAuthorization()
        guard WiFiScanAccess.from(rawStatus: monitor.authorization.rawValue) == .allowed else {
            wifiScan = .needsPermission
            scanGate.finish()
            return
        }
        wifiScan = .scanning
        scanGeneration += 1
        let generation = scanGeneration
        scanTask = Task { [weak self] in
            let outcome = await WiFiScanner.scan()
            guard let self, self.scanGeneration == generation else {
                return
            }
            self.scanTask = nil
            self.scanGate.finish()
            switch outcome {
            case .networks(let entries):
                self.wifiScan = .rows(WiFiScanList.rows(entries))
            case .unavailable:
                self.wifiScan = .unavailable
            }
        }
    }

    /// Forgets the list and any scan under way, and lets the next scan start at once, so the names
    /// leave memory with the open hub.
    private func clearWiFiScan() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration += 1
        scanGate.reset()
        if wifiScan != .idle {
            wifiScan = .idle
        }
    }

    /// Starts the ``NetworkTypeMonitor``. Does nothing while it runs.
    private func startNetworkType() {
        networkMonitor.start { [weak self] type in
            self?.networkType = type
        }
    }

    /// Stops the ``NetworkTypeMonitor`` and forgets the kind, so the row shows a dash until the next update.
    private func stopNetworkType() {
        networkMonitor.stop()
        if networkType != nil {
            networkType = nil
        }
    }

    /// Adds the listener of the input devices and reads once at once. Does nothing while running.
    private func startInput() {
        guard !inputListener.isRunning else {
            return
        }
        inputListener.start { [weak self] in
            self?.refreshInput()
        }
        refreshInput()
    }

    /// Removes the listener and empties the rows, so the names leave memory with the open hub.
    private func stopInput() {
        inputListener.stop()
        inputReadGeneration += 1
        clearInputSwitch()
        if !inputRows.isEmpty {
            inputRows = []
        }
        if inputName != nil {
            inputName = nil
        }
    }

    /// Reads the devices and the default away from the main actor and shows them unless a newer
    /// read, or the source stopping, overtook this one.
    private func refreshInput() {
        inputReadGeneration += 1
        let generation = inputReadGeneration
        Task { [weak self] in
            let reading = await InputDevices.read()
            guard let self, self.inputReadGeneration == generation, self.inputListener.isRunning else {
                return
            }
            self.showInput(reading)
        }
    }

    /// Builds the rows and the name from what the system reports and ends a switch the read-back
    /// has settled, either way (``AudioOutputSwitch``): the check is always on the default the
    /// system reports.
    private func showInput(_ reading: InputDevices.Reading) {
        let rows = AudioInputList.rows(reading.devices, currentUID: reading.currentUID)
        if rows != inputRows {
            inputRows = rows
        }
        let name = AudioInputList.currentName(reading.devices, currentUID: reading.currentUID)
        if name != inputName {
            inputName = name
        }
        if let inputSwitch, inputSwitch.state(currentUID: reading.currentUID, now: .now) != .pending {
            clearInputSwitch()
        }
    }

    /// Asks the system to make the device with this UID the default input (never the output). The
    /// row shows a spinner until the default read back equals it, at most
    /// ``AudioOutputList/switchTimeout``; when the system refuses, or the default changes by
    /// itself, the check stays on, or returns to, the default the system reports and nothing is
    /// said. holzBar stores no choice of its own.
    func selectInput(uid: String) {
        guard inputListener.isRunning, uid != InputDevices.defaultInputUID() else {
            return
        }
        inputSwitch = AudioOutputSwitch(targetUID: uid, startedAt: .now)
        guard InputDevices.setDefaultInput(uid: uid) else {
            clearInputSwitch()
            return
        }
        inputSwitchTask?.cancel()
        inputSwitchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(AudioOutputList.switchTimeout))
            guard !Task.isCancelled, let self else {
                return
            }
            self.inputSwitchTask = nil
            self.clearInputSwitch()
            self.refreshInput()
        }
        refreshInput()
    }

    private func clearInputSwitch() {
        inputSwitchTask?.cancel()
        inputSwitchTask = nil
        if inputSwitch != nil {
            inputSwitch = nil
        }
    }

    // MARK: Monitor

    /// What the switched-on tiles need. Empty when no tile that reads is on.
    private func request() -> ReadoutRequest? {
        guard let readouts = appState?.settings.readouts else {
            return nil
        }
        var metrics = Set<ReadoutMetric>()
        if readouts.isOn(.cpu) {
            // The cluster line needs the load of every core, and the total is the sum of the
            // cores, so a chip with clusters reads the cores alone; a chip without clusters has
            // no such line and reads the total.
            metrics.insert(SystemSamplers.clusterLevels.count >= 2 ? .cpuCores : .cpu)
            if readouts.showsThermalLine {
                metrics.insert(.thermal)
            }
        }
        // The GPU is read only with its tile and the private-interface switch both on.
        if readouts.readsGPU, readouts.isOn(.gpu) {
            metrics.insert(.gpu)
        }
        if readouts.isOn(.memory) {
            metrics.formUnion([.memory, .swap, .memoryPressure])
        }
        if readouts.isOn(.network) {
            metrics.insert(.network)
        }
        if readouts.isOn(.disk) {
            metrics.insert(.diskSpace)
        }
        // A Mac without a battery never draws the tile, so it never follows power events either.
        if readouts.isOn(.battery), Self.hasInternalBattery {
            metrics.insert(.power)
        }
        guard !metrics.isEmpty else {
            return nil
        }
        // A load and a rate are the difference of two readings.
        let needsBaseline = !metrics.isDisjoint(with: [.cpu, .cpuCores, .network])
        return ReadoutRequest(
            metrics: metrics,
            intervalSeconds: readouts.tileRefreshSeconds,
            needsBaseline: needsBaseline
        )
    }

    /// Registers the consumer with what the tiles need now, or removes it when no tile needs a
    /// reading. A request that did not change leaves the consumer as it is.
    private func register() {
        guard let appState else {
            return
        }
        guard let request = request() else {
            unregister()
            return
        }
        guard request != registeredRequest else {
            return
        }
        registeredRequest = request
        resetReadings()
        appState.systemMonitor.register(Self.consumerID, kind: .visible, request: request) { [weak self] sample in
            self?.receive(sample)
        }
    }

    /// Removes the consumer and forgets the readings, so the next opening starts from a baseline
    /// and shows an en dash until it has a value.
    private func unregister() {
        appState?.systemMonitor.unregister(Self.consumerID)
        registeredRequest = nil
        resetReadings()
    }

    /// Forgets the readings and the baseline. Whether this Mac has a battery stays known, so the
    /// tiles do not move when the hub opens again.
    private func resetReadings() {
        baseline.reset()
        reading = ReadoutTileInput(hasBattery: reading.hasBattery)
    }

    /// The used share of the memory from 0 to 1, or `nil` for a figure the tile calls impossible.
    private static func usedShare(_ memory: MemoryUse) -> Double? {
        guard memory.total > 0, memory.used <= memory.total else {
            return nil
        }
        return Double(memory.used) / Double(memory.total)
    }

    private func receive(_ sample: ReadoutSample) {
        guard registeredRequest != nil else {
            return
        }
        var next = reading
        let now = ContinuousClock.now
        var nextHistories = histories
        if registeredRequest?.metrics.contains(.cpuCores) == true {
            if sample.read.contains(.cpuCores) {
                // The load of each cluster between this reading and the one before it; none while
                // the levels do not partition the cores, so the tile shows the total only. The
                // total is the sum of the cores.
                let pair = baseline.coreTicks(sample.cpuCoreTicks)
                next.clusters = pair.flatMap {
                    CPUClusters.loads(levels: SystemSamplers.clusterLevels, previous: $0.previous, current: $0.current)
                } ?? []
                next.cpuLoad = pair.flatMap { CPUClusters.totalLoad(previous: $0.previous, current: $0.current) }
                nextHistories.cpu.append(next.cpuLoad, at: now)
            }
        } else if sample.read.contains(.cpu) {
            next.cpuLoad = baseline.cpuLoad(sample.cpuTicks)
            nextHistories.cpu.append(next.cpuLoad, at: now)
        }
        if sample.read.contains(.thermal) {
            next.thermal = sample.thermal
        }
        if sample.read.contains(.memory) {
            next.memory = sample.memory
            nextHistories.memory.append(next.memory.flatMap(Self.usedShare), at: now)
        }
        if sample.read.contains(.swap) {
            next.swap = sample.swap
        }
        if sample.read.contains(.memoryPressure) {
            next.pressure = sample.memoryPressure
        }
        if sample.read.contains(.network) {
            next.networkRates = baseline.networkRates(sample.network)
            nextHistories.download.append(next.networkRates?.first, at: now)
            nextHistories.upload.append(next.networkRates?.second, at: now)
        }
        if sample.read.contains(.gpu) {
            next.gpuPercent = sample.gpuPercent
            nextHistories.gpu.append(next.gpuPercent.map { Double($0) / 100 }, at: now)
        }
        if sample.read.contains(.diskSpace) {
            next.diskSpace = sample.diskSpace
        }
        if sample.read.contains(.power) {
            next.power = sample.power
            // The first reading that has a battery tells that this Mac has one.
            next.hasBattery = next.hasBattery || sample.power != nil
        }
        histories = nextHistories
        reading = next
    }
}

/// The body of the module's tab: the same tiles as the Overview shows for the module, in the same
/// four columns, the status rows under them, or a compact empty state while neither a tile nor a
/// row is switched on.
private struct SystemReadoutsBody: View {
    let runtime: SystemReadoutsRuntime
    let host: any HubHost

    var body: some View {
        if runtime.hasChosenTiles || runtime.hasChosenRows {
            ScrollView {
                VStack(spacing: ReadoutStatusRowsView.gap) {
                    if runtime.hasChosenTiles {
                        HubTileGrid(tiles: runtime.tiles.map { (id: $0.key ?? runtime.moduleID, tile: $0) })
                    }
                    ReadoutStatusRowsView(runtime: runtime)
                }
            }
            .scrollIndicators(.hidden)
        } else {
            EmptyState(
                systemImage: "gauge.with.dots.needle.67percent",
                title: Text("No tiles chosen"),
                message: Text("Switch tiles on in this module's settings."),
                actionTitle: "Open Settings",
                isCompact: true
            ) {
                host.openSettings(for: runtime.moduleID)
            }
        }
    }
}
