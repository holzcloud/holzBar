//
//  HotkeysSettings.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation
import Observation
import OSLog

/// Model for the app's Hotkeys settings.
///
/// Every hotkey is stored in the `Hotkeys` setting under its target's storage key
/// (``HotkeyTarget/storageKey``): one per action, under Ice's names, and one for each
/// layout profile and menu bar item the user gave a hotkey. Saving changes only its own key,
/// so keys of other versions survive.
@MainActor
@Observable
final class HotkeysSettings {
    /// The app's hotkey registry.
    @ObservationIgnored let registry = HotkeyRegistry()

    /// The hotkeys of holzBar's actions, one for each action.
    let hotkeys = HotkeyAction.allCases.map { action in
        Hotkey(target: .action(action))
    }

    /// The hotkeys that apply a layout profile or open a menu bar item, in the order they
    /// were created.
    private(set) var dynamicHotkeys = [Hotkey]()

    /// Encoder for properties.
    @ObservationIgnored private let encoder = JSONEncoder()

    /// Decoder for properties.
    @ObservationIgnored private let decoder = JSONDecoder()

    /// Observers that save each hotkey when it changes, by target.
    @ObservationIgnored private var observers = [HotkeyTarget: ObservationLoop]()

    /// The shared app state.
    @ObservationIgnored private(set) weak var appState: AppState?

    /// Performs the initial setup of the model.
    func performSetup(with appState: AppState) {
        self.appState = appState
        for hotkey in hotkeys {
            hotkey.performSetup(with: appState)
        }
        loadInitialState()
        for hotkey in hotkeys + dynamicHotkeys {
            observe(hotkey)
        }
    }

    /// Loads the model's initial state.
    private func loadInitialState() {
        guard
            let dictionary = Defaults.dictionary(forKey: .hotkeys) as? [String: Data],
            !dictionary.isEmpty
        else {
            return
        }
        // The stored hotkeys in load order: the actions, then the profiles and items.
        var loaded = [(target: HotkeyTarget, keyCombination: KeyCombination)]()
        for hotkey in hotkeys {
            guard
                let data = dictionary[hotkey.target.storageKey],
                let keyCombination = decodeKeyCombination(data, for: hotkey.target)
            else {
                continue
            }
            loaded.append((hotkey.target, keyCombination))
        }
        for key in dictionary.keys.sorted() {
            guard
                let target = HotkeyTarget(storageKey: key),
                target.isDynamic,
                let data = dictionary[key],
                let keyCombination = decodeKeyCombination(data, for: target)
            else {
                continue
            }
            loaded.append((target, keyCombination))
        }
        // The system registers a combination only once per app, so a hotkey with the
        // combination of one loaded before it never worked. It loses its combination.
        let duplicates = HotkeyStorage.duplicateStorageKeys(inLoadOrder: loaded.map { entry in
            (entry.target.storageKey, entry.keyCombination.key.rawValue, entry.keyCombination.modifiers.rawValue)
        })
        for (target, keyCombination) in loaded {
            guard !duplicates.contains(target.storageKey) else {
                Logger.hotkeys.error("Ignoring stored hotkey of \(target.logDescription, privacy: .public): another hotkey uses its combination")
                continue
            }
            if case .action(let action) = target {
                hotkey(withAction: action)?.keyCombination = keyCombination
                continue
            }
            let hotkey = Hotkey(target: target)
            if let appState {
                hotkey.performSetup(with: appState)
            }
            hotkey.keyCombination = keyCombination
            dynamicHotkeys.append(hotkey)
        }
        if !duplicates.isEmpty {
            withMutableCopy(of: dictionary) { dictionary in
                for key in duplicates {
                    dictionary[key] = nil
                }
                Defaults.set(dictionary, forKey: .hotkeys)
            }
        }
    }

    /// Decodes a stored key combination, or returns `nil` for none or an invalid one.
    private func decodeKeyCombination(_ data: Data, for target: HotkeyTarget) -> KeyCombination? {
        do {
            // An invalid stored combination (a key code out of range, unknown modifier
            // bits) fails to decode and is ignored (jordanbaird/Ice#985).
            guard let keyCombination = try decoder.decode(KeyCombination?.self, from: data) else {
                return nil
            }
            // The recorder's rule: no hotkey without a modifier, or with Shift alone, which
            // would take the key from every app (an imported file can store one).
            let refusesOptionOnly = if #available(macOS 15.0, *) { true } else { false }
            let modifiers = keyCombination.modifiers.rawValue
            if let rejection = HotkeyStorage.loadRejection(modifiers: modifiers, refusesOptionOnly: refusesOptionOnly) {
                let reason = String(describing: rejection)
                Logger.hotkeys.error("Ignoring stored hotkey of \(target.logDescription, privacy: .public): modifiers refused (\(reason, privacy: .public))")
                return nil
            }
            guard !keyCombination.isSystemReserved else {
                Logger.hotkeys.error("Ignoring stored hotkey of \(target.logDescription, privacy: .public): reserved by the system")
                return nil
            }
            return keyCombination
        } catch {
            Logger.serialization.error("Ignoring stored hotkey of \(target.logDescription, privacy: .public): \(error, privacy: .private)")
            return nil
        }
    }

    /// Saves the hotkey whenever its key combination changes.
    private func observe(_ hotkey: Hotkey) {
        let target = hotkey.target
        observers[target] = ObservationLoop.observe { hotkey.keyCombination } onChange: { [weak self] keyCombination in
            self?.save(keyCombination, for: target)
        }
    }

