//
//  LayoutProfiles.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Observation
import OSLog

/// Saves and applies layout profiles, such as "Work" and "Home"
/// (jordanbaird/Ice#26).
///
/// A profile records which section each item is in. Applying it moves the items
/// that are in a different section now; items the profile does not know stay
/// where they are.
@MainActor
@Observable
final class LayoutProfiles {
    /// The saved profiles, sorted by name.
    private(set) var profiles = [LayoutProfile]()

    /// The name of the profile that was applied last.
    private(set) var currentProfileName: String?

    /// Whether an item is being dragged in the Menu Bar Layout pane; a bound profile waits
    /// until the drop.
    @ObservationIgnored var isLayoutDragInProgress = false

    @ObservationIgnored private let logger = Logger(category: "LayoutProfiles")
    @ObservationIgnored private weak var appState: AppState?

    /// The UUIDs of the displays connected at the last check.
    @ObservationIgnored private var connectedDisplays = Set<String>()

    /// What the Focus filter changed, so it can be undone.
    @ObservationIgnored private var focusBinding = FocusFilterBinding()

    /// Receives the changes of the active Space.
    @ObservationIgnored private var spaceTask: Task<Void, Never>?

    /// The apply that waits for the launch work or for its before hooks. A newer apply
    /// cancels it.
    @ObservationIgnored private var pendingApply: Task<Void, Never>?

    /// The name of the profile that waits for the launch work.
    @ObservationIgnored private var pendingProfileName: String?

    /// Loads the stored profiles and notes the connected displays, without registering an
    /// observer: automation reads the current profile's name before the items are read.
    func prepare(with appState: AppState) {
        self.appState = appState
        load()
        connectedDisplays = Self.connectedDisplayUUIDs()
    }

    /// Registers the display and Space observers, which may apply a bound profile, so it runs
    /// after the launch restore.
    func performSetup(with appState: AppState) {
        if self.appState == nil {
            prepare(with: appState)
        }
        // A display change is acted on once the bar has settled after it: only
        // the displays that are new then can apply a profile.
        appState.systemActivityMonitor.onSettled { [weak self] in
            self?.systemActivityDidSettle()
        }
        spaceTask = Task { [weak self] in
            let center = NSWorkspace.shared.notificationCenter
            for await _ in center.notifications(named: NSWorkspace.activeSpaceDidChangeNotification) {
                self?.activeSpaceDidChange()
            }
        }
    }

    private func load() {
        // Capped and validated, names kept as stored: the defaults can be written by any process
        // of the user, and hotkeys, hooks and Shortcuts refer to the stored names.
        if
            let data = Defaults.data(forKey: .layoutProfiles),
            let decoded = LayoutProfileList.profiles(from: data)
        {
            profiles = decoded.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        currentProfileName = Defaults.string(forKey: .currentLayoutProfile)
    }

    private func save() {
        profiles.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // Encoded the way the next load reads it; the changes that add a profile are checked
        // against the same limits first (`LayoutProfileList.fitsLimits`).
        if let data = LayoutProfileList.encoded(profiles) {
            Defaults.set(data, forKey: .layoutProfiles)
        } else {
            logger.error("The layout profiles are over the size limit, so they were not saved")
        }
        Defaults.set(currentProfileName, forKey: .currentLayoutProfile)
    }

    /// Whether no profile can be added (`LayoutProfileList.maximumProfiles`): a new one cannot be
    /// saved or imported, only one of the same name replaced. A list from an earlier version can
    /// hold more; it keeps them all.
    var isAtProfileLimit: Bool {
        profiles.count >= LayoutProfileList.maximumProfiles
    }

    /// Whether the list holds more profiles than can be added to it, so deleting one is not
    /// enough to add another.
    var isOverProfileLimit: Bool {
        profiles.count > LayoutProfileList.maximumProfiles
    }

    /// The arrangement of the items now, as a profile without a name or bindings.
    func currentLayout() -> LayoutProfile {
        guard let appState else {
            return LayoutProfile(name: "", itemSections: [:], applicationSections: [:])
        }
        let itemManager = appState.itemManager
        let cache = itemManager.itemCache
        var itemSections = [String: Int]()
        var itemApplications = Set<String>()
        for section in MenuBarSection.Name.allCases {
            for item in cache[section] where !item.isControlItem {
                // Stored under the item's identity, which survives a changing title.
                itemSections[itemManager.identityKey(for: item)] = section.profileIndex
                // On macOS 27 this is the key of the saved layout: an application's bundle, or a
                // widget's autosave name, so a profile knows every widget and applying it puts
                // each back in its section.
                if let key = item.layoutKey27 {
                    itemApplications.insert(key)
                }
            }
        }
        // Never with holzBar's own bundle: applying it would conceal holzBar's own icon.
        let applicationSections = OwnBundle.removing(
            from: Defaults.dictionary(forKey: .macOS27Layout) as? [String: Int] ?? [:],
            bundleIdentifier: Constants.bundleIdentifier
        )
        // The layout leaves visible applications out, so the profile records which ones it
        // knew; applying it makes those visible unless it has them in another section.
        var knownApplications: [String]?
        if #available(macOS 27.0, *) {
            let known = Defaults.array(forKey: .knownApplications27) as? [String] ?? []
            knownApplications = itemApplications.union(known).union(applicationSections.keys).sorted()
        }
        return LayoutProfile(
            name: "",
            itemSections: itemSections,
            applicationSections: applicationSections,
            knownApplications: knownApplications
        )
    }

