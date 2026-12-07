//
//  Hotkey.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Observation
import OSLog

// MARK: - Hotkey

/// A combination of a key and modifiers that can be used to
/// trigger actions on system-wide key-up or key-down events.
@MainActor
@Observable
final class Hotkey {
    /// The hotkey's key combination.
    var keyCombination: KeyCombination? {
        didSet {
            enable()
        }
    }

    /// The shared app state.
    @ObservationIgnored private weak var appState: AppState?

    /// Manages the lifetime of the hotkey observation.
    private var listener: Listener?

    /// What the hotkey does: an action, applying a profile or opening an item.
    let target: HotkeyTarget

    /// The hotkey's action, for a hotkey of one of holzBar's actions.
    var action: HotkeyAction? {
        switch target {
        case .action(let action):
            action
        case .applyProfile, .openItem:
            nil
        }
    }

    /// A Boolean value that indicates whether the hotkey is enabled.
    var isEnabled: Bool {
        listener != nil
    }

    /// Creates a hotkey with the given target and key combination.
    init(target: HotkeyTarget, keyCombination: KeyCombination? = nil) {
        self.target = target
        self.keyCombination = keyCombination
    }

    /// Performs the initial setup of the hotkey.
    func performSetup(with appState: AppState) {
        self.appState = appState
        enable()
    }

    /// Enables the hotkey.
    func enable() {
        disable()
        listener = Listener(hotkey: self, eventKind: .keyDown)
    }

    /// Disables the hotkey.
    func disable() {
        listener?.invalidate()
        listener = nil
    }
}

// MARK: - Hotkey Listener

extension Hotkey {
    /// An object that manages the lifetime of a hotkey observation.
    private final class Listener {
        private weak var registry: HotkeyRegistry?
        private var id: UInt32?

        @MainActor
        init?(hotkey: Hotkey, eventKind: HotkeyRegistry.EventKind) {
            guard
                let appState = hotkey.appState,
                hotkey.keyCombination != nil
            else {
                return nil
            }
            let registry = appState.settings.hotkeys.registry
            let id = registry.register(hotkey: hotkey, eventKind: eventKind) { [weak hotkey, weak appState] in
                guard let hotkey, let appState else {
                    return
                }
                hotkey.target.perform(appState: appState)
            }
            guard let id else {
                return nil
            }
            self.registry = registry
            self.id = id
        }

        deinit {
            // A listener is normally invalidated by `Hotkey.disable()`. One that is
            // released without it unregisters on the main actor, which owns the registry.
            guard let id, let registry else {
                return
            }
            Task { @MainActor in
                registry.unregister(id)
            }
        }

        func invalidate() {
            guard let id else {
                return
            }
            guard let registry else {
                Logger.hotkeys.error("Error invalidating hotkey: missing HotkeyRegistry")
                return
            }
            defer {
                self.id = nil
            }
            registry.unregister(id)
        }
    }
}

// MARK: Hotkey: Equatable
extension Hotkey: @MainActor Equatable {
    static func == (lhs: Hotkey, rhs: Hotkey) -> Bool {
        lhs.keyCombination == rhs.keyCombination &&
        lhs.target == rhs.target
    }
}

// MARK: Hotkey: Hashable
extension Hotkey: @MainActor Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(keyCombination)
        hasher.combine(target)
    }
}
