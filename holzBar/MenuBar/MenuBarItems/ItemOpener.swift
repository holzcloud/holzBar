//
//  ItemOpener.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
@preconcurrency import ApplicationServices
import OSLog

/// The one way holzBar opens a menu bar item's menu for the user: the holzBar Shelf, the
/// search, groups, item hotkeys, the item hints and the Shortcuts action all call
/// ``MenuBarItemManager/openItem(_:mouseButton:shelfDisplayID:origin:)``.
extension MenuBarItemManager {
    /// Opens the menu of the given item.
    ///
    /// With "Open hidden items in the menu bar" off, a hidden item is pressed through
    /// Accessibility without being shown; a press blocked by the menu it opened counts as
    /// taken. When the app does not take the press, the item is shown as usual. Otherwise, on macOS 27 the item's application is shown for the click
    /// (`ItemClicker27`); before, an item on screen is clicked and a hidden one is shown for
    /// a moment and clicked.
    ///
    /// - Parameters:
    ///   - item: The item to open.
    ///   - mouseButton: `.left` for the item's menu, `.right` for its secondary menu.
    ///   - shelfDisplayID: The display of the holzBar Shelf the item was clicked in, if any.
    ///   - origin: How the open started: the user's own click (the Shelf, the search) or a
    ///     command (a hotkey, a hint, a group, a Shortcut). A widget keeps the spacing of its
    ///     script for a command.
    func openItem(
        _ item: MenuBarItem,
        mouseButton: CGMouseButton,
        shelfDisplayID: CGDirectDisplayID?,
        origin: ItemOpenOrigin
    ) async {
        // Every open goes through here (the Shelf, the search, the palette, hotkeys, hints,
        // groups and the Shortcuts action), so an item that is not in Visible is opened only
        // once the hidden-items lock allows it.
        if let appState, itemCache.address(for: item.tag)?.section != .visible {
            guard await appState.hiddenItemsLock.confirm(returningFocus: true) else {
                return
            }
        }
        // holzBar runs its own widget's action instead of clicking the bar. A script widget
        // keeps the 30 seconds between two asks for every open that is not the user's own
        // click (`origin`).
        if let appState, appState.usage.isEnabled {
            appState.usage.recordOpen(ofItemWithKey: identityKey(for: item))
        }
        if let appState, appState.widgets.handlesOpen(of: item, mouseButton: mouseButton, origin: origin) {
            return
        }
        // A Dock badges item is holzBar's own too: its click opens its app, never a bar click.
        if DockBadgeItems.handlesOpen(of: item, mouseButton: mouseButton) {
            return
        }
        if
            let appState,
            !appState.settings.advanced.openHiddenItemsInMenuBar,
            isHidden(item, appState: appState)
        {
            if await pressWithoutShowing(item, mouseButton: mouseButton) {
                return
            }
            Logger.default.debug("A hidden item did not take the press, so it is shown")
        }
        if #available(macOS 27.0, *), let appState {
            await ItemClicker27.click(item: item, mouseButton: mouseButton, shelfDisplayID: shelfDisplayID, appState: appState)
            return
        }
        if Bridging.isWindowOnScreen(item.windowID) {
            do {
                try await click(item: item, with: mouseButton)
            } catch {
                Logger.default.error("Error opening menu bar item: \(error, privacy: .private)")
            }
        } else {
            await temporarilyShow(item: item, clickingWith: mouseButton)
        }
    }

    /// Whether the item is hidden now: its application concealed on macOS 27, off screen
    /// before.
    private func isHidden(_ item: MenuBarItem, appState: AppState) -> Bool {
        if #available(macOS 27.0, *) {
            guard let pid = item.sourcePID else {
                return false
            }
            let concealer = appState.concealer27
            // An item of an application MenuBarAgent cannot name is not pressed in place: a press
            // on the concealed item is the path that failed. It goes to `ItemClicker27`, which
            // releases every concealment for the click.
            if concealer.isUnnameable(item.sourceApplication) {
                return false
            }
            return concealer.concealedPIDs.contains(pid)
        }
        return !Bridging.isWindowOnScreen(item.windowID)
    }

    /// Presses a hidden item through Accessibility without showing it.
    ///
    /// The press runs off the main thread and every call to the app waits
    /// ``HiddenItemPress/timeout`` at most, so an app that hangs cannot block holzBar. A
    /// press blocks while the menu it opened is up, so one that ran into the timeout counts
    /// as taken (``HiddenItemPress/isTaken(_:elapsed:timeout:)``).
    ///
    /// - Returns: Whether the app took the press.
    private func pressWithoutShowing(_ item: MenuBarItem, mouseButton: CGMouseButton) async -> Bool {
        let action = mouseButton == .right ? kAXShowMenuAction : kAXPressAction
        let knownElement: AXUIElement? = if #available(macOS 27.0, *) {
            MenuBarItemProvider27.element(forWindowID: item.windowID)
        } else {
            nil
        }
        let pid = item.sourcePID ?? item.ownerPID
        let bounds = item.bounds
        let (result, elapsed): (HiddenItemPress.Result, Duration) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let element = knownElement ?? MenuBarItemManager.extrasMenuBarElement(pid: pid, matching: bounds) else {
                    continuation.resume(returning: (.failed, .zero))
                    return
                }
                AXUIElementSetMessagingTimeout(element, MenuBarItemManager.pressTimeout)
                let clock = ContinuousClock()
                let start = clock.now
                let error = AXUIElementPerformAction(element, action as CFString)
                let elapsed = start.duration(to: clock.now)
                // Back to the global timeout: on macOS 27 the element is the provider's,
                // which other presses and reads share.
                AXUIElementSetMessagingTimeout(element, 0)
                let result: HiddenItemPress.Result = switch error {
                case .success: .success
                case .cannotComplete: .cannotComplete
                default: .failed
                }
                continuation.resume(returning: (result, elapsed))
            }
        }
        if result == .cannotComplete, HiddenItemPress.isTimedOut(elapsed: elapsed) {
            Logger.default.debug("A hidden item's press ran into the timeout, so its menu is taken to be open")
        }
        return HiddenItemPress.isTaken(result, elapsed: elapsed)
    }

    /// ``HiddenItemPress/timeout`` for `AXUIElementSetMessagingTimeout`, in seconds.
    private nonisolated static let pressTimeout = Float(HiddenItemPress.timeout / .seconds(1))

    /// The child of the app's extras menu bar at the item's place (before macOS 27).
    private nonisolated static func extrasMenuBarElement(pid: pid_t, matching bounds: CGRect) -> AXUIElement? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, pressTimeout)
        guard let extrasMenuBar = AXHelpers.extrasMenuBar(for: application) else {
            return nil
        }
        AXUIElementSetMessagingTimeout(extrasMenuBar, pressTimeout)
        return AXHelpers.children(for: extrasMenuBar).first { child in
            AXUIElementSetMessagingTimeout(child, pressTimeout)
            guard let frame = AXHelpers.frame(for: child) else {
                return false
            }
            return abs(frame.minX - bounds.minX) < 2 && abs(frame.width - bounds.width) < 2
        }
    }

    /// The cached item stored under the given identity key, if it is in the menu bar now.
    func item(withIdentityKey stored: String) -> MenuBarItem? {
        let key = storedIdentityKey(stored)
        return itemCache.managedItems.first { item in
            identityKey(for: item) == key
        }
    }

    /// Opens the menu of the item stored under the given identity key (an item's hotkey).
    func openItem(withIdentityKey key: String) {
        guard let item = item(withIdentityKey: key) else {
            Logger.default.notice("The item of a hotkey is not in the menu bar")
            NSSound.beep()
            return
        }
        Task {
            await openItem(item, mouseButton: .left, shelfDisplayID: nil, origin: .command)
        }
    }
}