    /// What saving the current layout did.
    enum SaveResult: Equatable {
        /// The profile was saved.
        case saved
        /// Nothing was saved: the name was empty, or there is no app state.
        case notSaved
        /// The list would break a limit of the next load (`LayoutProfileList`), so nothing was
        /// saved.
        case refused(LayoutProfileList.LimitViolation)
    }

    /// Saves the current layout under the given name, replacing a profile of
    /// the same name.
    ///
    /// A typed name that is the stored name of a profile, exactly or once cleaned, replaces that
    /// profile and keeps its stored name (`LayoutProfileList.savedName(forTyped:among:)`), so
    /// re-saving a profile from an earlier version keeps its hotkey, hooks and Shortcuts. A new
    /// name is cleaned.
    @discardableResult
    func saveCurrentLayout(as typedName: String) -> SaveResult {
        // Before the items were read the layout is empty and would replace a stored profile.
        guard appState?.itemManager.isLaunchWorkDone == true else {
            return .notSaved
        }
        let name = LayoutProfileList.savedName(forTyped: typedName, among: profiles.map(\.name))
        guard !name.isEmpty else {
            return .notSaved
        }
        let layout = currentLayout()
        // A profile saved again under its name keeps its bindings.
        let previous = profiles.first { $0.name == name }
        let profile = LayoutProfile(
            name: name,
            itemSections: layout.itemSections,
            applicationSections: layout.applicationSections,
            knownApplications: layout.knownApplications,
            displayUUID: previous?.displayUUID,
            spaceUUID: previous?.spaceUUID
        )
        var updated = profiles
        updated.removeAll { $0.name == name }
        updated.append(profile)
        // The next load keeps only what fits its limits; the pane says why a save was refused.
        // Adding a profile is limited; replacing one of the same name works at any count.
        if let violation = LayoutProfileList.limitViolation(updated, adding: previous == nil) {
            logger.warning("Not saving a layout profile: the profiles would exceed their limits")
            return .refused(violation)
        }
        registerUndo(named: String(localized: "Save Profile"))
        profiles = updated
        currentProfileName = name
        save()
        logger.notice("Saved layout profile \(name, privacy: .private)")
        return .saved
    }

