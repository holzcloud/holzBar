//
//  InputMonitors.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Which input monitors the current settings need.
///
/// Every monitor wakes holzBar for each event of its kind anywhere in the system,
/// so `HIDEventManager` runs only the ones a setting needs. The mouse-moved tap in
/// particular woke holzBar on every mouse move, even with "Show on hover" off.
nonisolated enum InputMonitors {
    /// A kind of input event holzBar can monitor.
    nonisolated enum Kind: Hashable, CaseIterable {
        /// Left and right mouse-down: show on click, smart rehide, the secondary
        /// context menu, the click that pauses show on hover, and the press of a Command-drag
        /// that sets an app's section.
        case mouseDown
        /// Left mouse-up: ends a Command-drag of a menu bar item, which also records the
        /// sections the user arranged, or sets an app's section on macOS 27.
        case mouseUp
        /// Left mouse-dragged: starts a Command-drag of a menu bar item.
        case mouseDragged
        /// Mouse moves (an HID event tap): show on hover.
        case mouseMoved
        /// Scroll wheel: show on scroll.
        case scrollWheel
        /// Left mouse-down, dragged and up as an active tap: a plain drag of an app's menu bar
        /// item moves it (Drag in the Menu Bar, macOS 26 and later).
        case menuBarDrag
        /// Modifier-key changes: tells when ⌘ Command goes down or up, so the mouse monitors of a
        /// Command-drag run only while it can happen.
        case modifierFlags
    }

    /// The settings that decide which monitors run.
    nonisolated struct Settings: Equatable {
        /// Whether the menu bar manager is switched on. While it is off, none of the monitors
        /// that serve its own features run: show on click, hover and scroll, smart rehide, the
        /// secondary context menu, usage counting, recording the arrangement, the section of a
        /// Command-drag and showing all sections on a drag. What a module or the appearance
        /// overlay needs is decided as before.
        var managesMenuBar = true
        var showOnClick = false
        var showOnHover = false
        var showOnScroll = false
        var autoRehide = false
        /// Whether rehiding uses the smart strategy (a click outside the shown items).
        var rehidesSmartly = false
        var secondaryContextMenu = false
        /// Whether the holzBar Shelf is used, which lets clicks keep show on hover going.
        var usesShelf = false
        var showAllSectionsOnUserDrag = false
        /// Whether holzBar saves and restores the section of each item (before macOS 27),
        /// so the end of a Command-drag on the bar must be noticed.
        var savesUserArrangement = false
        /// Whether a Command-drag of an app's item across the holzBar icon sets the app's section
        /// (macOS 27). It needs one mouse-down and one mouse-up per click and no drag monitor,
        /// which would wake holzBar for every drag event in the system.
        var setsSectionOnCommandDrag = false
        /// Whether ⌘ Command is held now. A Command-drag needs its mouse monitors only then.
        var commandHeld = false
        /// Whether a Command-press is armed and its mouse-up is still to come: the mouse-up monitor
        /// stays until it is handled, also when ⌘ Command was released mid-drag.
        var commandDragArmed = false
        /// Whether a Command-drag of a menu bar item has started and its mouse-up is still to come:
        /// the drag monitors stay until it ends, also when ⌘ Command was released mid-drag.
        var menuBarItemDragUnderway = false
        /// Whether a custom menu bar appearance draws overlay panels, which fade while
        /// an item is dragged.
        var hasCustomAppearance = false
        /// Whether the Drag in the Menu Bar module is on and the macOS supports it.
        var dragsWithoutCommand = false
        /// Whether the usage suggestions count clicks on items.
        var countsUsage = false
    }

    /// A screen's frame and the lower edge of its menu bar strip, in AppKit's coordinates.
    nonisolated struct ScreenStrip: Equatable, Sendable {
        let frame: CGRect
        let visibleMaxY: CGFloat
    }

    /// Whether the point lies in the menu bar strip of one of the screens, edges included.
    ///
    /// The bounds are those of the first check of the menu bar's hit test
    /// (`HIDEventManager.isMouseInsideMenuBar`), so the strip is never tighter than it: the top row
    /// of an auto-hidden bar counts.
    static func isInMenuBarStrip(_ point: CGPoint, screens: [ScreenStrip]) -> Bool {
        screens.contains { screen in
            point.x >= screen.frame.minX
                && point.x <= screen.frame.maxX
                && point.y >= screen.visibleMaxY
                && point.y <= screen.frame.maxY
        }
    }

    /// Whether a mouse move can make show on hover do anything. This covers every branch of the
    /// hover handler: showing needs empty menu bar space, which lies in the strip; a pending action
    /// must be able to be cancelled or replaced; and hiding needs the reveal that hover owns.
    static func hoverMayAct(pointerInStrip: Bool, hasPendingAction: Bool, hoverOwnsReveal: Bool) -> Bool {
        pointerInStrip || hasPendingAction || hoverOwnsReveal
    }

    /// Whether the end of a Command-drag on the bar must be noticed, so the sections or the order
    /// the user arranged are saved.
    ///
    /// Where the backend moves items it saves the sections. Where it cannot (macOS 27) only the
    /// restore of the saved order needs the notice: without it the restore would take the user's
    /// own move for an item that was displaced and put it back.
    static func recordsUserArrangement(backendMovesItems: Bool, restoresSavedOrder: Bool) -> Bool {
        backendMovesItems || restoresSavedOrder
    }

    /// The monitors the given settings need.
    static func needed(for requested: Settings) -> Set<Kind> {
        var settings = requested
        if !settings.managesMenuBar {
            settings.showOnClick = false
            settings.showOnHover = false
            settings.showOnScroll = false
            settings.autoRehide = false
            settings.rehidesSmartly = false
            settings.secondaryContextMenu = false
            settings.usesShelf = false
            settings.showAllSectionsOnUserDrag = false
            settings.savesUserArrangement = false
            settings.setsSectionOnCommandDrag = false
            settings.countsUsage = false
        }
        var kinds = Set<Kind>()
        if settings.showOnHover {
            kinds.insert(.mouseMoved)
        }
        if settings.showOnScroll {
            kinds.insert(.scrollWheel)
        }
        let rehidesOnClick = settings.autoRehide && settings.rehidesSmartly
        // Without the Shelf, a click in the menu bar pauses show on hover.
        let hoverPausesOnClick = settings.showOnHover && !settings.usesShelf
        if settings.showOnClick || rehidesOnClick || settings.secondaryContextMenu || hoverPausesOnClick || settings.countsUsage {
            kinds.insert(.mouseDown)
        }
        // An item moves only with ⌘ Command, so a drag without it reaches no handler: the drag
        // monitor, which wakes holzBar for every drag event in the system, runs only while ⌘ Command
        // is held or a Command-drag is under way. The Drag in the Menu Bar module replays drags with
        // a Command flag that no key press announces, so with it on the monitor stays. The mouse-up
        // and modifier-flags monitors, a few events each, run for the whole setting.
        if settings.showAllSectionsOnUserDrag || settings.hasCustomAppearance {
            kinds.insert(.mouseUp)
            kinds.insert(.modifierFlags)
            if settings.commandHeld || settings.menuBarItemDragUnderway || settings.dragsWithoutCommand {
                kinds.insert(.mouseDragged)
            }
        }
        // Only the mouse-up, one event per click: a Command-drag on the bar ends with it.
        if settings.savesUserArrangement {
            kinds.insert(.mouseUp)
        }
        // The press and the release of a Command-drag; the drag itself is not monitored. They run
        // only while ⌘ Command is held and until an armed press has ended; the modifier-flags
        // monitor alone watches for the key.
        if settings.setsSectionOnCommandDrag {
            kinds.insert(.modifierFlags)
            if settings.commandHeld || settings.commandDragArmed {
                kinds.insert(.mouseDown)
                kinds.insert(.mouseUp)
            }
        }
        if settings.dragsWithoutCommand {
            kinds.insert(.menuBarDrag)
        }
        return kinds
    }

    /// Whether the universal click monitor that refreshes the active space is needed.
    ///
    /// A click can change the active space without a notification only when it moves
    /// focus between displays or into or out of a fullscreen space; with one display
    /// and no fullscreen space the space notifications are enough.
    static func needsSpaceClickMonitor(isFullscreenSpace: Bool, screenCount: Int) -> Bool {
        isFullscreenSpace || screenCount > 1
    }
}
