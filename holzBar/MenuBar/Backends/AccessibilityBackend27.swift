//
//  AccessibilityBackend27.swift
//  holzBar
//
//  Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
//
//  SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa

/// The menu bar backend of macOS 27.
///
/// MenuBarAgent draws the items without WindowServer windows, so they are read,
/// hit tested and clicked through Accessibility (``MenuBarItemProvider27``,
/// ``ItemHitTest27``, ``ItemClicker27``). They cannot be hidden by moving them: the saved
/// layout decides their sections, and concealment hides them. They can be put in order, though:
/// ``ItemReorderer27`` drags one next to another the way a user does with ⌘ held.
@available(macOS 27.0, *)
@MainActor
final class AccessibilityBackend27: MenuBarBackend {
    /// Notices item changes of the processes that own items.
    private let itemChangeObserver = ItemChangeObserver27()

    /// Items cannot be moved between sections. This capability also switches off the section
    /// restore, the Shelf's ordering and the saved arrangement, which must stay off on macOS 27,
    /// so it stays `false`; putting items in order has its own capability, ``reordersItems``.
    var canMoveItems: Bool { false }

    /// ``ItemReorderer27`` puts the items of a section in order with a command-drag.
    var reordersItems: Bool { true }

    /// On macOS 27 the icon's window is only a placeholder, and its frame says nothing
    /// about the menu bar (measured past a display's left edge, below its bottom, and
    /// with no height).
    var iconWindowShowsMenuBar: Bool { false }

    var itemChangeNotifications: [(NotificationCenter, Notification.Name)] {
        [(NotificationCenter.default, .menuBarItemsMayHaveChanged27)]
    }

    /// Accessibility reports frames only for the active menu bar, so the items are read
    /// again soon after it moves to another display.
    var refreshesAfterApplicationActivation: Bool { true }

    var lastMoveOperationTimestamp: ContinuousClock.Instant? { nil }

    /// There are no item windows: bounds come from Accessibility, and the owning
    /// process is known directly, without a source-PID lookup.
    func performSetup() async {
        Bridging.setSyntheticWindowBoundsProvider { MenuBarItemProvider27.currentBounds(for: $0) }
    }

    func items(on display: CGDirectDisplayID?, option: MenuBarItem.ListOption) async -> [MenuBarItem] {
        // Accessibility only describes the display with the active menu bar.
        if let display, display != Bridging.getActiveMenuBarDisplayID() {
            return []
        }
        let items = await MenuBarItemProvider27.items()
        return option.contains(.onScreen) ? items.filter(\.isOnScreen) : items
    }

    /// There is no item window list. A reorder keeps the synthetic identifiers, so the
    /// signature also carries each item's position.
    func itemListSignature() async -> [CGWindowID] {
        let items = await MenuBarItemProvider27.items(markingChangesSeen: true)
        return items.map { item in
            // A conversion that cannot trap, whatever position the item's process reports,
            // and that truncates like the `Int(_:)` before it, so signatures stay as they were.
            let minX = Int32(exactly: item.bounds.minX.rounded(.towardZero)) ?? 0
            return item.windowID &+ UInt32(bitPattern: minX)
        }
    }

    /// Each item comes from its own process's Accessibility elements, so nothing is looked up.
    func hasPendingItemLookups(in signature: [CGWindowID]) async -> Bool {
        false
    }

    /// Each item comes from its owner, so the owners can be asked alone.
    func ownersChanged(_ pids: Set<pid_t>) async -> Bool {
        await MenuBarItemProvider27.ownersChanged(pids)
    }