    /// Adds a profile that someone shared. It does not move any item: the user applies it like
    /// any other. A name that is taken gets a number.
    func importShared(_ shared: SharedProfile) {
        let name = SharedProfile.uniqueName(shared.name, among: profiles.map(\.name))
        var applicationSections = [String: Int]()
        for entry in shared.apps where entry.section != 0 {
            applicationSections[entry.id] = entry.section
        }
        // Before macOS 27 the profile is by item: the items of the shared applications that
        // are in the menu bar now.
        var itemSections = [String: Int]()
        if let appState {
            let wanted = Dictionary(shared.apps.map { ($0.id, $0.section) }, uniquingKeysWith: { first, _ in first })
            let itemManager = appState.itemManager
            for section in MenuBarSection.Name.allCases {
                for item in itemManager.itemCache[section] where !item.isControlItem {
                    if let bundleID = item.sourceApplication?.bundleIdentifier, let sharedSection = wanted[bundleID] {
                        itemSections[itemManager.identityKey(for: item)] = sharedSection
                    }
                }
            }
        }
        let imported = LayoutProfile(
            name: name,
            itemSections: itemSections,
            applicationSections: applicationSections,
            knownApplications: shared.apps.map(\.id)
        )
        let updated = profiles + [imported]
        guard LayoutProfileList.fitsLimits(updated, adding: true) else {
            logger.warning("Not importing a shared layout profile: the profiles would exceed their limits")
            return
        }
        registerUndo(named: String(localized: "Import Profile"))
        profiles = updated
        save()
        logger.notice("Imported a shared layout profile with \(shared.apps.count, privacy: .public) applications")
    }

    /// Deletes the profile with the given name. Its script hooks go with it; undoing the
    /// deletion brings the profile back without them.
    func delete(named name: String) {
        registerUndo(named: String(localized: "Delete Profile"))
        profiles.removeAll { $0.name == name }
        if currentProfileName == name {
            currentProfileName = nil
        }
        save()
        appState?.settings.hotkeys.removeHotkey(for: .applyProfile(name))
        appState?.automation.scriptStore.removeProfileHooks(named: name)
    }

