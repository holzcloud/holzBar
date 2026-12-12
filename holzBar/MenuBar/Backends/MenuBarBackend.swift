//
//  MenuBarBackend.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa

/// What differs between macOS generations in reading, hit testing, moving and
/// clicking menu bar items.
///
/// `MenuBarItemManager` and `HIDEventManager` ask the backend of the running macOS,
/// chosen once from ``MenuBarBackendKind`` (``MenuBarBackends/current``), instead of
/// branching on the macOS version themselves:
///
/// - ``WindowListBackend``: macOS 14 and 15, the window list and posted events.
/// - ``ServiceBackend26``: macOS 26, the window list with source processes looked up
///   through Accessibility (``SourcePIDCache``).
/// - ``AccessibilityBackend27``: macOS 27, Accessibility; items cannot be moved to another
///   section, but they can be put in order with a synthetic command-drag.
@MainActor
protocol MenuBarBackend: AnyObject {
    /// Whether menu bar items can be moved.
    var canMoveItems: Bool { get }

    /// Whether the Layout pane can put the items of a section in order. The earlier backends
    /// reorder exactly when they can move items; macOS 27 reorders although it cannot move.
    var reordersItems: Bool { get }

    /// Whether the holzBar icon's window tells whether the menu bar is on screen.
    var iconWindowShowsMenuBar: Bool { get }

    /// Notifications, besides launches, space and screen changes, after which the
    /// item list is read again.
    var itemChangeNotifications: [(NotificationCenter, Notification.Name)] { get }

    /// Whether the item list is read again soon after another application becomes active.
    var refreshesAfterApplicationActivation: Bool { get }

    /// When an item was last moved.
    var lastMoveOperationTimestamp: ContinuousClock.Instant? { get }

    /// Prepares the backend at launch.
    func performSetup() async

    /// Returns the menu bar items on the given display, ordered left to right.
    func items(on display: CGDirectDisplayID?, option: MenuBarItem.ListOption) async -> [MenuBarItem]

    /// A value that changes whenever the items on the active space change.
    func itemListSignature() async -> [CGWindowID]

    /// Whether a read of the items with the given signature could now learn more about
    /// them than the last read did, so a refresh reads them again although the signature
    /// is unchanged.
    ///
    /// On macOS 26 the app behind an item is looked up through Accessibility
    /// (``SourcePIDCache``): a lookup that did not finish, or that skipped an app that can
    /// be asked now, is pending. A window that no app claims is not.
    func hasPendingItemLookups(in signature: [CGWindowID]) async -> Bool

    /// Whether the items of these processes may have changed since the last full read. A
    /// backend that cannot tell answers `true`.
    func ownersChanged(_ pids: Set<pid_t>) async -> Bool

    /// Whether the switch to another application can have changed the bar as a whole, so
    /// that it has to be read again. Otherwise asking the activated app is enough. A backend
    /// that cannot tell answers `true`.
    func needsReadAfterActivation(appState: AppState) -> Bool

    /// Called when a refresh found the item list unchanged and did not rebuild the cache,
    /// so work that rides on the refreshes can run anyway.
    func itemListRefreshSkipped()

    /// Builds the item cache from the saved layout, or returns `nil` where the order
    /// of the items on the bar decides their sections.
    func cacheFromLayout(
        items: [MenuBarItem],
        displayID: CGDirectDisplayID?,
        appState: AppState
    ) -> MenuBarItemManager.ItemCache?

    /// Moves an item to the given destination.
    func move(item: MenuBarItem, to destination: MenuBarItemManager.MoveDestination, appState: AppState) async throws

    /// Clicks an item with the given mouse button.
    func click(item: MenuBarItem, with mouseButton: CGMouseButton, appState: AppState) async throws

    /// Whether the given point, in CoreGraphics coordinates, is on a menu bar item.
    func isInsideItem(point: CGPoint, appState: AppState) -> Bool

    /// Whether the given point, in CoreGraphics coordinates, is in the part of the bar
    /// that holds items, including the gaps between them.
    func isInsideItemsArea(point: CGPoint, screen: NSScreen, appState: AppState) -> Bool

    /// Where the run of items on the given screen starts, in CoreGraphics x, from values
    /// already read, or `nil` where the backend does not know it.
    func itemsAreaLeftEdge(on screen: NSScreen, appState: AppState) -> CGFloat?

    /// Creates the tap that lets clicks reach the system items while items are
    /// concealed, where the backend needs one.
    func makeSystemItemClickBridge(appState: AppState) -> (any SystemItemClickBridge)?
}

extension MenuBarBackend {
    var reordersItems: Bool { canMoveItems }

    func ownersChanged(_ pids: Set<pid_t>) async -> Bool { true }

    func needsReadAfterActivation(appState: AppState) -> Bool { true }
}

/// A tap that `HIDEventManager` starts and stops with its other monitors.
@MainActor
protocol SystemItemClickBridge: AnyObject {
    /// Starts the tap.
    func start()

    /// Stops the tap.
    func stop()
}

/// The backend of the running macOS.
@MainActor
enum MenuBarBackends {
    /// The backend for the running macOS, chosen once from ``MenuBarBackendKind/current``.
    static let current: any MenuBarBackend = {
        switch MenuBarBackendKind.current {
        case .windowList:
            return WindowListBackend()
        case .service26:
            if #available(macOS 26.0, *) {
                return ServiceBackend26()
            }
            return WindowListBackend()
        case .accessibility27:
            if #available(macOS 27.0, *) {
                return AccessibilityBackend27()
            }
            return WindowListBackend()
        }
    }()
}
