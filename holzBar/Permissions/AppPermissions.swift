//
//  AppPermissions.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Observation
import OSLog

/// A type that manages the permissions of the app.
@MainActor
@Observable
final class AppPermissions {
    /// Keys to access individual permissions.
    enum PermissionKey {
        case accessibility
        case screenRecording
        case calendar
    }

    /// The state of the app's granted permissions.
    enum PermissionsState {
        case missing
        case hasAll
        case hasRequired
    }

    /// The manager's logger.
    @ObservationIgnored let logger = Logger(category: "Permissions")

    /// The permission for Accessibility features.
    let accessibility = AccessibilityPermission()

    /// The permission for Screen Recording features.
    let screenRecording = ScreenRecordingPermission()

    /// The permission for the Calendar module's events. It is read once at launch without a
    /// prompt and asked for only when the module is switched on.
    let calendar = CalendarPermission()

    /// The permission for Bluetooth, used by Accessory alerts and automation rules. It is read
    /// once at launch without a prompt, which starts no Bluetooth work, and asked for only when
    /// a feature that needs it is switched on or the user clicks Grant Permission.
    let bluetooth = BluetoothPermission()

    /// The state of the app's granted permissions.
    private(set) var permissionsState: PermissionsState = .missing

    /// Observes the permissions to update ``permissionsState``.
    @ObservationIgnored private var observer: ObservationLoop?

    /// Checks the permissions again whenever holzBar becomes active.
    @ObservationIgnored private var activationObserver: Task<Void, Never>?

    /// What the menu bar manager needs, listed at the first launch; Calendar and Bluetooth are
    /// asked by their modules.
    var launchPermissions: [Permission] {
        [accessibility, screenRecording]
    }

    /// The permissions required for full app functionality.
    var allPermissions: [Permission] {
        [accessibility, screenRecording, calendar, bluetooth]
    }

    /// The permission object of a module permission, or nil when holzBar has none. The switch
    /// has no default: a new case of ``ModulePermission`` must be placed here.
    func permission(for kind: ModulePermission) -> Permission? {
        switch kind {
        case .accessibility: accessibility
        case .screenRecording: screenRecording
        case .calendar: calendar
        case .bluetooth: bluetooth
        case .inputMonitoring, .microphone, .camera, .notifications, .fullDiskAccess, .files: nil
        }
    }

    /// The permissions required for basic app functionality.
    var requiredPermissions: [Permission] {
        allPermissions.filter { $0.isRequired }
    }

    /// Creates a new permissions manager.
    init() {
        self.updatePermissionsState()
        let permissions = allPermissions
        self.observer = ObservationLoop.observe {
            permissions.map(\.hasPermission)
        } onChange: { [weak self] _ in
            self?.updatePermissionsState()
        }
        self.activationObserver = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                self?.refresh()
            }
        }
    }

    /// Checks every permission again (see ``Permission/refresh(polling:)``). While the menu bar
    /// manager is switched off no check repeats on its own: the stored switch is read here, as
    /// it is always current.
    func refresh() {
        let managerIsOn = ManagerSwitch.isOn(stored: Defaults.object(forKey: .managesMenuBar) as? Bool)
        let polling = ManagerSwitch.pollsForAccessibility(isOn: managerIsOn)
        for permission in allPermissions {
            permission.refresh(polling: polling)
        }
    }

    /// Updates the current permissions state.
    private func updatePermissionsState() {
        let state: PermissionsState
        if allPermissions.allSatisfy({ $0.hasPermission }) {
            state = .hasAll
        } else if requiredPermissions.allSatisfy({ $0.hasPermission }) {
            state = .hasRequired
        } else {
            state = .missing
        }
        if permissionsState != state {
            permissionsState = state
        }
    }

    /// Stops running all permissions checks.
    func stopAllChecks() {
        logger.info("Stopping all permissions checks")
        for permission in allPermissions {
            permission.stopCheck()
        }
    }
}