    /// The profile with the given name. An exact match wins, since names may differ only in
    /// case; without one, the name is matched without regard to case.
    func profile(named name: String) -> LayoutProfile? {
        profiles.first { $0.name == name }
            ?? profiles.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Applies the profile with the given name, matched as in ``profile(named:)``.
    ///
    /// - Parameters:
    ///   - name: The profile's name.
    ///   - runsHooks: Whether the profile's script hooks run and the apply counts as a
    ///     profile-change event for script conditions. A change from a URL command, a Shortcut or
    ///     the Focus filter passes `false` (T-28).
    ///   - undoPlace: Where the undo toast shows, for an apply by the user (Settings, the
    ///     profile's hotkey, the command palette, the icon menu); `nil` records nothing, as for
    ///     rules, the Focus filter, bindings, URL commands and Shortcuts.
    func apply(named name: String, runsHooks: Bool = true, undoPlace: LayoutUndo.Place? = nil) {
        guard let profile = self.profile(named: name) else {
            logger.warning("No layout profile named \(name, privacy: .private)")
            return
        }
        apply(profile, runsHooks: runsHooks, undoPlace: undoPlace)
    }

    /// A Focus filter turned on with a profile, or off (`nil`): applies the profile, and
    /// brings the one from before back when the Focus ends.
    ///
    /// A Shortcut's Set Focus action can switch a Focus and so this filter, so the apply is one
    /// from outside holzBar: it runs no hooks and is no profile-change event.
    func focusFilterChanged(to name: String?) {
        let change = focusBinding.change(requested: name, current: currentProfileName, waiting: pendingProfileName)
        if change.dropsWaiting {
            cancelPendingApply()
        }
        if let target = change.profile {
            apply(named: target, runsHooks: false)
        }
    }

    /// Drops the apply that still waits, if any.
    private func cancelPendingApply() {
        pendingApply?.cancel()
        pendingApply = nil
        pendingProfileName = nil
    }

    /// Applies the given profile.
    ///
    /// With `runsHooks`, the profile's before hooks run first (at most five) and holzBar waits
    /// for them, each at most its time limit and all together at most a minute, then applies the
    /// profile whatever their outcome; its after hooks
    /// start once the items moved and are not awaited. A newer apply cancels one that still
    /// waits. Without hooks the profile is applied at once. The profile's name is never
    /// given to a script.
    func apply(_ profile: LayoutProfile, runsHooks: Bool = true, undoPlace: LayoutUndo.Place? = nil) {
        guard let appState else {
            return
        }
        cancelPendingApply()
        // A profile moves items, which must not race the launch restore: one asked for during
        // the launch (a hotkey, a URL command, the menu) is applied once that ended.
        guard appState.itemManager.isLaunchWorkDone else {
            pendingProfileName = profile.name
            pendingApply = Task { [weak self] in
                await appState.itemManager.waitUntilLaunchWorkEnds()
                guard !Task.isCancelled, let self else {
                    return
                }
                pendingApply = nil
                pendingProfileName = nil
                // The profile may have been saved again, renamed or deleted meanwhile.
                guard let current = self.profile(named: profile.name) else {
                    logger.notice("The layout profile is gone; it is not applied")
                    return
                }
                apply(current, runsHooks: runsHooks, undoPlace: undoPlace)
            }
            return
        }
        guard runsHooks else {
            applyNow(profile, with: appState, undoPlace: undoPlace)
            return
        }
        let automation = appState.automation
        let before = ProfileHooks.scriptNames(
            for: profile.name,
            timing: .beforeApplying,
            in: automation.scriptStore.profileHooks
        )
        guard !before.isEmpty else {
            applyAndRunAfterHooks(profile, with: appState, undoPlace: undoPlace)
            return
        }
        logger.notice("Waiting for \(before.count, privacy: .public) script hooks before applying a profile")
        pendingApply = Task { [weak self] in
            await automation.runScripts(
                before,
                event: .profileWillApply,
                totalSeconds: ProfileHooks.beforeWaitSeconds
            )
            guard !Task.isCancelled, let self, let appState = self.appState else {
                return
            }
            pendingApply = nil
            // The profile may have been renamed or deleted while the hooks ran.
            guard let current = self.profile(named: profile.name) else {
                logger.notice("The layout profile is gone; it is not applied")
                return
            }
            applyAndRunAfterHooks(current, with: appState, undoPlace: undoPlace)
        }
    }

    /// Applies the profile, then starts its after hooks once the items moved, and tells the
    /// automation that a profile changed.
    private func applyAndRunAfterHooks(_ profile: LayoutProfile, with appState: AppState, undoPlace: LayoutUndo.Place?) {
        let moved = applyNow(profile, with: appState, undoPlace: undoPlace)
        let automation = appState.automation
        let after = ProfileHooks.scriptNames(
            for: profile.name,
            timing: .afterApplying,
            in: automation.scriptStore.profileHooks
        )
        if !after.isEmpty {
            Task {
                await moved?.value
                automation.startScripts(after, event: .profileDidApply)
            }
        }
        automation.profileDidChange()
    }

    /// Makes the profile the current one and moves the items; with an undo place it records
    /// the arrangement and the profile of before, so Undo brings both back.
    @discardableResult
    private func applyNow(_ profile: LayoutProfile, with appState: AppState, undoPlace: LayoutUndo.Place? = nil) -> Task<Void, Never>? {
        let undo = appState.layoutUndo
        let before = undoPlace.map { _ in undo.beforeSnapshot() }
        let previousName = currentProfileName
        currentProfileName = profile.name
        save()
        logger.notice("Applying layout profile \(profile.name, privacy: .private)")
        appState.snapshots.willApplyProfile()
        // Item rules win: the items a rule controls stay where their rule puts them.
        let moved = applyLayout(of: appState.automation.removingControlledItems(from: profile))
        if let undoPlace, let before {
            undo.record(profileChange(profile, before: before, previousName: previousName, appState: appState), place: undoPlace)
        }
        return moved
    }

    /// The undo of applying a profile: the profile and the sections of before come back; its
    /// inverse applies the profile again, without hooks and without recording.
    private func profileChange(
        _ profile: LayoutProfile,
        before: LayoutSnapshot,
        previousName: String?,
        appState: AppState
    ) -> LayoutUndo.Change {
        LayoutUndo.Change(
            sentence: String(localized: "Profile \u{201C}\(profile.name)\u{201D} applied"),
            actionName: String(localized: "Apply Profile"),
            inverse: { [weak self] in
                // The redo: applies the profile again; its own undo is built when it runs,
                // from the arrangement and the profile of that moment.
                LayoutUndo.Change(
                    sentence: String(localized: "Profile \u{201C}\(profile.name)\u{201D} applied"),
                    actionName: String(localized: "Apply Profile"),
                    inverse: { [weak self] in
                        guard let self else {
                            return nil
                        }
                        return profileChange(
                            profile,
                            before: appState.layoutUndo.beforeSnapshot(),
                            previousName: currentProfileName,
                            appState: appState
                        )
                    },
                    perform: { [weak self] in
                        guard let self else {
                            return true
                        }
                        await applyNow(profile, with: appState)?.value
                        return true
                    }
                )
            },
            perform: { [weak self] in
                self?.restoreCurrentProfileName(previousName)
                return await appState.layoutUndo.restoreArrangement(before)
            }
        )
    }

    /// Makes the given profile the current one again, without moving anything.
    private func restoreCurrentProfileName(_ name: String?) {
        currentProfileName = name
        save()
    }

    /// Moves the items to the sections the layout names, without changing which profile is
    /// the current one. Items it does not know stay where they are.
    ///
    /// - Returns: The task that finishes the move, so a caller can wait for it; `nil` when
    ///   nothing was started.
    @discardableResult
    func applyLayout(of profile: LayoutProfile) -> Task<Void, Never>? {
        guard let appState else {
            return nil
        }
        if #available(macOS 27.0, *) {
            // Merged into the saved layout, so applications the profile does not know keep
            // their section. A profile saved before macOS 27 knows none and changes nothing.
            if profile.knownApplications == nil, profile.applicationSections.isEmpty {
                logger.notice("The layout has no macOS 27 part, so the current one stays")
            } else {
                // A profile is data from a settings file as well: holzBar's own bundle is
                // dropped from what it names and from the result, never concealed.
                let ownBundleIdentifier = Constants.bundleIdentifier
                let stored = Defaults.dictionary(forKey: .macOS27Layout) as? [String: Int] ?? [:]
                var layout = SectionLayout27.applyingProfile(
                    OwnBundle.removing(
                        from: profile.applicationSections.compactMapValues(MacOS27Section.init(rawValue:)),
                        bundleIdentifier: ownBundleIdentifier
                    ),
                    knownApplications: profile.knownApplications.map(Set.init),
                    to: stored.compactMapValues(MacOS27Section.init(rawValue:))
                )
                // A profile or snapshot from a Mac with the always-hidden section on: with the
                // section off here, nothing would reveal those applications, so they go to Hidden.
                if !appState.settings.advanced.enableAlwaysHiddenSection {
                    layout = SectionLayout27.foldingAlwaysHidden(layout)
                }
                Defaults.set(
                    OwnBundle.removing(from: layout, bundleIdentifier: ownBundleIdentifier).mapValues(\.rawValue),
                    forKey: .macOS27Layout
                )
                // Every application the profile names or knew, and every one that has or had an
                // entry, becomes known: one it makes visible is never placed again as new. The
                // writer leaves holzBar's own bundle and widget keys out.
                var known = Set(profile.knownApplications ?? [])
                known.formUnion(profile.applicationSections.keys)
                known.formUnion(stored.keys)
                known.formUnion(layout.keys)
                appState.concealer27.recordKnownApplications(known)
            }
            appState.concealer27.update()
            return Task {
                await appState.itemManager.cacheItemsRegardless()
            }
        }
        // Keys of earlier versions (`namespace:title`) match through the item identity.
        let itemManager = appState.itemManager
        let keyMap = itemManager.storedIdentityKeys(Array(profile.itemSections.keys))
        var wanted = [String: Int]()
        for (key, index) in profile.itemSections.sorted(by: { $0.key < $1.key }) {
            let current = keyMap[key] ?? itemManager.storedIdentityKey(key)
            // A key of this version wins over an old one that matches it.
            if key == current || wanted[current] == nil {
                wanted[current] = index
            }
        }
        // The clock, the battery, Wi-Fi, Control Center and the sound control stay visible.
        if !Defaults.bool(forKey: .systemItemsMayHide) {
            wanted = PinnedSystemItems.keepingPinnedVisible(wanted)
        }
        var sections = [String: MenuBarSection.Name]()
        for (key, index) in wanted {
            if let section = MenuBarSection.Name(profileIndex: index) {
                sections[key] = section
            }
        }
        return Task {
            await itemManager.reconcileSections(wanted: sections, trigger: .profile)
        }
    }

