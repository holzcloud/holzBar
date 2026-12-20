//
//  HubModule.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

// This file is the stable interface of the Notch hub, version 1.
//
// Every module of the hub is built against it: Now Playing, the calendar, live activities,
// timers, file drop, display controls, accessory alerts, and the system readouts. It grows
// only by members that come with a default implementation in a protocol extension. Nothing
// here is renamed, removed or re-typed once a module has shipped against it. A module is
// three things: a ``ModuleDescriptor`` in ``ModuleCatalog`` (area notch; its place in the
// list is its tab order), a ``HubModuleRegistration`` in ``HubModules`` and a class that
// conforms to ``HubModuleRuntime``. A module never touches the panel, the module row or the
// geometry, and the hub never imports a module.

import CoreGraphics
import SwiftUI

/// The colour a module wears in the hub: its tab when selected, and its tile.
///
/// The cases map to colours of the theme, so a module cannot bring a colour of its own.
enum HubTint: Sendable {
    /// holzBar's accent, the Overview's and the default.
    case accent
    /// Amber, for clipboard-like modules.
    case amber
    /// Red, for timers and alerts.
    case red
    /// Green, for states that are fine.
    case green
    /// Violet, for modules that need a permission.
    case violet
    /// White at 70 percent, for modules without a colour of their own.
    case neutral

    /// The colour in the hub, which is always dark.
    var color: Color {
        switch self {
        case .accent: HolzBarTheme.Palette.accent
        case .amber: HolzBarTheme.Palette.warning
        case .red: HolzBarTheme.Palette.danger
        case .green: HolzBarTheme.Palette.success
        case .violet: HolzBarTheme.Palette.permission
        case .neutral: HolzBarTheme.Hub.neutral
        }
    }
}

/// A state shown instead of a tile's quiet line, in the colour of the state: a symbol and a
/// word, so the colour never stands alone.
struct HubTileStateLine {
    /// The name of the SF Symbol before the word.
    var symbol: String
    /// The word.
    var text: Text
    /// The colour of the symbol and the word.
    var tint: HubTint
}

/// The lines of a tile's mini curve: the runs of points of the main series and, for a
/// second series such as the upload speed, its own runs (drawn dashed, without an area). Built by
/// ``ReadoutHistory``; kept in memory only.
struct HubTileHistory {
    var primary: [[CurvePoint]]
    var secondary: [[CurvePoint]] = []
}

/// A module's card on the Overview: the same inputs as ``HubWidget``.
struct HubTile {
    /// The name of the SF Symbol inside the ring.
    var symbol: String
    /// What is measured.
    var title: Text
    /// The value, already formatted.
    var value: String
    /// The unit, if any.
    var unit: Text?
    /// One quiet extra line, if any.
    var detail: Text?
    /// The share of the limit from 0 to 1, or `nil` for a state without a level.
    var fraction: Double?
    /// Tells the tiles of one module apart: the hub joins it to the module's identifier. A module
    /// with a single tile leaves it out.
    var key: String?
    /// The ring's colour, when the module decides it (a battery that is nearly empty is red); the
    /// ring follows the fraction otherwise.
    var level: GaugeLevel?
    /// A state shown in place of ``detail``, in its own colour.
    var stateLine: HubTileStateLine?
    /// What VoiceOver reads as the tile's value. A tile that has it is one element with the title
    /// as its label; the others read their texts combined.
    var accessibilityValue: Text?
    /// The tooltip.
    var help: Text?
    /// The last two minutes as a mini curve right of the ring, or `nil` for a tile without one.
    var history: HubTileHistory?

    init(
        symbol: String,
        title: Text,
        value: String,
        unit: Text? = nil,
        detail: Text? = nil,
        fraction: Double? = nil,
        key: String? = nil,
        level: GaugeLevel? = nil,
        stateLine: HubTileStateLine? = nil,
        accessibilityValue: Text? = nil,
        help: Text? = nil,
        history: HubTileHistory? = nil
    ) {
        self.symbol = symbol
        self.title = title
        self.value = value
        self.unit = unit
        self.detail = detail
        self.fraction = fraction
        self.key = key
        self.level = level
        self.stateLine = stateLine
        self.accessibilityValue = accessibilityValue
        self.help = help
        self.history = history
    }
}

/// A module's small status left of the notch in the open hub, such as the time a timer ends.
struct HubStatusPill {
    /// The name of an SF Symbol before the text, if any.
    var symbol: String?
    /// The text, which is short.
    var text: String
    /// What VoiceOver reads instead of the text.
    var accessibilityLabel: Text

    init(symbol: String? = nil, text: String, accessibilityLabel: Text) {
        self.symbol = symbol
        self.text = text
        self.accessibilityLabel = accessibilityLabel
    }
}

/// What a module may ask of the hub. The hub's controller implements it.
@MainActor
protocol HubHost: AnyObject {
    /// Whether the hub is open.
    var isOpen: Bool { get }

    /// The display the hub is open on, or `nil` while it is closed.
    var screenID: CGDirectDisplayID? { get }

    /// Shows the tab of a module, or the Overview for an identifier that has no tab.
    func select(moduleID: String)

    /// Closes the hub.
    func close()

    /// Closes the hub and opens holzBar's Settings at the modules, where the module's settings
    /// are.
    func openSettings(for moduleID: String)

