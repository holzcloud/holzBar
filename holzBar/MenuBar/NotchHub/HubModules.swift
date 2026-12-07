//
//  HubModules.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The modules of the Notch hub.
enum HubModules {
    /// One registration per hub module. A new module adds one line here, one descriptor to
    /// ``ModuleCatalog/all`` and one runtime class; the order of the tabs is the catalog's,
    /// not this list's.
    static let all: [HubModuleRegistration] = [
        HubModuleRegistration(
            id: TimersRuntime.identifier,
            makeRuntime: { TimersRuntime(appState: $0) },
            makeSettings: { AnyView(TimersSettingsView()) }
        ),
        HubModuleRegistration(
            id: CalendarRuntime.identifier,
            makeRuntime: { CalendarRuntime(appState: $0) },
            makeSettings: { AnyView(CalendarSettingsView()) }
        ),
        HubModuleRegistration(
            id: "live-activities",
            makeRuntime: { LiveActivitiesRuntime(appState: $0) },
            makeSettings: { AnyView(LiveActivitiesSettingsView()) }
        ),
        HubModuleRegistration(
            id: "file-drop",
            makeRuntime: { FileDropRuntime(appState: $0) },
            makeSettings: { AnyView(FileDropSettingsView()) }
        ),
        HubModuleRegistration(
            id: "display-controls",
            makeRuntime: { DisplayControlsRuntime(appState: $0) },
            makeSettings: { AnyView(DisplayControlsSettingsView()) }
        ),
        HubModuleRegistration(
            id: "accessory-alerts",
            makeRuntime: { AccessoryAlertsRuntime(appState: $0) },
            makeSettings: { AnyView(AccessoryAlertsSettingsView()) }
        ),
        HubModuleRegistration(
            id: IndicatorsRuntime.identifier,
            makeRuntime: { IndicatorsRuntime(appState: $0) },
            makeSettings: { AnyView(IndicatorsSettingsView()) }
        ),
        HubModuleRegistration(
            id: "notifications",
            makeRuntime: { NotificationsRuntime(appState: $0) },
            makeSettings: { AnyView(NotificationsSettingsView()) }
        ),
        HubModuleRegistration(
            id: NowPlayingRuntime.identifier,
            makeRuntime: { NowPlayingRuntime(appState: $0) },
            makeSettings: { AnyView(NowPlayingSettingsView()) }
        ),
        HubModuleRegistration(
            id: SystemReadoutsRuntime.identifier,
            makeRuntime: { SystemReadoutsRuntime(appState: $0) },
            makeSettings: { AnyView(ReadoutsSettingsView()) }
        ),
        HubModuleRegistration(
            id: SystemAlertsRuntime.identifier,
            makeRuntime: { SystemAlertsRuntime(appState: $0) },
            makeSettings: { AnyView(SystemAlertsSettingsView()) }
        ),
    ]

    /// The registration of a module, if it has one.
    static func registration(for id: String) -> HubModuleRegistration? {
        all.first { $0.id == id }
    }
}