    /// Renames a profile; its hotkey moves with it. A name that another profile has is
    /// refused.
    ///
    /// The profile's own name, exactly or once cleaned, is no change, so confirming the pre-filled
    /// name of a profile from an earlier version keeps it as stored. A name that refers to another
    /// profile in the same way is refused, and so is a rename the next load would not keep.
    func rename(_ profile: LayoutProfile, to typedName: String) {
        let newName = LayoutProfileList.cleanedName(typedName)
        let otherNames = profiles.map(\.name).filter { $0 != profile.name }
        guard
            !newName.isEmpty,
            LayoutProfileList.existingName(matching: typedName, among: [profile.name]) == nil,
            LayoutProfileList.existingName(matching: typedName, among: otherNames) == nil,
            let index = profiles.firstIndex(where: { $0.name == profile.name })
        else {
            return
        }
        var updated = profiles
        updated[index].name = newName
        guard LayoutProfileList.fitsLimits(updated) else {
            logger.warning("Not renaming a layout profile: the profiles would exceed their limits")
            return
        }
        registerUndo(named: String(localized: "Rename Profile"))
        profiles = updated
        if currentProfileName == profile.name {
            currentProfileName = newName
        }
        save()
        appState?.settings.hotkeys.moveHotkey(from: .applyProfile(profile.name), to: .applyProfile(newName))
        appState?.automation.scriptStore.renameProfileHooks(from: profile.name, to: newName)
    }

