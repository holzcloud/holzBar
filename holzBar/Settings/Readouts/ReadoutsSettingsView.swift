//
//  ReadoutsSettingsView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The System readouts module's settings, in the open area of the module's row: the switch that
/// reads the GPU load through a private macOS interface, which tiles show, whether the CPU tile
/// carries the thermal state line, which status rows (the sound input and the network type) show
/// under the tiles, how often the tiles read, and how the network speed counts.
/// The view shows no reading of any kind: a live preview here would be a sampling consumer, and
/// the module reads nothing while its settings are open. It follows only the monitor's flag that
/// says the GPU part switched itself off.
struct ReadoutsSettingsView: View {
    @Environment(AppState.self) private var appState

    /// Whether this Mac has an internal battery, asked once when the view first appears and never
    /// again while it is open. `nil` until then, so the Battery tile row waits for the answer.
    @State private var hasBattery: Bool?

    var body: some View {
        @Bindable var settings = appState.settings.readouts
        let isModuleOn = appState.modules.isEnabled(ReadoutsSettings.moduleID)
        // Not dependent on the module switch: it serves the GPU Load widget too.
        SettingsToggleRow(
            .modulesReadoutsReadsGPU,
            isOn: $settings.readsGPU,
            small: Text("private interface"),
            badge: .preview
        )
        if settings.readsGPU, appState.systemMonitor.gpuIsUnavailable {
            SettingsStateLine(.warning, Text("GPU load is not available on this Mac"))
        }
        Group {
            SettingsToggleRow(.modulesReadoutsTileCPU, isOn: tileBinding(.cpu))
            SettingsToggleRow(
                .modulesReadoutsThermalState,
                isOn: Binding(
                    get: { settings.showsThermalLine },
                    set: { settings.setThermalLine($0) }
                )
            )
            .settingsSubRow()
            .settingsDependent(on: settings.isOn(.cpu))
            SettingsToggleRow(.modulesReadoutsTileGPU, isOn: tileBinding(.gpu))
                .settingsDependent(on: settings.readsGPU)
            SettingsToggleRow(.modulesReadoutsTileMemory, isOn: tileBinding(.memory))
            SettingsToggleRow(.modulesReadoutsTileNetwork, isOn: tileBinding(.network))
            SettingsToggleRow(.modulesReadoutsTileDisk, isOn: tileBinding(.disk))
            if hasBattery == true {
                SettingsToggleRow(.modulesReadoutsTileBattery, isOn: tileBinding(.battery))
            }
            SettingsToggleRow(
                .modulesReadoutsInputDevice,
                isOn: Binding(
                    get: { settings.showsInput },
                    set: { settings.setInput($0) }
                ),
                badge: .preview
            )
            SettingsToggleRow(
                .modulesReadoutsNetworkType,
                isOn: Binding(
                    get: { settings.showsNetworkType },
                    set: { settings.setNetworkType($0) }
                ),
                badge: .preview
            )
            SettingsPickerRow(.modulesReadoutsTileRefresh, selection: $settings.tileRefreshSeconds) {
                ForEach(ReadoutTileRefresh.choices, id: \.self) { seconds in
                    Text("\(seconds) s").tag(seconds)
                }
            }
        }
        .settingsDependent(on: isModuleOn)
        // Not dependent on the module switch: the unit serves the Network Speed widget too.
        SettingsPickerRow(.modulesReadoutsRateUnit, selection: $settings.rateUnit) {
            ForEach(ReadoutRateUnit.allCases, id: \.self) { unit in
                Text(unit.localized).tag(unit)
            }
        }
        .onAppear {
            if hasBattery == nil {
                hasBattery = PowerSources.internalBattery() != nil
            }
        }
    }

    /// The switch of one tile.
    private func tileBinding(_ kind: ReadoutTileKind) -> Binding<Bool> {
        let settings = appState.settings.readouts
        return Binding(
            get: { settings.isOn(kind) },
            set: { settings.setTile(kind, on: $0) }
        )
    }
}

private extension ReadoutRateUnit {
    /// The choice's name in the picker.
    var localized: LocalizedStringKey {
        switch self {
        case .bytes: "Bytes per second"
        case .bits: "Bits per second"
        }
    }
}
