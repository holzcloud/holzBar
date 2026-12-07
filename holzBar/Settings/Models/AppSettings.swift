//
//  AppSettings.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Observation

/// Top-level model for the app's settings.
///
/// Views observe the child models directly, so nothing is forwarded from them.
@MainActor
@Observable
final class AppSettings {
    /// The model for the app's Advanced settings.
    let advanced = AdvancedSettings()

    /// The model for the app's General settings.
    let general = GeneralSettings()

    /// The model for the app's Hotkeys settings.
    let hotkeys = HotkeysSettings()

    /// The model for the Notch hub's settings.
    let notchHub = NotchHubSettings()

    /// The model for the Calendar module's settings.
    let calendar = CalendarSettings()

    /// The model for the Timers module's settings.
    let timers = TimersSettings()

    /// The model for the Live activities module's settings.
    let liveActivities = LiveActivitiesSettings()

    /// The model for the File drop module's settings.
    let fileDrop = FileDropSettings()

    /// The model for the Display controls module's settings.
    let displayControls = DisplayControlsSettings()

    /// The model for the Indicators module's settings.
    let indicators = IndicatorsSettings()

    /// The model for the Notifications module's settings.
    let notifications = NotificationsSettings()

    /// The model for the Now Playing module's settings.
    let nowPlaying = NowPlayingSettings()

    /// The model for the System readouts module's settings.
    let readouts = ReadoutsSettings()

    /// The model for the System alerts module's rule settings.
    let systemAlerts = SystemAlertsSettings()

    /// The model for the Dock badges module's settings.
    let dockBadges = DockBadgesSettings()

    /// Performs the initial setup of the settings model.
    func performSetup(with appState: AppState) {
        advanced.performSetup(with: appState)
        general.performSetup(with: appState)
        hotkeys.performSetup(with: appState)
        notchHub.performSetup(with: appState)
        timers.performSetup(with: appState)
        calendar.performSetup(with: appState)
        liveActivities.performSetup(with: appState)
        fileDrop.performSetup(with: appState)
        displayControls.performSetup(with: appState)
        indicators.performSetup(with: appState)
        notifications.performSetup(with: appState)
        nowPlaying.performSetup(with: appState)
        readouts.performSetup(with: appState)
        systemAlerts.performSetup(with: appState)
        dockBadges.performSetup(with: appState)
    }
}
