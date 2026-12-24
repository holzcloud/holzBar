//
//  OrderRestore27.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics
import Foundation
import OSLog

/// Puts the items of the bar back in the saved order on macOS 27, when macOS or an app moved
/// them.
///
/// This is the side of ``OrderRestoreGuard`` that reads, acts and waits: the guard decides, this
/// class hands it the state of the Mac, plans the moves from the saved order (``ItemOrder/plan(current:wanted:)``,
/// one section at a time, so an item never goes into another section) and makes them one at a
/// time with ``ItemReorderer27``. It exists only while the setting is on and the menu bar is
/// managed. It reacts to events (a read of the bar, a settle after a wake or a display change,
/// Layout opening or closing, the end of a drag) and arms at most one one-shot wait, for the
/// instant the guard names; each evaluation replaces it. No timer, no polling.
///
/// It plans only over the items on the bar: an app that macOS conceals reports none, so a pass
/// never needs a section revealed and never reveals one itself.
///
/// Nothing here reaches a log line but counts and fixed words: item and app names stay in memory.
@available(macOS 27.0, *)
@MainActor
final class OrderRestore27 {
    /// One planned move: the item, the step of the plan and the item it goes next to.
    private struct PlannedMove {
        let item: MenuBarItem
        let step: ItemOrder.Step
        let anchor: MenuBarItem

        var destination: MenuBarItemManager.MoveDestination {
            switch step.anchor {
            case .after: .rightOfItem(anchor)
            case .before: .leftOfItem(anchor)
            }
        }
    }

    /// How a pass ended.
    private struct PassEnd {
        var moved = 0
        var refused = 0
        var isInterrupted = false
        var hasFailed = false
    }

    /// What the observation watches: a change of either evaluates the guard again.
    private struct Watched: Equatable {
        var isLayoutOpen: Bool
        var isDragging: Bool

        static let idle = Watched(isLayoutOpen: false, isDragging: false)
    }

    /// How long a wait for a mouse button, or for another run of the reorderer, lasts before the
    /// next look; they have no event of their own.
    private static let recheck = Duration.seconds(5)

    private weak var appState: AppState?
    private var restoreGuard = OrderRestoreGuard()
    private var isStarted = false
    private var lastBarOrder: [String]?
    /// Whether the last read of the bar showed a move that is still to make.
    private var hasWork = false
    private var loop: ObservationLoop?
    private var wasDragging = false
    private var passTask: Task<Void, Never>?
    /// The one one-shot wait; each evaluation replaces it.
    private var wakeTask: Task<Void, Never>?
    private let logger = Logger(category: "OrderRestore27")

    init(appState: AppState?) {
        self.appState = appState
    }

    /// Starts reacting to events, with the guard reset.
    func start() {
        guard !isStarted else {
            return
        }
        isStarted = true
        restoreGuard.reset()
        lastBarOrder = nil
        hasWork = false
        wasDragging = appState?.isDraggingMenuBarItem ?? false
        loop = ObservationLoop.observe({ [weak self] in
            self?.watched() ?? Watched.idle
        }, onChange: { [weak self] watched in
            self?.watchedDidChange(watched)
        })
    }

    /// Stops: a pass in progress is cancelled (the reorderer releases the button and puts the
    /// pointer back), the wait is dropped and the guard is reset.
    func stop() {
        isStarted = false
        loop?.cancel()
        loop = nil
        passTask?.cancel()
        passTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        restoreGuard.reset()
        lastBarOrder = nil
        hasWork = false
    }

    // MARK: - Events

    /// The user arranged something: a drag, a drop in Layout, an applied arrangement.
    func noteUserArrangement() {
        guard isStarted else {
            return
        }
        restoreGuard.noteUserArrangement(at: .now)
    }

    /// Reads what the observation watches, which registers the observation too: the Layout pane
    /// opening or closing, and a drag on the bar starting or ending.
    private func watched() -> Watched {
        guard let appState else {
            return Watched.idle
        }
        let navigation = appState.navigationState
        return Watched(
            isLayoutOpen: navigation.isSettingsPresented && navigation.settingsNavigationIdentifier == .menuBarLayout,
            isDragging: appState.isDraggingMenuBarItem
        )
    }

    /// Layout opened or closed, or a drag started or ended. The end of a drag is an arrangement of
    /// the user, which holds the restore until it is saved and for a while after.
    private func watchedDidChange(_ watched: Watched) {
        if wasDragging, !watched.isDragging {
            noteUserArrangement()
        }
        wasDragging = watched.isDragging
        evaluate()
    }