    // MARK: Undo

    /// Registers "restore the profiles as they are now" on the Settings window's undo
    /// manager, before a change. Undo restores the list, the applied profile's name and
    /// the profiles' hotkeys; it never touches the menu bar.
    private func registerUndo(named actionName: String) {
        guard let undoManager = appState?.navigationState.settingsWindow?.undoManager else {
            return
        }
        let profiles = self.profiles
        let currentProfileName = self.currentProfileName
        let hotkeys = profileHotkeys()
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.restore(profiles: profiles, currentProfileName: currentProfileName, hotkeys: hotkeys, actionName: actionName)
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Puts back the profiles of an undone change, and registers the redo.
    private func restore(
        profiles restored: [LayoutProfile],
        currentProfileName restoredCurrent: String?,
        hotkeys: [String: KeyCombination],
        actionName: String
    ) {
        registerUndo(named: actionName)
        let removedNames = Set(profiles.map(\.name)).subtracting(restored.map(\.name))
        let addedNames = Set(restored.map(\.name)).subtracting(profiles.map(\.name))
        // An undone or redone rename: the hooks follow the profile back.
        if removedNames.count == 1, addedNames.count == 1, let removed = removedNames.first, let added = addedNames.first {
            appState?.automation.scriptStore.renameProfileHooks(from: removed, to: added)
        }
        profiles = restored
        currentProfileName = restoredCurrent
        save()
        guard let hotkeySettings = appState?.settings.hotkeys else {
            return
        }
        for name in removedNames where hotkeys[name] == nil {
            hotkeySettings.removeHotkey(for: .applyProfile(name))
        }
        for (name, keyCombination) in hotkeys {
            // Another hotkey may have taken the combination since, and the system
            // registers a combination only once per app.
            guard hotkeySettings.hotkey(using: keyCombination, except: .applyProfile(name)) == nil else {
                logger.info("Not restoring a profile's hotkey: another hotkey uses its combination")
                continue
            }
            hotkeySettings.setKeyCombination(keyCombination, for: .applyProfile(name))
        }
    }

    /// The key combinations of the profiles' hotkeys, by profile name.
    private func profileHotkeys() -> [String: KeyCombination] {
        guard let hotkeySettings = appState?.settings.hotkeys else {
            return [:]
        }
        var result = [String: KeyCombination]()
        for profile in profiles {
            if let keyCombination = hotkeySettings.existingHotkey(for: .applyProfile(profile.name))?.keyCombination {
                result[profile.name] = keyCombination
            }
        }
        return result
    }

    // MARK: Bindings

    /// Binds a profile to a display, or removes its display binding (`nil`). A display is
    /// bound to one profile at most.
    func bind(_ profile: LayoutProfile, toDisplay displayUUID: String?) {
        registerUndo(named: String(localized: "Bind Profile"))
        for index in profiles.indices {
            if profiles[index].name == profile.name {
                profiles[index].displayUUID = displayUUID
            } else if displayUUID != nil, profiles[index].displayUUID == displayUUID {
                profiles[index].displayUUID = nil
            }
        }
        save()
    }

    /// Binds a profile to a Space, or removes its Space binding (`nil`). A Space is bound
    /// to one profile at most.
    func bind(_ profile: LayoutProfile, toSpace spaceUUID: String?) {
        registerUndo(named: String(localized: "Bind Profile"))
        for index in profiles.indices {
            if profiles[index].name == profile.name {
                profiles[index].spaceUUID = spaceUUID
            } else if spaceUUID != nil, profiles[index].spaceUUID == spaceUUID {
                profiles[index].spaceUUID = nil
            }
        }
        save()
    }

    /// Removes both bindings of a profile.
    func unbind(_ profile: LayoutProfile) {
        guard let index = profiles.firstIndex(where: { $0.name == profile.name }) else {
            return
        }
        registerUndo(named: String(localized: "Remove Binding"))
        profiles[index].displayUUID = nil
        profiles[index].spaceUUID = nil
        save()
    }

    /// The UUIDs of the connected displays.
    static func connectedDisplayUUIDs() -> Set<String> {
        Set(NSScreen.screens.compactMap { screen in
            Bridging.getDisplayUUIDString(for: screen.displayID)
        })
    }

    /// Applies the profile bound to a display that was connected meanwhile.
    private func systemActivityDidSettle() {
        let current = Self.connectedDisplayUUIDs()
        let newlyConnected = ProfileBinding.newlyConnected(previous: connectedDisplays, current: current)
        connectedDisplays = current
        guard !newlyConnected.isEmpty, profiles.contains(where: { $0.displayUUID != nil }) else {
            return
        }
        applyBoundProfile(for: .displaysConnected(newlyConnected, activeSpace: Bridging.getActiveSpaceUUID()))
    }

    /// Applies the profile bound to the Space that became active.
    private func activeSpaceDidChange() {
        guard
            profiles.contains(where: { $0.spaceUUID != nil }),
            let spaceUUID = Bridging.getActiveSpaceUUID()
        else {
            return
        }
        applyBoundProfile(for: .spaceChanged(spaceUUID))
    }

    /// Applies the profile `ProfileBinding` chooses for the event, unless an item is being
    /// dragged in the Menu Bar Layout pane.
    private func applyBoundProfile(for event: ProfileBinding.Event) {
        guard
            appState != nil,
            !isLayoutDragInProgress
        else {
            return
        }
        let bindings = profiles.map { profile in
            ProfileBinding.Profile(name: profile.name, displayUUID: profile.displayUUID, spaceUUID: profile.spaceUUID)
        }
        guard
            let name = ProfileBinding.profileToApply(profiles: bindings, event: event, currentProfile: currentProfileName),
            let profile = profiles.first(where: { $0.name == name })
        else {
            return
        }
        logger.notice("Applying the bound layout profile \(name, privacy: .private)")
        apply(profile)
    }
}

extension MenuBarSection.Name {
    /// The section's index in a saved profile.
    var profileIndex: Int {
        switch self {
        case .visible: 0
        case .hidden: 1
        case .alwaysHidden: 2
        }
    }

    /// Creates a section name from its index in a saved profile.
    init?(profileIndex: Int) {
        switch profileIndex {
        case 0: self = .visible
        case 1: self = .hidden
        case 2: self = .alwaysHidden
        default: return nil
        }
    }
}
