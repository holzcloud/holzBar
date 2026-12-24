//
//  ManagerSwitch.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

/// The rules of the switch that turns the menu bar manager part of holzBar off and on.
///
/// While the switch is off, holzBar hides nothing, shows no hiding divider and no Shelf, moves no
/// item by itself and writes no section, order or layout, so the saved layout stays exactly as it
/// was and comes back when the switch is turned on again. The switch is stored on this Mac only.
nonisolated enum ManagerSwitch {
    /// Whether the switch is on for a stored value: nothing stored means on, so an install that
    /// never saw the switch keeps managing the menu bar.
    static func isOn(stored: Bool?) -> Bool {
        stored ?? true
    }

    /// The concealment target to apply on macOS 27: always empty while the switch is off,
    /// otherwise `sets` unchanged. The concealer asks it in the one place that builds the target.
    static func target(_ sets: [Set<String>], isOn: Bool) -> [Set<String>] {
        isOn ? sets : []
    }

    /// Whether a section divider belongs in the menu bar. Both dividers are out while the switch
    /// is off; with it on the hidden divider is always there and the always-hidden divider follows
    /// its own setting. The control item asks it when it adds or removes itself.
    static func dividerBelongsInMenuBar(isAlwaysHidden: Bool, alwaysHiddenEnabled: Bool, isOn: Bool) -> Bool {
        guard isOn else {
            return false
        }
        return isAlwaysHidden ? alwaysHiddenEnabled : true
    }

    /// Whether the Shelf is used: never while the switch is off, otherwise what the user asked.
    /// The general settings ask it for `usesShelf`.
    static func usesShelf(requested: Bool, isOn: Bool) -> Bool {
        isOn && requested
    }

    /// Whether holzBar may move an item by itself or write a section, order or layout: automatic
    /// moves, restores, reconciliations, saves and the automatic placement of new items ask it,
    /// and all of them wait while the switch is off.
    static func allowsAutomaticLayoutWork(isOn: Bool) -> Bool {
        isOn
    }

    /// Whether holzBar sets itself up at launch without the permissions window. With the switch
    /// on that is the case unless a required permission is missing; with it off nothing asks
    /// for a permission, so the setup always goes ahead. The app delegate asks it at launch.
    static func launchSetsUp(isOn: Bool, permissionsAreMissing: Bool) -> Bool {
        isOn ? !permissionsAreMissing : true
    }

    /// Whether the one-second check for Accessibility starts again when holzBar becomes active.
    /// It does only while the switch is on; a module that asks for the permission starts its own
    /// bounded check. The permissions manager asks it on activation.
    static func pollsForAccessibility(isOn: Bool) -> Bool {
        isOn
    }

    /// Whether any input monitor or event tap may run. With the switch on they run as they
    /// always did; with it off only once Accessibility is granted, which a module asked for, so
    /// that creating a tap never makes macOS ask for access on the manager's behalf. The input
    /// manager asks it whenever it re-decides the monitors.
    static func monitorsMayRun(isOn: Bool, hasAccessibility: Bool) -> Bool {
        isOn || hasAccessibility
    }

    /// What a left click on holzBar's icon does.
    nonisolated enum IconClick: Equatable {
        /// Show or hide the section, as the icon always did.
        case toggleSection
        /// Open the hub.
        case openHub
        /// Show the menu, which offers Settings.
        case showMenu
    }

    /// What a left click on the icon does: with the switch on it toggles the section; with it off
    /// there is nothing to hide, so it opens the hub, or the menu when the hub module is off.
    /// The control item asks it on a click.
    static func iconClick(isOn: Bool, hubIsActive: Bool) -> IconClick {
        guard !isOn else {
            return .toggleSection
        }
        return hubIsActive ? .openHub : .showMenu
    }

    /// Whether the icon's menu offers the commands of the manager: arranging, searching, the
    /// sections, profiles, restart and pause. Settings and Quit are always there. The control item
    /// asks it when it builds the menu.
    static func menuOffersSectionCommands(isOn: Bool) -> Bool {
        isOn
    }
}