    /// The whole bar is read only when the switch can have changed it (``ActivationReadCheck``).
    func needsReadAfterActivation(appState: AppState) -> Bool {
        let activeDisplayID = Bridging.getActiveMenuBarDisplayID()
        let menuFrame = NSScreen.screens
            .first { $0.displayID == activeDisplayID }
            .flatMap { appState.applicationMenuFrames.frame(for: $0) }
        return ActivationReadCheck.needsRead(
            lastRead: MenuBarItemProvider27.activationSnapshot(),
            activeDisplayID: activeDisplayID,
            applicationMenuMaxX: menuFrame.map { Double($0.maxX) }
        )
    }

    /// Owners whose observer registration failed are tried again once their pause is over,
    /// also while the item list stays the same.
    func itemListRefreshSkipped() {
        itemChangeObserver.retryDueRegistrations()
    }

    /// The saved layout, not the order on the bar, places items in sections, so holzBar's
    /// dividers are not needed. Accessibility reports them only on the display holzBar
    /// launched on, and requiring them emptied the cache on the other display. An upgrade
    /// from an earlier macOS arrives with its sections in the bar's order and nowhere else,
    /// so the first readable bar is where they come from.
    func cacheFromLayout(
        items: [MenuBarItem],
        displayID: CGDirectDisplayID?,
        appState: AppState
    ) -> MenuBarItemManager.ItemCache? {
        // A system Live Activity is never hidden, counted, moved or listed (``LiveActivityItem``):
        // the read keeps it for geometry and launch graces, and for hover hit-testing, but
        // no section, cache or saved layout ever holds it.
        let known = Set(SystemItem27.allCases.map(\.accessibilityIdentifier))
        let (managed, liveActivities) = Self.splitLiveActivities(items, known: known)
        liveActivityFrames = liveActivities.map { item in
            ItemHitTest27.Item(frame: item.bounds, ownerPID: item.ownerPID, isOnScreen: item.isOnScreen)
        }
        appState.concealer27.noteLiveActivityOwners(LiveActivityItem.unconcealableOwners(
            items: items.map { (ownerBundleID: $0.tag.namespace.description, identifier: $0.tag.title) },
            knownSystemIdentifiers: known
        ))
        // Observe the processes that own items now; observers of quit ones go.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        itemChangeObserver.observe(owners: Set(items.map(\.ownerPID).filter { $0 != ownPID }))
        // An application that launched while concealed is concealed once its item exists.
        appState.concealer27.itemsAppeared(bundleIDs: Set(items.map { $0.tag.namespace.description }))
        appState.concealer27.seedLayoutIfNeeded(items: managed)
        appState.concealer27.placeNewApplications(items: managed)
        // The state of the system's overflow control comes from the same read that becomes the item cache.
        appState.concealer27.noteNativeOverflow(items: items, displayID: displayID)
        // macOS 27.2 reports no items at all while its overflow control folds them away, so the
        // ones read earlier stay listed, not drawn, in their saved sections (Layout, Shelf).
        let folded = displayID == Bridging.getActiveMenuBarDisplayID() ? MenuBarItemProvider27.foldedItems() : []
        let managedFolded = Self.splitLiveActivities(folded, known: known).managed
        return appState.concealer27.cacheFromSavedLayout(items: managed + managedFolded, displayID: displayID)
    }

    /// The frames of the Live Activities of the last read, for hover hit-testing: hovering over
    /// one is hovering over an item.
    private var liveActivityFrames = [ItemHitTest27.Item]()

    /// Splits a read into the items holzBar manages and the Live Activities it leaves alone.
    private static func splitLiveActivities(
        _ items: [MenuBarItem],
        known: Set<String>
    ) -> (managed: [MenuBarItem], liveActivities: [MenuBarItem]) {
        var managed = [MenuBarItem]()
        var liveActivities = [MenuBarItem]()
        for item in items {
            if LiveActivityItem.isLiveActivity(
                ownerBundleID: item.tag.namespace.description,
                identifier: item.tag.title,
                knownSystemIdentifiers: known
            ) {
                liveActivities.append(item)
            } else {
                managed.append(item)
            }
        }
        return (managed, liveActivities)
    }

