//
//  AdvancedSettingsPane.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The rare settings: the menu bar's own behaviour, app menus, item spacing, backing up settings and the
/// permissions holzBar has or needs, on the settings kit.
struct AdvancedSettingsPane: View {
    @Environment(AppState.self) var appState
    @Bindable var settings: AdvancedSettings
    @State private var revokingPermission: Permission?
    @State private var tempItemSpacingOffset: Double = 0
    @State private var isApplyingItemSpacingOffset = false

    var body: some View {
        SettingsPaneHost(.advanced) {
            // Settings that do nothing on macOS 27 are not shown there (jordanbaird/Ice#1001);
            // their stored values are kept.
            SettingsGroup(SettingsCatalog.AdvancedPane.menuBar) {
                if !isMacOS27 {
                    SettingsPickerRow(
                        .advancedDividerStyle,
                        selection: $settings.sectionDividerStyle,
                        small: Text("macOS 14 to 26")
                    ) {
                        ForEach(SectionDividerStyle.allCases) { style in
                            Text(style.localized).tag(style)
                        }
                    }
                    SettingsToggleRow(
                        .advancedShowAllSectionsOnDrag,
                        isOn: $settings.showAllSectionsOnUserDrag,
                        small: Text("macOS 14 to 26")
                    )
                }
                SettingsToggleRow(.advancedSecondaryContextMenu, isOn: $settings.enableSecondaryContextMenu)
                // A fact, not a choice: only a launch by the user opens Settings (``ReopenGate``).
                // The Apple launchers are product names and stay as they are.
                SettingsRow(.advancedReopenSettings, badge: .preview) {
                    Text(verbatim: "Dock, Finder, Spotlight, Launchpad")
                        .foregroundStyle(.secondary)
                }
                if #available(macOS 27.0, *), MenuBarBackendKind.current == .accessibility27 {
                    // The same two commands as holzBar's menu and the command palette. The restart
                    // is offered only while MenuBarAgent is visible.
                    SettingsButtonRow(.advancedMenuBarCommands27, badge: .preview) {
                        Button("Restart Menu Bar") {
                            MenuBarAgentRestart27.restart(appState: appState)
                        }
                        .disabled(!MenuBarAgentRestart27.isAvailable)
                        Button(appState.concealer27.pause.isPaused ? "Resume holzBar" : "Pause holzBar") {
                            appState.concealer27.togglePause()
                        }
                    }
                    // A fact, not a choice: Live Activities are never hidden (``LiveActivityItem``).
                    SettingsRow(.advancedSystemLiveActivities27, small: Text("From macOS 27.3"), badge: .preview) {
                        Text("Always")
                            .foregroundStyle(.secondary)
                    }
                }
                if !isMacOS27 {
                    SettingsToggleRow(
                        .advancedKeepLiveActivities,
                        isOn: $settings.keepLiveActivitiesVisible,
                        small: Text("macOS 14 to 26"),
                        badge: .beta
                    )
                    SettingsToggleRow(
                        .advancedSystemItemsInPlace,
                        isOn: Binding(
                            get: { !Defaults.bool(forKey: .systemItemsMayHide) },
                            set: { Defaults.set(!$0, forKey: .systemItemsMayHide) }
                        ),
                        small: Text("macOS 14 to 26")
                    )
                }
            }
            if !isMacOS27 {
                SettingsGroup(SettingsCatalog.AdvancedPane.appMenus) {
                    SettingsToggleRow(
                        .advancedHideAppMenus,
                        isOn: $settings.hideApplicationMenus,
                        small: Text("macOS 14 to 26")
                    )
                    SettingsToggleRow(
                        .advancedKeepDockIconHidden,
                        isOn: $settings.keepsDockIconHidden,
                        small: Text("macOS 14 to 26")
                    )
                    .settingsSubRow()
                    .settingsDependent(on: settings.hideApplicationMenus)
                }
            }
            SettingsGroup(SettingsCatalog.AdvancedPane.itemSpacing) {
                if !isItemSpacingAvailable {
                    SettingsNoteLine(Text("Item spacing is not available on macOS 27."))
                }
                SettingsSliderRow(
                    .advancedItemSpacing,
                    value: $tempItemSpacingOffset,
                    in: -16...16,
                    step: 2,
                    badge: .beta,
                    valueLabel: { value in
                        switch value {
                        case -16: Text("none")
                        case 0: Text("default")
                        case 16: Text("max")
                        default: Text(verbatim: value.formatted())
                        }
                    }
                )
                .settingsDependent(on: isItemSpacingAvailable && !isApplyingItemSpacingOffset)
                .onAppear {
                    tempItemSpacingOffset = appState.settings.general.itemSpacingOffset
                }
                SettingsButtonRow(.advancedApplySpacing) {
                    if isApplyingItemSpacingOffset {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Button("Apply") {
                        applyTempItemSpacingOffset()
                    }
                    .disabled(
                        isApplyingItemSpacingOffset
                            || tempItemSpacingOffset == appState.settings.general.itemSpacingOffset
                    )
                }
                .settingsSubRow()
                .settingsDependent(on: isItemSpacingAvailable)
                SettingsButtonRow(.advancedDefaultSpacing) {
                    Button("Reset") {
                        tempItemSpacingOffset = 0
                        applyTempItemSpacingOffset()
                    }
                    .disabled(isApplyingItemSpacingOffset || appState.settings.general.itemSpacingOffset == 0)
                }
                .settingsSubRow()
            }
            SettingsGroup(SettingsCatalog.AdvancedPane.backUp) {
                SettingsButtonRow(.advancedExportSettings) {
                    Button("Export…") {
                        SettingsBackup.exportToFile(attachedTo: appState.navigationState.settingsWindow)
                    }
                }
                SettingsButtonRow(.advancedImportSettings) {
                    Button("Import…") {
                        SettingsBackup.importFromFile(attachedTo: appState.navigationState.settingsWindow)
                    }
                }
                AdvancedImportRows()
            }
            SettingsGroup(SettingsCatalog.AdvancedPane.localAccess) {
                SettingsToggleRow(.advancedLocalAccess, isOn: $settings.localAccessServer, badge: .preview)
                if settings.localAccessServer {
                    localAccessRows
                }
            }
            SettingsGroup(SettingsCatalog.AdvancedPane.permissions) {
                ForEach(listedPermissions, id: \.self) { kind in
                    if let permission = appState.permissions.permission(for: kind), let entry = entry(for: kind) {
                        PermissionRow(
                            permission,
                            entry: entry,
                            onGrant: { $0.performRequest() },
                            onRevoke: { revokingPermission = $0 }
                        )
                    }
                }
            }
        }
        .onAppear {
            appState.permissions.refresh()
        }
        .permissionRevokeConfirmation($revokingPermission)
    }

