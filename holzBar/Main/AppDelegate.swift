//
//  AppDelegate.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import OSLog
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The shared app state.
    let appState: AppState

    override init() {
        let launchSignpost = Signposts.begin("launch")
        // Must be read before the migration: it writes its flag on every first run, and
        // nothing later tells a new install from an update of 1.0.0 (What's New).
        let isFreshInstall = MigrationManager.ownSettingsAreEmpty
        // Must come before the app state, which reads the settings.
        let didImport = MigrationManager.importPreviousSettingsIfNeeded()
        if isFreshInstall, !didImport {
            // The onboarding waits for its window, also across a quit while permissions are
            // granted; an update or an import of Ice never sets it. Written after the
            // import, which runs only while holzBar's own settings are empty.
            Defaults.set(true, forKey: .onboardingPending)
        }
        if didImport {
            // Someone who arranged their bar in Ice gets no tidy-up suggestion.
            Defaults.set(true, forKey: .cleanUpOffered)
        }
        let appState = AppState()
        appState.launchSignpost = launchSignpost
        appState.isFreshInstall = isFreshInstall
        appState.didImportPreviousSettings = didImport
        AppState.current = appState
        self.appState = appState
        super.init()
    }

    // MARK: NSApplicationDelegate Methods

    func application(_ application: NSApplication, open urls: [URL]) {
        // holzbar:// commands from other apps. The scenes never handle them
        // (`HolzBarWindow` matches no external event).
        for url in urls {
            URLCommands.perform(url, appState: appState)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide the main menu's items to add additional space to the
        // menu bar when we are the focused app.
        for item in NSApp.mainMenu?.items ?? [] {
            item.isHidden = true
            // The Edit menu keeps its key equivalents while hidden, so Undo and Redo (the
            // Layout pane and the profiles), Cut, Copy and Paste work in holzBar's windows.
            let isEditMenu = item.submenu?.items.contains { $0.action == Selector(("undo:")) } ?? false
            if isEditMenu {
                item.allowsKeyEquivalentWhenHidden = true
                for subitem in item.submenu?.items ?? [] {
                    subitem.allowsKeyEquivalentWhenHidden = true
                }
            }
        }

        // The delegate that lets an alert show while Settings is in front is set before
        // launch finishes, and only when System alerts and System notifications are already on;
        // with either off nothing is touched. It reads the permission and never asks.
        appState.systemAlerts.prepareNotificationsAtLaunch(modules: appState.modules)

        // Allow hiding the mouse while the app is in the background
        // to make menu bar item movement less jarring.
        Bridging.setConnectionProperty(true, forKey: "SetsCursorInBackground")

        // After a relaunch, the previous instance may still hold the hotkeys and status
        // items for a moment, so wait until it has quit.
        if
            let pid = Relaunch.previousPID(in: ProcessInfo.processInfo.environment),
            let previous = NSRunningApplication(processIdentifier: pid),
            previous.bundleIdentifier == Bundle.main.bundleIdentifier
        {
            Task {
                await waitUntilTerminated(previous)
                finishLaunching()
            }
        } else {
            finishLaunching()
        }
    }

    /// Waits until the given instance has quit, for at most ``Relaunch/waitTimeout``.
    private func waitUntilTerminated(_ app: NSRunningApplication) async {
        // React to the termination instead of checking it on a timer. The initial value
        // covers an instance that quits before the observation starts.
        let (terminated, continuation) = AsyncStream.makeStream(of: Void.self)
        let observation = app.observe(\.isTerminated, options: [.initial, .new]) { @Sendable _, change in
            if change.newValue == true {
                continuation.yield()
                continuation.finish()
            }
        }

        let didQuit = await SpacingRelaunch.waitUntil(timeout: Relaunch.waitTimeout) {
            for await _ in terminated {
                return
            }
        }

        observation.invalidate()
        continuation.finish()

        if !didQuit, !app.isTerminated {
            let seconds = Relaunch.waitTimeout.components.seconds
            Logger.default.debug(
                """
                The previous instance did not quit within \(seconds, privacy: .public) seconds, \
                so holzBar sets up anyway
                """
            )
        }
    }

    /// Checks for conflicting apps and sets up holzBar.
    private func finishLaunching() {
        // Another menu bar manager would fight holzBar over the same items.
        guard ConflictingApps.resolve() else {
            NSApp.terminate(nil)
            return
        }

        // Depending on the permissions state, either perform setup
        // or prompt to grant permissions. While the menu bar manager is switched off
        // nothing asks for access, so the setup goes ahead whatever the state is. The
        // settings are not loaded yet, so the stored switch is read directly.
        let managerIsOn = ManagerSwitch.isOn(stored: Defaults.object(forKey: .managesMenuBar) as? Bool)
        let permissionsState = appState.permissions.permissionsState
        guard ManagerSwitch.launchSetsUp(isOn: managerIsOn, permissionsAreMissing: permissionsState == .missing) else {
            appState.permissions.logger.debug("Failed required permissions checks")
            appState.performSetup(hasPermissions: false)
            return
        }
        if !managerIsOn {
            appState.permissions.logger.debug("Permissions are not asked while the menu bar manager is off")
        } else if permissionsState == .hasAll {
            appState.permissions.logger.debug("Passed all permissions checks")
        } else {
            appState.permissions.logger.debug("Passed required permissions checks")
        }
        appState.performSetup(hasPermissions: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Only a launch by the user opens Settings: macOS 27's Siri and Shortcuts machinery
        // sends reopens on its own. Always false: holzBar opens Settings itself, and true
        // would let AppKit run a reopen of its own as well.
        if ReopenRequests.shouldOpenSettings() {
            openSettingsWindow()
        }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        if
            sender.isActive,
            sender.activationPolicy() != .accessory,
            appState.navigationState.isAppFrontmost
        {
            Logger.default.debug("All windows closed - deactivating with accessory activation policy")
            if appState.menuBarManager.isHidingApplicationMenus {
                // Deactivates the same way, and records that the menus are shown again.
                appState.menuBarManager.showApplicationMenus()
            } else {
                appState.deactivate(withPolicy: .accessory)
            }
        }
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The local connection of the access for AI assistants goes with the process.
        appState.localAccessServer.stop()
        // What deletions kept for their undo (a group's image) goes now.
        appState.layoutUndo.discardAll()
        if #available(macOS 27.0, *) {
            // Released synchronously, before the process goes, so no application stays hidden.
            appState.concealer27.releaseAllForTermination()
        }
    }

    // MARK: Other Methods

    /// Opens the settings window and activates the app, or the permissions window while
    /// permissions are missing.
    @objc func openSettingsWindow() {
        Signposts.event("settings.request")
        // Delay makes this more reliable for some reason.
        Task { [appState] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !appState.openPermissionsWindowIfNeeded() else {
                return
            }
            appState.activate(for: .settings)
            appState.openWindow(.settings)
        }
    }
}