    /// A read of the bar finished with the saved layout in the cache: notes whether the order on
    /// the bar changed and whether a move is to make, and evaluates when one is.
    func barWasRead(items: [MenuBarItem]) {
        guard isStarted else {
            return
        }
        let candidates = candidates(in: items)
        let order = candidates.map(\.key)
        if lastBarOrder != order {
            restoreGuard.noteBarChange(at: .now)
        }
        lastBarOrder = order
        let steps = plan(from: candidates).map(\.step)
        hasWork = !restoreGuard.filter(steps, at: .now).isEmpty
        if hasWork {
            evaluate()
        }
    }

    /// Asks the guard whether a pass may start now and acts: starts one, arms one wait, or waits
    /// for the next event.
    func evaluate() {
        wakeTask?.cancel()
        wakeTask = nil
        guard isStarted, hasWork, passTask == nil, let appState else {
            return
        }
        guard appState.permissions.accessibility.hasPermission, !ItemReorderer27.isBlockedThisSession else {
            return
        }
        if ItemReorderer27.isRunning {
            arm(after: Self.recheck)
            return
        }
        switch restoreGuard.verdict(conditions(appState), at: .now) {
        case .go:
            startPass()
        case let .wait(reason, end):
            logger.debug("Restore waits: \(reason.rawValue, privacy: .public)")
            arm(at: end)
        case let .stopped(reason):
            logger.debug("Restore stopped: \(reason.rawValue, privacy: .public)")
            if reason == .buttonDown {
                arm(after: Self.recheck)
            }
        }
    }

    // MARK: - Waiting

    private func arm(after delay: Duration) {
        arm(at: .now + delay)
    }

    /// Arms the one one-shot wait: at the instant, the guard is asked again.
    private func arm(at instant: ContinuousClock.Instant) {
        wakeTask = Task { [weak self] in
            try? await Task.sleep(until: instant, tolerance: .milliseconds(200), clock: .continuous)
            guard !Task.isCancelled else {
                return
            }
            self?.evaluate()
        }
    }

    /// What the guard needs to know at this moment.
    private func conditions(_ appState: AppState) -> OrderRestoreGuard.Conditions {
        let monitor = appState.systemActivityMonitor
        return OrderRestoreGuard.Conditions(
            isSupported: true,
            settingIsOn: appState.settings.general.restoresItemOrder,
            managerIsOn: appState.itemManager.allowsAutomaticLayoutWork,
            hasPendingOrderSave: appState.itemManager.needsOrderSave,
            isSettled: monitor.isSettled && !monitor.isPaused,
            isDragging: appState.isDraggingMenuBarItem,
            buttonIsDown: MouseHelpers.isButtonPressed()
        )
    }

    // MARK: - Planning

    /// The items of the bar that take part in the order, left to right, each with its identity
    /// key. The same exclusions as the saved order (control items, items of a UUID namespace,
    /// temporarily shown items, items that still carry a launch title), and the items macOS holds
    /// or that cannot be dragged; an item that is not on screen is not there to move.
    private func candidates(in items: [MenuBarItem]) -> [(item: MenuBarItem, key: String)] {
        guard let manager = appState?.itemManager else {
            return []
        }
        let keys = manager.identityKeys(for: items)
        return items
            .filter {
                OrderRestorePlan.takesPart(
                    isOnScreen: $0.isOnScreen,
                    isControlItem: $0.isControlItem,
                    isInUUIDNamespace: $0.tag.namespace.isUUID,
                    isHeldByMacOS: $0.isHeldByMacOS,
                    isTemporarilyShown: manager.isTemporarilyShown($0),
                    isProvisionalPlaceholder: manager.isProvisionalPlaceholder($0)
                )
            }
            .sorted { $0.bounds.minX < $1.bounds.minX }
            .compactMap { item in keys[item.windowID].map { (item, $0) } }
    }