    /// Asks the hub to take the keyboard, so that a text field in a module's body can be typed
    /// into. A module whose body has a text field calls it when the field gains focus. The
    /// hub makes its panel the key window, as it is for a hub opened by its hotkey, without
    /// making holzBar the active app. The default does nothing.
    func takeKeyboard()

    /// Every live activity the hub's modules report now, in catalog order, whichever module
    /// reports it: a running timer is in it as well as a camera in use. The Live activities module
    /// lists them all. The values hold names and labels in memory only; they are never logged.
    /// The default is none.
    var liveActivities: [LiveActivity] { get }
}

extension HubHost {
    func takeKeyboard() {}

    var liveActivities: [LiveActivity] { [] }
}

/// The running part of a hub module.
///
/// The object does not exist until both the hub and the module are switched on, and the hub
/// calls ``shutDown()`` and releases it the moment either goes off (``HubModuleLifecycle``).
/// Everything the module holds lives and dies with it.
@MainActor
protocol HubModuleRuntime: AnyObject {
    /// The identifier of the module's descriptor in ``ModuleCatalog``.
    var moduleID: String { get }

    /// The colour of the module's tab and tile. The default is the accent.
    var tint: HubTint { get }

    /// Whether the module has a button in the module row. The default is `true`.
    var offersTab: Bool { get }

    /// The module's card on the Overview, or `nil` for none. The hub reads it while it draws,
    /// so a tile that reads observable state follows it. The default is `nil`.
    var tile: HubTile? { get }

    /// The module's cards on the Overview, in order; a module may show several (the system
    /// readouts do). The hub reads this and not ``tile``, which stays as the shorthand for a
    /// module with one card: the default is ``tile`` as a list. A module that sets both gets
    /// this one. The default is none.
    var tiles: [HubTile] { get }

    /// The module's status as a pill left of the notch in the open hub, or `nil` for none. Only the
    /// Timers module has one: the other live activities show on the right (``activities``). The
    /// default is `nil`.
    var statusPill: HubStatusPill? { get }

    /// What is going on in the module, as plain values: a download, a camera in use, a timer.
    /// The hub reads it while it is on, with the activities of every other module: the top one
    /// widens the notch while the hub is closed and shows only its symbol and short value, and the
    /// Live activities module lists them all. The runtime keeps it current from observable state,
    /// so the hub follows every change; it does no work for the hub. A file name or an event title
    /// in an activity stays in memory: only the title is read by VoiceOver, and nothing is logged
    /// or stored. The default is none.
    var activities: [LiveActivity] { get }

    /// What the module tells the hub's context, which decides what is in front when the hub opens:
    /// the times of its timed meetings or whether something plays, never a title or a name. The
    /// hub reads it while the hub is on and only from what the module already holds in memory;
    /// the module reads nothing more for it. The default is none.
    var contextSignal: HubContext.Signal? { get }

    /// Whether the module wants the hub to open, on the module's tab, when a file is dragged to
    /// the notch. The hub reads it when the runtimes or this value change, and watches for file
    /// drags only while some runtime answers `true`. The default is `false`.
    var acceptsFileDrags: Bool { get }

    /// The body of the module's tab. The hub calls it only while the hub is open and the tab
    /// is selected. The body is as tall as its content: the hub measures it and the island grows
    /// to that height, down to the bottom of the screen. A body therefore has no vertical scroll
    /// view of its own and does not fill a fixed height; only a body taller than the screen
    /// allows scrolls, in the hub's own scroll view.
    func makeBody(host: any HubHost) -> AnyView

    /// What stays visible below the body, however long the body is: the actions and notices a
    /// user must always be able to reach (Clear all, a reason why the module reads nothing). It
    /// is pinned under the body's scrolling part, takes the height of its content (at most half
    /// of what the screen allows) and counts in the island's height. The body is as tall as its
    /// content without it. The hub calls it while the body is shown. The default is none.
    func makeFooter(host: any HubHost) -> AnyView?

    /// Tells the module that the hub opened or closed, so it can pause cheap work while the
    /// hub is closed. The default does nothing.
    func hubVisibilityDidChange(isOpen: Bool)

    /// Releases every task, observer, timer and byte the module holds. The hub calls it once,
    /// before it drops the object.
    func shutDown()
}

extension HubModuleRuntime {
    var tint: HubTint { .accent }

    var offersTab: Bool { true }

    var tile: HubTile? { nil }

    var tiles: [HubTile] { tile.map { [$0] } ?? [] }

    var statusPill: HubStatusPill? { nil }

    var activities: [LiveActivity] { [] }

    var contextSignal: HubContext.Signal? { nil }

    var acceptsFileDrags: Bool { false }

    func hubVisibilityDidChange(isOpen: Bool) {}

    func makeFooter(host _: any HubHost) -> AnyView? { nil }
}

/// How a hub module is created and configured. One line in ``HubModules/all`` per module.
struct HubModuleRegistration {
    /// The identifier of the module's descriptor in ``ModuleCatalog``.
    var id: String

    /// Creates the runtime. Called when the hub and the module are both on, and not before.
    var makeRuntime: @MainActor (AppState) -> any HubModuleRuntime

    /// The module's settings, shown under its row in the Modules pane while it is on.
    var makeSettings: @MainActor () -> AnyView
}
