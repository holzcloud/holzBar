// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("ModuleCatalog")
struct ModuleCatalogTests {
    private func module(
        _ id: String,
        area: ModuleArea = .notch,
        permission: ModulePermission? = nil
    ) -> ModuleDescriptor {
        ModuleDescriptor(
            id: id,
            area: area,
            symbol: "star",
            titleKey: "\(id).title",
            summaryKey: "\(id).summary",
            permission: permission
        )
    }

    @Test("The shipped catalog keeps its own rules")
    func shippedCatalogIsValid() {
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
    }

    @Test("Widgets is an optional menu bar module without a permission")
    func widgetsModule() throws {
        let widgets = try #require(ModuleCatalog.all.first { $0.id == "widgets" })
        #expect(widgets.area == .menuBar)
        #expect(widgets.permission == nil)
        #expect(widgets.symbol == "clock")
        #expect(widgets.titleKey == "Widgets")
        #expect(ModuleCatalog.modules(in: .menuBar).first == widgets)
        // Off until the user switches it on; a switch that was turned on survives a relaunch.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["widgets"], knownTo: ModuleCatalog.all) == ["widgets"])
    }

    @Test("Drag in the Menu Bar is an optional menu bar module without a permission")
    func menuBarDragModule() throws {
        let drag = try #require(ModuleCatalog.all.first { $0.id == "menu-bar-drag" })
        #expect(drag.area == .menuBar)
        #expect(drag.permission == nil)
        #expect(drag.symbol == "arrow.left.arrow.right")
        #expect(drag.isPreview)
        #expect(drag.titleKey == "Drag in the Menu Bar")
        #expect(ModuleCatalog.modules(in: .menuBar).map(\.id) == ["widgets", "menu-bar-drag", "apple-items", "dock-badges"])
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["menu-bar-drag"], knownTo: ModuleCatalog.all) == ["menu-bar-drag"])
    }

    @Test("Apple Items is an optional menu bar module without a permission")
    func appleItemsModule() throws {
        let appleItems = try #require(ModuleCatalog.all.first { $0.id == "apple-items" })
        #expect(appleItems.area == .menuBar)
        #expect(appleItems.permission == nil)
        #expect(appleItems.symbol == "menubar.rectangle")
        #expect(appleItems.titleKey == "Apple Items")
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["apple-items"], knownTo: ModuleCatalog.all) == ["apple-items"])
        #expect(!appleItems.isPreview)
    }

    @Test("Dock badges is a preview module of the menu bar area after Apple Items, off by default, needing Accessibility")
    func dockBadgesDescriptor() throws {
        let module = try #require(ModuleCatalog.all.first { $0.id == "dock-badges" })
        #expect(module.area == .menuBar)
        #expect(module.symbol == "app.badge")
        #expect(module.titleKey == "Dock badges")
        #expect(module.summaryKey == "Shows the badge counts of apps in your Dock as menu bar items.")
        #expect(module.permission == .accessibility)
        #expect(module.isPreview)
        let menuBar = ModuleCatalog.modules(in: .menuBar).map(\.id)
        #expect(Array(menuBar.suffix(2)) == ["apple-items", "dock-badges"])
        // Off until the user switches it on; a switch that was turned on survives a relaunch.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["dock-badges"], knownTo: ModuleCatalog.all) == ["dock-badges"])
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
    }

    @Test("The Notch hub is an optional module of the notch area without a permission")
    func notchHubModule() throws {
        let hub = try #require(ModuleCatalog.all.first { $0.id == "notch-hub" })
        #expect(hub.area == .notch)
        #expect(hub.permission == nil)
        #expect(hub.symbol == "capsule.tophalf.filled")
        #expect(hub.titleKey == "Notch hub")
        #expect(ModuleCatalog.modules(in: .notch).first == hub)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["notch-hub"], knownTo: ModuleCatalog.all) == ["notch-hub"])
        // Tested on a Mac, so no Preview badge.
        #expect(!hub.isPreview)
    }

    @Test("Timers is a module of the notch area without a permission, after the hub")
    func timersModule() throws {
        let timers = try #require(ModuleCatalog.all.first { $0.id == "timers" })
        #expect(timers.area == .notch)
        #expect(timers.permission == nil)
        #expect(!timers.isPreview)
        #expect(timers.symbol == "timer")
        #expect(timers.titleKey == "Timers")
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let hubIndex = try #require(notch.firstIndex(of: "notch-hub"))
        let timersIndex = try #require(notch.firstIndex(of: "timers"))
        #expect(hubIndex < timersIndex)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["timers"], knownTo: ModuleCatalog.all) == ["timers"])
    }

    @Test("Calendar is a module of the notch area that asks for the Calendar permission, after Timers")
    func calendarModule() throws {
        let calendar = try #require(ModuleCatalog.all.first { $0.id == "calendar" })
        #expect(calendar.area == .notch)
        #expect(calendar.permission == .calendar)
        #expect(!calendar.isPreview)
        #expect(calendar.symbol == "calendar")
        #expect(calendar.titleKey == "Calendar")
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let timersIndex = try #require(notch.firstIndex(of: "timers"))
        let calendarIndex = try #require(notch.firstIndex(of: "calendar"))
        #expect(timersIndex < calendarIndex)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["calendar"], knownTo: ModuleCatalog.all) == ["calendar"])
    }

    @Test("Live activities is a module of the notch area without a permission, after Calendar")
    func liveActivitiesModule() throws {
        let live = try #require(ModuleCatalog.all.first { $0.id == "live-activities" })
        #expect(live.area == .notch)
        #expect(live.permission == nil)
        #expect(!live.isPreview)
        #expect(live.symbol == "waveform")
        #expect(live.titleKey == "Live activities")
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let calendarIndex = try #require(notch.firstIndex(of: "calendar"))
        let liveIndex = try #require(notch.firstIndex(of: "live-activities"))
        #expect(calendarIndex < liveIndex)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["live-activities"], knownTo: ModuleCatalog.all) == ["live-activities"])
    }

    @Test("File drop is a module of the notch area without a permission, after the hub and Live activities")
    func fileDropModule() throws {
        let drop = try #require(ModuleCatalog.all.first { $0.id == "file-drop" })
        #expect(drop.area == .notch)
        #expect(drop.permission == nil)
        #expect(!drop.isPreview)
        #expect(drop.symbol == "tray.and.arrow.down")
        #expect(drop.titleKey == "File drop")
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let hubIndex = try #require(notch.firstIndex(of: "notch-hub"))
        let liveIndex = try #require(notch.firstIndex(of: "live-activities"))
        let dropIndex = try #require(notch.firstIndex(of: "file-drop"))
        #expect(hubIndex < dropIndex)
        #expect(liveIndex < dropIndex)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["file-drop"], knownTo: ModuleCatalog.all) == ["file-drop"])
    }

    @Test("Display controls is a module of the notch area without a permission, after the hub")
    func displayControlsModule() throws {
        let controls = try #require(ModuleCatalog.all.first { $0.id == "display-controls" })
        #expect(controls.area == .notch)
        #expect(controls.permission == nil)
        #expect(!controls.isPreview)
        #expect(controls.symbol == "slider.horizontal.3")
        #expect(controls.titleKey == "Display controls")
        #expect(controls.summaryKey == "Brightness, contrast, volume and mute of every display at the notch.")
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let hubIndex = try #require(notch.firstIndex(of: "notch-hub"))
        let controlsIndex = try #require(notch.firstIndex(of: "display-controls"))
        #expect(hubIndex < controlsIndex)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["display-controls"], knownTo: ModuleCatalog.all) == ["display-controls"])
    }

    @Test("Accessory alerts is a module of the notch area that needs Bluetooth, after the hub's other modules")
    func accessoryAlertsModule() throws {
        let alerts = try #require(ModuleCatalog.all.first { $0.id == "accessory-alerts" })
        #expect(alerts.area == .notch)
        #expect(alerts.permission == .bluetooth)
        #expect(!alerts.isPreview)
        #expect(alerts.symbol == "airpods")
        #expect(alerts.titleKey == "Accessory alerts")
        #expect(alerts.summaryKey == "Tells you when AirPods and other accessories connect, disconnect or run low.")
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let alertsIndex = try #require(notch.firstIndex(of: "accessory-alerts"))
        for other in ["notch-hub", "timers", "calendar", "live-activities", "file-drop", "display-controls"] {
            let index = try #require(notch.firstIndex(of: other))
            #expect(index < alertsIndex)
        }
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["accessory-alerts"], knownTo: ModuleCatalog.all) == ["accessory-alerts"])
    }

    @Test("Indicators is a preview module of the notch area without a permission, directly after Accessory alerts")
    func indicatorsModule() throws {
        let indicators = try #require(ModuleCatalog.all.first { $0.id == "indicators" })
        #expect(indicators.area == .notch)
        #expect(indicators.permission == nil)
        #expect(indicators.isPreview)
        #expect(indicators.symbol == "dial.medium")
        #expect(indicators.titleKey == "Indicators")
        #expect(indicators.summaryKey == "Shows keyboard layout changes and volume and brightness levels in the notch.")
        #expect(indicators.id == IndicatorLook.moduleID)
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let alertsIndex = try #require(notch.firstIndex(of: "accessory-alerts"))
        let indicatorsIndex = try #require(notch.firstIndex(of: "indicators"))
        #expect(indicatorsIndex == alertsIndex + 1)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["indicators"], knownTo: ModuleCatalog.all) == ["indicators"])
    }

    @Test("Notifications is a module of the notch area that needs Accessibility, after the hub's other modules")
    func notificationsModule() throws {
        let notifications = try #require(ModuleCatalog.all.first { $0.id == "notifications" })
        #expect(notifications.area == .notch)
        #expect(notifications.permission == .accessibility)
        #expect(!notifications.isPreview)
        #expect(notifications.symbol == "bell.badge")
        #expect(notifications.titleKey == "Notifications")
        #expect(notifications.summaryKey == "The banners macOS shows, listed at the notch.")
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let index = try #require(notch.firstIndex(of: "notifications"))
        let hubIndex = try #require(notch.firstIndex(of: "notch-hub"))
        #expect(hubIndex < index)
        for other in ["timers", "calendar", "live-activities", "file-drop", "display-controls", "accessory-alerts"] {
            let otherIndex = try #require(notch.firstIndex(of: other))
            #expect(otherIndex < index)
        }
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["notifications"], knownTo: ModuleCatalog.all) == ["notifications"])
    }

    @Test("Now Playing is a module of the notch area without a permission, after Calendar")
    func nowPlayingModule() throws {
        let nowPlaying = try #require(ModuleCatalog.all.first { $0.id == "now-playing" })
        #expect(nowPlaying.area == .notch)
        #expect(nowPlaying.permission == nil)
        #expect(!nowPlaying.isPreview)
        #expect(nowPlaying.symbol == "music.note")
        #expect(nowPlaying.titleKey == "Now Playing")
        #expect(nowPlaying.summaryKey == "Shows what is playing, at the notch.")
        let notch = ModuleCatalog.modules(in: .notch).map(\.id)
        let index = try #require(notch.firstIndex(of: "now-playing"))
        let calendarIndex = try #require(notch.firstIndex(of: "calendar"))
        #expect(calendarIndex < index)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.enabledIdentifiers(["now-playing"], knownTo: ModuleCatalog.all) == ["now-playing"])
    }

    @Test("System readouts is a preview module of its own area, off by default, without a permission")
    func systemReadoutsDescriptor() throws {
        let module = try #require(ModuleCatalog.all.first { $0.id == "system-readouts" })
        #expect(module.area == .monitor)
        #expect(module.symbol == "gauge.with.dots.needle.67percent")
        #expect(module.titleKey == "System readouts")
        #expect(module.summaryKey == "CPU, memory, network, disk and battery as tiles in the Notch hub, with a short history.")
        #expect(module.permission == nil)
        #expect(module.isPreview)
        #expect(ModuleCatalog.modules(in: .monitor).map(\.id) == ["system-readouts", "system-alerts"])
        // Off until the user switches it on.
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
    }

    @Test("System alerts is a preview module after System readouts, off by default, without a permission")
    func systemAlertsDescriptor() throws {
        let module = try #require(ModuleCatalog.all.first { $0.id == "system-alerts" })
        #expect(module.area == .monitor)
        #expect(module.symbol == "exclamationmark.triangle")
        #expect(module.titleKey == "System alerts")
        #expect(module.permission == nil)
        #expect(module.isPreview)
        #expect(module.id == AlertLook.moduleID)
        // The anti-flap sentence is the second sentence of the summary.
        #expect(module.summaryKey.hasSuffix("Each alert waits for the time you set, clears with a margin and repeats at most every 30 minutes."))
        #expect(ModuleCatalog.enabledIdentifiers([], knownTo: ModuleCatalog.all).isEmpty)
        #expect(ModuleCatalog.problems(in: ModuleCatalog.all).isEmpty)
    }

    @Test("The Modules pane knows everything the catalog ships")
    func modulesPaneKnowsTheCatalog() {
        #expect(
            ModuleCatalog.populatedAreas(of: ModuleCatalog.all) == [.menuBar, .notch, .monitor],
            """
            A module of another area needs its group title in SettingsCatalog.ModulesPane \
            (ModulesCatalog.swift) and its group in ModulesSettingsPane. Teach both, then \
            update this test.
            """
        )
        #expect(
            Set(ModuleCatalog.all.compactMap(\.permission)) == [.calendar, .bluetooth, .accessibility],
            """
            A module with a permission needs its small text in \
            ModulesSettingsPane.smallText(for:) (a module says why before it asks). Teach the \
            pane, then update this test.
            """
        )
    }

    @Test("Identifiers are lowercase words joined by single hyphens")
    func identifierForm() {
        #expect(ModuleCatalog.isValidIdentifier("notch-hub"))
        #expect(ModuleCatalog.isValidIdentifier("clipboard"))
        #expect(ModuleCatalog.isValidIdentifier("window-snap-2"))
        #expect(!ModuleCatalog.isValidIdentifier(""))
        #expect(!ModuleCatalog.isValidIdentifier("Notch-Hub"))
        #expect(!ModuleCatalog.isValidIdentifier("notch--hub"))
        #expect(!ModuleCatalog.isValidIdentifier("-notch"))
        #expect(!ModuleCatalog.isValidIdentifier("notch-"))
        #expect(!ModuleCatalog.isValidIdentifier("notch hub"))
        #expect(!ModuleCatalog.isValidIdentifier("nötch"))
        #expect(!ModuleCatalog.isValidIdentifier(String(repeating: "a", count: 41)))
    }

    @Test("Duplicate and malformed identifiers and empty keys are reported")
    func problemsAreReported() {
        let list = [
            module("notch-hub"),
            module("notch-hub"),
            module("Bad Id"),
            ModuleDescriptor(
                id: "empty-key", area: .system, symbol: "", titleKey: "t", summaryKey: "s", permission: nil
            )
        ]
        let problems = ModuleCatalog.problems(in: list)
        #expect(problems.count == 3)
        #expect(problems.contains("Identifier used twice: notch-hub"))
        #expect(problems.contains("Malformed identifier: Bad Id"))
        #expect(problems.contains("Empty symbol or key: empty-key"))
    }

    @Test("Modules are found by area and areas keep the gallery order")
    func areas() {
        let list = [
            module("a-launcher", area: .launcher),
            module("b-notch", area: .notch),
            module("c-notch", area: .notch),
            module("d-capture", area: .capture)
        ]
        #expect(ModuleCatalog.modules(in: .notch, of: list).map(\.id) == ["b-notch", "c-notch"])
        #expect(ModuleCatalog.modules(in: .sound, of: list).isEmpty)
        #expect(ModuleCatalog.populatedAreas(of: list) == [.notch, .launcher, .capture])
    }

    @Test("A stored identifier of a module that no longer exists is dropped")
    func removedModulesDoNotCount() {
        let list = [module("notch-hub"), module("clipboard")]
        let enabled = ModuleCatalog.enabledIdentifiers(["clipboard", "gone", "clipboard"], knownTo: list)
        #expect(enabled == ["clipboard"])
    }

    @Test("Gauge levels follow the thresholds and clamp")
    func gaugeLevels() {
        #expect(GaugeLevel.level(for: 0) == .normal)
        #expect(GaugeLevel.level(for: 0.59) == .normal)
        #expect(GaugeLevel.level(for: 0.6) == .elevated)
        #expect(GaugeLevel.level(for: 0.84) == .elevated)
        #expect(GaugeLevel.level(for: 0.85) == .critical)
        #expect(GaugeLevel.level(for: 1.5) == .critical)
        #expect(GaugeLevel.level(for: -3) == .normal)
        #expect(GaugeLevel.level(for: .nan) == .normal)
        #expect(GaugeLevel.level(for: .infinity) == .normal)
    }

    @Test("The remaining-share level is inverted: little left is bad")
    func gaugeLevelsForWhatRemains() {
        #expect(GaugeLevel.level(forRemaining: 1) == .normal)
        #expect(GaugeLevel.level(forRemaining: 0.8) == .normal)
        #expect(GaugeLevel.level(forRemaining: 0.30) == .normal)
        #expect(GaugeLevel.level(forRemaining: 0.29) == .elevated)
        #expect(GaugeLevel.level(forRemaining: 0.20) == .elevated)
        #expect(GaugeLevel.level(forRemaining: 0.15) == .elevated)
        #expect(GaugeLevel.level(forRemaining: 0.14) == .critical)
        #expect(GaugeLevel.level(forRemaining: 0.10) == .critical)
        #expect(GaugeLevel.level(forRemaining: 0) == .critical)
        #expect(GaugeLevel.level(forRemaining: -2) == .critical)
        #expect(GaugeLevel.level(forRemaining: 7) == .normal)
        #expect(GaugeLevel.level(forRemaining: .nan) == .normal)
    }
}

