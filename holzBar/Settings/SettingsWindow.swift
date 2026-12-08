//
//  SettingsWindow.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

// MARK: - SettingsWindow

struct SettingsWindow: Scene {
    let appState: AppState
    @State private var model = SettingsWindowModel()

    var body: some Scene {
        HolzBarWindow(id: .settings, appState: appState) {
            SettingsView(navigationState: appState.navigationState)
                .holzBarUndoToast(appState.layoutUndo, place: .settings)
                .onWindowChange { window in
                    model.observe(window, appState: appState)
                }
                .frame(
                    minWidth: HolzBarTheme.SettingsSidebar.minimumWindowWidth,
                    maxWidth: 1150,
                    minHeight: HolzBarTheme.SettingsSidebar.minimumWindowHeight,
                    maxHeight: 750
                )
        }
        .commandsRemoved()
        .windowResizability(.contentSize)
        .defaultSize(width: 900, height: 625)
        .environment(appState)
    }
}

// MARK: - SettingsWindowModel

@MainActor
@Observable
private final class SettingsWindowModel {
    /// Observers of the window's visibility and toolbar.
    @ObservationIgnored private var observations = [NSKeyValueObservation]()

    /// Follows the given window: its visibility becomes the navigation state's
    /// `isSettingsPresented`, and its toolbar keeps icons only.
    func observe(_ window: NSWindow?, appState: AppState) {
        let navigationState = appState.navigationState
        observations.removeAll()
        guard let window else {
            // Nothing observes the visibility any more, so the last value must not linger.
            if navigationState.isSettingsPresented {
                navigationState.isSettingsPresented = false
            }
            return
        }
        navigationState.settingsWindow = window
        if let undoManager = window.undoManager {
            // ⌘Z and ⇧⌘Z in this window act on the undo history of the layout.
            appState.layoutUndo.settingsWindowDidAppear(undoManager)
        }

        observations.append(window.observe(\.isVisible, options: [.initial, .new]) { [weak navigationState, weak appState] window, _ in
            Task { @MainActor in
                let isVisible = window.isVisible
                if let navigationState, navigationState.isSettingsPresented != isVisible {
                    navigationState.isSettingsPresented = isVisible
                }
                if isVisible, let appState, let interval = appState.settingsSignpost {
                    appState.settingsSignpost = nil
                    Signposts.end(interval)
                }
            }
        })

        if #available(macOS 15.0, *) {
            // TODO: Switch to the SwiftUI equivalent once we're targeting macOS 15.
            //
            // Performing availability checks in @SceneBuilder is annoyingly difficult,
            // so we're cheating for now and doing it here.
            //
            // SwiftUI seems to create a new toolbar each time the window is opened, so
            // we're using KVO to make sure the values stay set.
            //
            // - FOR FUTURE REFERENCE: Add `.windowToolbarLabelStyle(fixed: .iconOnly)`
            //   to the body of `SettingsWindow` and remove these observers.
            let fixToolbar: @Sendable (NSWindow) -> Void = { window in
                Task { @MainActor in
                    guard let toolbar = window.toolbar else {
                        return
                    }
                    if toolbar.displayMode != .iconOnly {
                        toolbar.displayMode = .iconOnly
                    }
                    if toolbar.allowsDisplayModeCustomization {
                        toolbar.allowsDisplayModeCustomization = false
                    }
                }
            }
            observations.append(window.observe(\.toolbar, options: [.initial, .new]) { window, _ in
                fixToolbar(window)
            })
            observations.append(window.observe(\.toolbar?.displayMode, options: [.new]) { window, _ in
                fixToolbar(window)
            })
            observations.append(window.observe(\.toolbar?.allowsDisplayModeCustomization, options: [.new]) { window, _ in
                fixToolbar(window)
            })
        }
    }
}