    /// Saves the key combination of the hotkey with the given target.
    ///
    /// A profile or an item whose hotkey was cleared loses its key, so nothing is left behind.
    private func save(_ keyCombination: KeyCombination?, for target: HotkeyTarget) {
        do {
            let data = try encoder.encode(keyCombination)
            withMutableCopy(of: Defaults.dictionary(forKey: .hotkeys) ?? [:]) { dictionary in
                if keyCombination == nil, target.isDynamic {
                    dictionary[target.storageKey] = nil
                } else {
                    dictionary[target.storageKey] = data
                }
                Defaults.set(dictionary, forKey: .hotkeys)
            }
        } catch {
            Logger.serialization.error("Error encoding hotkey: \(error, privacy: .private)")
        }
    }

    /// Returns the hotkey that has the given key combination, other than the hotkey for
    /// the given target.
    ///
    /// The system registers a combination only once per app. This compares the stored
    /// combinations, not the registrations: the always-hidden section's hotkey keeps its
    /// combination while the section is off, but is not registered.
    func hotkey(using keyCombination: KeyCombination, except target: HotkeyTarget) -> Hotkey? {
        (hotkeys + dynamicHotkeys).first { hotkey in
            hotkey.target != target && hotkey.keyCombination == keyCombination
        }
    }

    /// The name of a hotkey's target as the Hotkeys settings show it.
    func name(of target: HotkeyTarget) -> String {
        switch target {
        case .action(let action):
            action.title
        case .applyProfile(let name):
            name
        case .openItem(let key):
            // The key, when the item is not in the menu bar now.
            appState?.itemManager.item(withIdentityKey: key)?.displayName ?? key
        }
    }

    /// Returns the hotkey with the given action.
    func hotkey(withAction action: HotkeyAction) -> Hotkey? {
        hotkeys.first { $0.action == action }
    }

    /// Returns the hotkey of a profile or an item, if it has one.
    func existingHotkey(for target: HotkeyTarget) -> Hotkey? {
        if case .action(let action) = target {
            return hotkey(withAction: action)
        }
        return dynamicHotkeys.first { $0.target == target }
    }

    /// Returns the hotkey for the given target, creating one without a key combination for
    /// a profile or an item that has none yet.
    func hotkey(for target: HotkeyTarget) -> Hotkey {
        if let existing = existingHotkey(for: target) {
            return existing
        }
        let hotkey = Hotkey(target: target)
        if let appState {
            hotkey.performSetup(with: appState)
        }
        dynamicHotkeys.append(hotkey)
        observe(hotkey)
        return hotkey
    }

    /// Sets the key combination of the hotkey for the given target.
    func setKeyCombination(_ keyCombination: KeyCombination?, for target: HotkeyTarget) {
        hotkey(for: target).keyCombination = keyCombination
    }

    /// Removes the hotkey of a profile or an item and its stored key.
    func removeHotkey(for target: HotkeyTarget) {
        guard target.isDynamic else {
            return
        }
        if let index = dynamicHotkeys.firstIndex(where: { $0.target == target }) {
            let hotkey = dynamicHotkeys.remove(at: index)
            observers[target] = nil
            hotkey.disable()
        }
        withMutableCopy(of: Defaults.dictionary(forKey: .hotkeys) ?? [:]) { dictionary in
            guard dictionary[target.storageKey] != nil else {
                return
            }
            dictionary[target.storageKey] = nil
            Defaults.set(dictionary, forKey: .hotkeys)
        }
    }

    /// Drops the empty hotkey objects of profiles that no longer exist, such as the names a
    /// rename passed through. A hotkey with a key combination is kept: it is stored, and only
    /// deleting or renaming its profile removes or moves it.
    ///
    /// - Parameter names: The names of the saved profiles.
    func pruneEmptyProfileHotkeys(keeping names: Set<String>) {
        dynamicHotkeys.removeAll { hotkey in
            guard case .applyProfile(let name) = hotkey.target,
                  !names.contains(name),
                  hotkey.keyCombination == nil
            else {
                return false
            }
            observers[hotkey.target] = nil
            hotkey.disable()
            return true
        }
    }

    /// Moves the hotkey of one target to another, for a renamed profile.
    func moveHotkey(from oldTarget: HotkeyTarget, to newTarget: HotkeyTarget) {
        guard oldTarget != newTarget else {
            return
        }
        let keyCombination = existingHotkey(for: oldTarget)?.keyCombination
        removeHotkey(for: oldTarget)
        if let keyCombination {
            setKeyCombination(keyCombination, for: newTarget)
        }
    }
}

// MARK: - HotkeyAction Title

extension HotkeyAction {
    /// The action's name in the Hotkeys settings.
    var title: String {
        switch self {
        case .toggleHiddenSection:
            String(localized: "Show or hide hidden items")
        case .toggleAlwaysHiddenSection:
            String(localized: "Show or hide always-hidden items")
        case .searchMenuBarItems:
            String(localized: "Search menu bar items")
        case .enableShelf:
            String(localized: "Turn the holzBar Shelf on or off")
        case .toggleApplicationMenus:
            String(localized: "Show or hide app menus")
        case .showHiddenSectionTemporarily:
            String(localized: "Show hidden items for a moment")
        case .toggleAutoRehide:
            String(localized: "Turn auto-rehide on or off")
        case .showItemHints:
            String(localized: "Open an item by letter")
        case .toggleKeepAwake:
            String(localized: "Keep the Mac awake")
        case .openCommandPalette:
            String(localized: "Open the command palette")
        case .toggleNotchHub:
            String(localized: "Open or close the Notch hub")
        }
    }
}