    /// The moves that bring each section into the saved order, with as few as possible. A
    /// section is compared with the saved order alone, so an anchor never lies in another section.
    private func plan(from candidates: [(item: MenuBarItem, key: String)]) -> [PlannedMove] {
        guard let manager = appState?.itemManager, let saved = manager.savedItemOrder() else {
            return []
        }
        let entries = candidates.map { candidate in
            (key: candidate.key, section: manager.itemCache.address(for: candidate.item.tag)?.section)
        }
        let steps = OrderRestorePlan.steps(entries: entries, sectionOrder: MenuBarSection.Name.allCases, saved: saved)
        var itemsByKey = [MenuBarSection.Name: [String: MenuBarItem]]()
        for (candidate, entry) in zip(candidates, entries) {
            if let section = entry.section, itemsByKey[section]?[candidate.key] == nil {
                itemsByKey[section, default: [:]][candidate.key] = candidate.item
            }
        }
        return steps.compactMap { section, step in
            let anchorKey = switch step.anchor {
            case .after(let key), .before(let key): key
            }
            guard let item = itemsByKey[section]?[step.key], let anchor = itemsByKey[section]?[anchorKey] else {
                return nil
            }
            return PlannedMove(item: item, step: step, anchor: anchor)
        }
    }

    // MARK: - A pass

    private func startPass() {
        passTask = Task { [weak self] in
            let again = await self?.runPass() ?? false
            guard !Task.isCancelled, let self else {
                return
            }
            passTask = nil
            if again {
                evaluate()
            }
        }
    }

    /// Reads the bar once, plans again, and makes the moves the guard allows, one after the other.
    ///
    /// - Returns: Whether the guard should be asked again: a move landed (the bar is read anew
    ///   first), the user was busy or the pass failed. A pass that finds nothing ends here.
    private func runPass() async -> Bool {
        guard let appState else {
            return false
        }
        let started = ContinuousClock.now
        let read = await MenuBarItemProvider27.items()
        guard !Task.isCancelled else {
            return false
        }
        let moves = plan(from: candidates(in: read))
        let allowed = restoreGuard.filter(moves.map(\.step), at: started)
        guard !allowed.isEmpty else {
            hasWork = false
            restoreGuard.recordPass(failed: false, at: started)
            logger.debug("Restore pass found nothing to move")
            return false
        }
        var end = PassEnd()
        for step in allowed {
            guard let move = moves.first(where: { $0.step == step }) else {
                continue
            }
            guard mayContinue(after: end) else {
                end.isInterrupted = true
                break
            }
            do {
                try await ItemReorderer27.move(
                    move.item,
                    to: move.destination,
                    appState: appState,
                    requiresRevealedBar: false
                )
                restoreGuard.recordMove(key: step.key, at: .now)
                end.moved += 1
            } catch MenuBarItemManager.EventError.userInputNotPaused {
                end.isInterrupted = true
                break
            } catch MenuBarItemManager.EventError.itemNotMovable, MenuBarItemManager.EventError.itemBlockedByFixedItem {
                end.refused += 1
            } catch {
                end.hasFailed = true
                break
            }
        }
        guard !Task.isCancelled else {
            return false
        }
        finish(end, at: .now)
        if end.moved > 0 {
            _ = await appState.itemManager.cacheItemsRegardless()
        }
        return !Task.isCancelled
            && OrderRestorePlan.asksAgain(moved: end.moved, isInterrupted: end.isInterrupted, hasFailed: end.hasFailed)
    }

    /// Whether the pass may go on after the moves so far (``OrderRestorePlan/mayContinue(movesTried:verdict:)``).
    private func mayContinue(after end: PassEnd) -> Bool {
        guard let appState else {
            return false
        }
        return OrderRestorePlan.mayContinue(movesTried: end.moved + end.refused) {
            restoreGuard.verdict(conditions(appState), at: .now)
        }
    }

    /// Counts the pass in the guard: a failure when a move failed or every move was refused, an
    /// interruption when the user was busy, a good pass otherwise.
    private func finish(_ end: PassEnd, at now: ContinuousClock.Instant) {
        switch OrderRestorePlan.outcome(
            moved: end.moved,
            refused: end.refused,
            isInterrupted: end.isInterrupted,
            hasFailed: end.hasFailed
        ) {
        case .failed: restoreGuard.recordPass(failed: true, at: now)
        case .interrupted: restoreGuard.recordInterruptedPass(at: now)
        case .good: restoreGuard.recordPass(failed: false, at: now)
        }
        logger.info(
            """
            Restore pass: moved \(end.moved, privacy: .public), refused \(end.refused, privacy: .public), \
            interrupted \(end.isInterrupted, privacy: .public), failed \(end.hasFailed, privacy: .public)
            """
        )
    }
}