    /// Item spacing is off on macOS 27 until a check on a Mac shows it works there; Reset stays usable
    /// to clear keys written on macOS 26.
    private var isItemSpacingAvailable: Bool {
        ItemSpacingAvailability.isAvailable(macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    private var isMacOS27: Bool {
        if #available(macOS 27.0, *) {
            true
        } else {
            false
        }
    }

    // MARK: Local access

    /// The command an assistant is configured with, and a warning while the connection could not
    /// start.
    @ViewBuilder
    private var localAccessRows: some View {
        if let path = Bundle.main.executablePath {
            let command = LocalAccessLaunch.commandLine(executablePath: path)
            SettingsRow(.advancedLocalAccessCommand) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: command)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                }
            }
            .settingsSubRow()
        }
        if appState.localAccessServer.state == .unavailable {
            SettingsStateLine(.warning, Text("Local access could not start: another process is using its name."))
                .settingsSubRow()
        }
    }

    // MARK: Item spacing

    private func applyTempItemSpacingOffset() {
        isApplyingItemSpacingOffset = true
        appState.settings.general.itemSpacingOffset = tempItemSpacingOffset
        Task {
            // The spinner stops before the alert: the alert waits for the user, who may not
            // see it while another app is active.
            await SpacingRelaunch.apply {
                try await appState.spacingManager.applyOffset()
            } finished: {
                isApplyingItemSpacingOffset = false
            } reportFailure: { error in
                await NSAlert(error: error).present(attachedTo: appState.navigationState.settingsWindow)
            }
        }
    }

    // MARK: Permissions

    /// The permissions a switched-on module needs, the granted ones and Accessibility,
    /// in their fixed order.
    private var listedPermissions: [ModulePermission] {
        let enabled = Set(ModuleCatalog.all.map(\.id).filter { appState.modules.isEnabled($0) })
        let needed = PermissionListing.needs(ofEnabled: enabled, in: ModuleCatalog.all)
        let granted = Set(PermissionListing.candidates.filter {
            appState.permissions.permission(for: $0)?.hasPermission == true
        })
        return PermissionListing.listed(needed: needed, granted: granted)
    }

    /// The catalog entry of a listed permission. The switch has no default: a new candidate
    /// needs its entry here.
    private func entry(for kind: ModulePermission) -> SettingsEntry? {
        switch kind {
        case .accessibility: .advancedPermissionAccessibility
        case .screenRecording: .advancedPermissionScreenRecording
        case .calendar: .advancedPermissionCalendar
        case .bluetooth: .advancedPermissionBluetooth
        case .inputMonitoring, .microphone, .camera, .notifications, .fullDiskAccess, .files: nil
        }
    }
}
