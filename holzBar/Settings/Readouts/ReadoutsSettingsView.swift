//
//  ReadoutsSettingsView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import SwiftUI

/// The System readouts module's settings, in the open area of the module's row: the switch that
/// reads the GPU load through a private macOS interface, which tiles show, whether the CPU tile
/// carries the thermal state line, which status rows (the sound input and the network type) show
/// under the tiles, the Wi-Fi scan, how often the tiles read, and how the network speed counts.
/// The view shows no reading of any kind: a live preview here would be a sampling consumer, and
/// the module reads nothing while its settings are open. It follows only the monitor's flag that
/// says the GPU part switched itself off.
struct ReadoutsSettingsView: View {
    @Environment(AppState.self) private var appState

    /// Whether this Mac has an internal battery, asked once when the view first appears and never
    /// again while it is open. `nil` until then, so the Battery tile row waits for the answer.
    @State private var hasBattery: Bool?

    /// Whether the alert that says why macOS asks for Location Services is showing.
    @State private var isAskingForWiFiScan = false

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
            wifiScanRows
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
            if settings.scansWiFi {
                // The permission may have changed in System Settings since the pane last showed.
                appState.automation.wifiMonitor.refreshAuthorization()
            }
        }
    }

    /// The Wi-Fi scan switch with its warning line. Turning it on first shows why macOS asks for
    /// Location Services; the request itself follows only when the user continues, and nothing
    /// else in the app makes it.
    @ViewBuilder
    private var wifiScanRows: some View {
        let settings = appState.settings.readouts
        SettingsToggleRow(
            .modulesReadoutsScansWiFi,
            isOn: Binding(
                get: { settings.scansWiFi },
                set: { isOn in
                    if isOn {
                        isAskingForWiFiScan = true
                    } else {
                        settings.scansWiFi = false
                    }
                }
            ),
            badge: .preview
        )
        .alert("Wi-Fi Scan", isPresented: $isAskingForWiFiScan) {
            Button("Turn On") {
                settings.scansWiFi = true
                appState.activate(for: .settings)
                appState.automation.wifiMonitor.requestAuthorization()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS shares the names of nearby Wi-Fi networks only with apps that may use Location Services. holzBar lists them only when you press Scan, and it never reads your location. macOS asks for your permission next.")
        }
        if settings.scansWiFi {
            WiFiScanPermissionNote(monitor: appState.automation.wifiMonitor)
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

/// The warning line under the Wi-Fi scan switch while Location Services does not allow the scan.
/// Nothing shows while the permission is allowed or not asked yet.
private struct WiFiScanPermissionNote: View {
    let monitor: WiFiNetworkMonitor

    var body: some View {
        if !monitor.isAuthorized, monitor.authorization != .notDetermined {
            SettingsStateLine(
                .warning,
                Text("Needs Location Services. Without it the Wi-Fi scan lists no networks.")
            ) {
                Button("Open Location Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
}