    /// Puts an item next to another one with a synthetic command-drag (``ItemReorderer27``).
    /// macOS 27 sends no notification for a reorder, so the cache is read again afterwards.
    func move(item: MenuBarItem, to destination: MenuBarItemManager.MoveDestination, appState: AppState) async throws {
        try await ItemReorderer27.move(item, to: destination, appState: appState)
        await appState.itemManager.cacheItemsRegardless()
    }

    func click(item: MenuBarItem, with mouseButton: CGMouseButton, appState: AppState) async throws {
        await ItemClicker27.click(item: item, mouseButton: mouseButton, shelfDisplayID: nil, appState: appState)
    }

    func isInsideItem(point: CGPoint, appState: AppState) -> Bool {
        ItemHitTest27.isInsideItem(
            point: point,
            items: hitTestItems(appState: appState),
            concealedPIDs: appState.concealer27.concealedPIDs,
            systemFrames: systemFrames(),
            drawnFramesOnDisplay: drawnFrames(at: point)
        )
    }

    func isInsideItemsArea(point: CGPoint, screen: NSScreen, appState: AppState) -> Bool {
        ItemHitTest27.isInsideItemsArea(
            point: point,
            displayBounds: CGDisplayBounds(screen.displayID),
            items: hitTestItems(appState: appState),
            concealedPIDs: appState.concealer27.concealedPIDs,
            systemFrames: systemFrames(),
            rememberedLeftEdge: MenuBarItemProvider27.leftEdge(for: screen.displayID),
            drawnFramesOnDisplay: MenuBarItemProvider27.drawnFrames(for: screen.displayID)
        )
    }

    /// The edge of the items area as the split shape draws it (`SplitShape27`), from the
    /// cache and the last read: no Accessibility call, so the overlay can ask while it draws.
    func itemsAreaLeftEdge(on screen: NSScreen, appState: AppState) -> CGFloat? {
        SplitShape27.leftEdge(
            displayBounds: CGDisplayBounds(screen.displayID),
            items: hitTestItems(appState: appState),
            concealedPIDs: appState.concealer27.concealedPIDs,
            systemFrames: systemFrames(),
            rememberedLeftEdge: MenuBarItemProvider27.leftEdge(for: screen.displayID),
            drawnFramesOnDisplay: MenuBarItemProvider27.drawnFrames(for: screen.displayID)
        )
    }

    func makeSystemItemClickBridge(appState: AppState) -> (any SystemItemClickBridge)? {
        SystemItemClickBridge27(appState: appState)
    }

    /// The cached items, as `ItemHitTest27` takes them.
    ///
    /// A stand-in icon is holzBar's own item that the provider never reads, so its frame is added
    /// here: a click on it lies inside the items area and never counts as one on the empty bar.
    private func hitTestItems(appState: AppState) -> [ItemHitTest27.Item] {
        var items = appState.itemManager.itemCache.managedItems.map { item in
            ItemHitTest27.Item(frame: item.bounds, ownerPID: item.ownerPID, isOnScreen: item.isOnScreen)
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        items += liveActivityFrames
        items += appState.standInFrames27().map { frame in
            ItemHitTest27.Item(frame: frame, ownerPID: ownPID, isOnScreen: true)
        }
        return items
    }

    /// The frames MenuBarAgent draws on the display under the point, when that display's bar
    /// is not active (`ItemHitTest27`).
    private func drawnFrames(at point: CGPoint) -> [CGRect] {
        var displayID = CGDirectDisplayID(0)
        var matches: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &displayID, &matches)
        return matches > 0 ? MenuBarItemProvider27.drawnFrames(for: displayID) : []
    }

    /// The frames of the system items and the overflow button, from the last read.
    private func systemFrames() -> [CGRect] {
        MenuBarItemProvider27.systemItemFrames() + [MenuBarItemProvider27.overflowButtonFrame()].compactMap { $0 }
    }
}
