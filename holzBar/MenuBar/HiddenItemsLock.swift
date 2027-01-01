//
//  HiddenItemsLock.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import LocalAuthentication
import Observation
import OSLog

/// Asks for Touch ID or the login password before the hidden items are shown, when the user
/// turned the lock on.
///
/// Every way of showing or opening them asks here (``authenticate(returningFocus:then:)``,
/// ``confirm(returningFocus:)``): hover, click, scroll, hotkeys, the Shelf, the search, the
/// command palette, item hotkeys, item hints, groups, Shortcuts, `holzbar://` URLs,
/// AppleScript and the Layout pane. The user's own safety
/// rules do not ask: showing the section when the battery runs low, when the connection is
/// lost, when an automation rule says so and when an item they chose changes. A successful
/// answer opens a grace period of a minute; the screen locking or the Mac sleeping ends it.
///
/// It keeps a bystander at an unlocked Mac from seeing what the hidden items show. It is not
/// a security boundary against the owner: turning the lock off asks too. The setting is local
/// to the Mac and is neither exported nor synced, so a file cannot turn it on or off.
@MainActor
@Observable
final class HiddenItemsLock {
    /// Whether showing the hidden items needs an authentication.
    private(set) var isEnabled = Defaults.bool(forKey: .lockHiddenItems) {
        didSet {
            Defaults.set(isEnabled, forKey: .lockHiddenItems)
        }
    }

    @ObservationIgnored private let logger = Logger(category: "HiddenItemsLock")
    @ObservationIgnored private weak var appState: AppState?
    @ObservationIgnored private var gate = RevealGate()
    @ObservationIgnored private var isAuthenticating = false
    @ObservationIgnored private var observerTasks = [Task<Void, Never>]()
    @ObservationIgnored private var outsideQuiet = OutsidePromptQuiet()
    /// Whether the code running now acts on another app's command.
    @ObservationIgnored private var isActingForAnotherApp = false
    /// Whether the Layout pane may show the hidden items: after an authentication, until the
    /// pane closes, the screen locks or the Mac sleeps.
    private(set) var isLayoutRevealed = false

    /// Whether the Layout pane keeps the hidden items out of sight.
    var hidesLayout: Bool {
        isEnabled && !isLayoutRevealed
    }

    /// Whether showing now needs an authentication.
    var requiresAuthentication: Bool {
        gate.requiresAuthentication(isLockOn: isEnabled, now: .now)
    }

    func performSetup(with appState: AppState) {
        self.appState = appState
        // The grace period ends with the screen lock and with sleep.
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
        ]
        observerTasks = names.map { center, name in
            Task { [weak self] in
                for await _ in center.notifications(named: name) {
                    self?.gate.lock()
                    self?.isLayoutRevealed = false
                }
            }
        }
    }

    /// Turns the lock on, or off after an authentication.
    func setEnabled(_ isOn: Bool) {
        guard isOn != isEnabled else {
            return
        }
        if isOn {
            gate.lock()
            isLayoutRevealed = false
            isEnabled = true
        } else {
            authenticate { [weak self] in
                self?.isEnabled = false
            }
        }
    }

    // MARK: The Layout pane

    /// Shows the hidden items in the Layout pane, after an authentication when one is needed.
    func revealLayout() {
        authenticate { [weak self] in
            self?.isLayoutRevealed = true
        }
    }

    /// Called when the Layout pane opens: within the grace period it shows at once.
    func layoutPaneDidOpen() {
        isLayoutRevealed = !requiresAuthentication
    }

    /// Called when the Layout pane or its window closes.
    func concealLayout() {
        isLayoutRevealed = false
    }

    // MARK: Asking

    /// Runs `body`, which acts on a command of another app (a URL or an Apple event). A
    /// question it raises is not asked again from outside for a while after the user turned
    /// it down (``OutsidePromptQuiet``).
    func actingForAnotherApp(_ body: () -> Void) {
        let before = isActingForAnotherApp
        isActingForAnotherApp = true
        defer {
            isActingForAnotherApp = before
        }
        body()
    }

    /// Runs `proceed` at once when no authentication is needed, or after the user answered.
    /// Nothing runs when the answer is no.
    ///
    /// - Parameter returningFocus: See ``confirm(returningFocus:)``.
    func authenticate(returningFocus: Bool = false, then proceed: @escaping @MainActor () -> Void) {
        guard requiresAuthentication else {
            proceed()
            return
        }
        // Read now: the command that raised the question is over when the task runs.
        let isFromOutside = isActingForAnotherApp
        Task {
            if await confirm(returningFocus: returningFocus, isFromOutside: isFromOutside) {
                proceed()
            }
        }
    }

    /// Whether the hidden items may be shown or opened now: at once when no authentication is
    /// needed, otherwise after the user answered. `false` when the answer is no, or when a
    /// question is open already.
    ///
    /// - Parameter returningFocus: Whether the app the user was in gets the keyboard back
    ///   after the answer (approved or not), so typing goes on without a click. holzBar comes
    ///   to the front for the prompt; a reveal that takes no keys itself (the bar, the Shelf
    ///   opened by the pointer) gives the focus back, a search or the palette keeps it.
    func confirm(returningFocus: Bool = false) async -> Bool {
        await confirm(returningFocus: returningFocus, isFromOutside: isActingForAnotherApp)
    }

    private func confirm(returningFocus: Bool, isFromOutside: Bool) async -> Bool {
        guard requiresAuthentication else {
            return true
        }
        guard !isAuthenticating else {
            return false
        }
        if isFromOutside, !outsideQuiet.allowsPrompt(at: .now) {
            logger.notice("Not asking again: another app's question was turned down just now")
            return false
        }
        isAuthenticating = true
        // The app the user was in, and whether holzBar had no Dock icon. Its name is never
        // logged.
        let current = NSRunningApplication.current
        let previous = returningFocus
            ? NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == current.processIdentifier ? nil : $0 }
            : nil
        let hadNoDockIcon = NSApp.activationPolicy() == .accessory
        appState?.activate(for: .settings)
        let context = LAContext()
        var error: NSError?
        var isApproved = true
        // A Mac that cannot ask (no password set) must not lock the user out.
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            let reason = String(localized: "Show your hidden menu bar items")
            isApproved = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        }
        isAuthenticating = false
        // Before the reveal, so the reveal happens as it does without the lock.
        if let previous {
            giveFocusBack(to: previous, hadNoDockIcon: hadNoDockIcon)
        }
        if isApproved {
            gate.unlock(now: .now)
        } else {
            if isFromOutside {
                outsideQuiet.refused(at: .now)
            }
            logger.notice("The hidden items stay hidden: not authenticated")
        }
        return isApproved
    }

    /// Gives the keyboard back to the app the user was in before the prompt, unless Settings
    /// is open, and takes away the Dock icon the prompt may have brought.
    private func giveFocusBack(to application: NSRunningApplication, hadNoDockIcon: Bool) {
        guard
            let appState,
            !appState.navigationState.isSettingsPresented,
            !application.isTerminated
        else {
            return
        }
        application.activate(from: NSRunningApplication.current)
        if hadNoDockIcon {
            appState.hideDockIconIfUnneeded()
        }
    }
}
