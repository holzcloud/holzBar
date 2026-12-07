//
//  HolzBarApp.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

@main
struct HolzBarApp: App {
    @NSApplicationDelegateAdaptor var appDelegate: AppDelegate

    var body: some Scene {
        SettingsWindow(appState: appDelegate.appState)
        PermissionsWindow(appState: appDelegate.appState)
        WhatsNewWindow(appState: appDelegate.appState)
        OnboardingWindow(appState: appDelegate.appState)
        ScreenRecordingOfferWindow(appState: appDelegate.appState)
    }
}
