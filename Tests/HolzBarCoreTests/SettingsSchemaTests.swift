// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("SettingsSchema")
struct SettingsSchemaTests {
    /// holzBar's bundle identifier, which the app passes as `Constants.bundleIdentifier`.
    private let ownBundle = "com.holzcloud.holzBar"

    @Test("Unknown keys are ignored")
    func unknownKeysAreIgnored() {
        let result = SettingsSchema.validated(
            ["ShowOnHover": true, "NSQuitAlwaysKeepsWindows": true],
            kinds: ["ShowOnHover": .bool]
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["NSQuitAlwaysKeepsWindows"])
    }

    @Test("A value of the wrong type is ignored")
    func wrongTypeIsIgnored() {
        let result = SettingsSchema.validated(["ShowOnHover": "yes"], kinds: ["ShowOnHover": .bool])
        #expect(result.accepted.isEmpty)
        #expect(result.ignored == ["ShowOnHover"])
    }

    @Test("Booleans and numbers are told apart")
    func booleansAndNumbersAreToldApart() {
        let kinds: [String: SettingsSchema.Kind] = [
            "Number": .number,
            "Bool": .bool,
            "Integer": .number,
            "Double": .number,
            "Flag": .bool,
        ]
        let result = SettingsSchema.validated(
            [
                "Number": true,
                "Bool": 3,
                "Integer": 3,
                "Double": 0.25,
                "Flag": true,
            ],
            kinds: kinds
        )
        #expect(result.ignored == ["Bool", "Number"])
        #expect(result.accepted.keys.sorted() == ["Double", "Flag", "Integer"])
    }

    @Test("Values read from a property list keep their kinds")
    func propertyListValuesKeepTheirKinds() throws {
        let settings: [String: Any] = [
            "Bool": true,
            "Integer": 42,
            "Double": 1.5,
            "String": "Work",
            "Data": Data([1, 2, 3]),
            "Date": Date(timeIntervalSinceReferenceDate: 0),
            "StringArray": ["a", "b"],
            "Dictionary": ["key": 1],
        ]
        let kinds: [String: SettingsSchema.Kind] = [
            "Bool": .bool,
            "Integer": .number,
            "Double": .number,
            "String": .string,
            "Data": .data,
            "Date": .date,
            "StringArray": .stringArray,
            "Dictionary": .dictionary,
        ]
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let data = try PropertyListSerialization.data(fromPropertyList: settings, format: format, options: 0)
            let read = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let result = SettingsSchema.validated(read, kinds: kinds)
            #expect(result.ignored.isEmpty)
            #expect(result.accepted.keys.sorted() == settings.keys.sorted())
        }
    }

    @Test("A string array with another element is ignored")
    func stringArrayWithAnotherElementIsIgnored() {
        let mixed: [Any] = ["a", 1]
        let result = SettingsSchema.validated(["KnownItemTags": mixed], kinds: ["KnownItemTags": .stringArray])
        #expect(result.accepted.isEmpty)
        #expect(result.ignored == ["KnownItemTags"])
    }

    @Test("Every stored key but the local ones is importable")
    func everyStoredKeyIsImportable() {
        let importable = Defaults.Key.allCases.filter { !Defaults.Key.localOnlyKeys.contains($0) }
        let rawValues = importable.map(\.rawValue)
        #expect(Defaults.Key.importableKinds.count == rawValues.count)
        #expect(Set(Defaults.Key.importableKinds.keys) == Set(rawValues))
        for key in importable {
            #expect(Defaults.Key.importableKinds[key.rawValue] == key.settingsKind)
        }
    }

    @Test("A settings file cannot set the key the 0.0.7 betas used for settings sync")
    func settingsFileCannotSetLeftoverKey() {
        #expect(Defaults.Key.importableKinds["SyncsSettingsWithICloud"] == nil)
        let result = Defaults.Key.validatedSettings(["SyncsSettingsWithICloud": true, "ShowOnHover": true], ownBundleIdentifier: ownBundle)
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["SyncsSettingsWithICloud"])
    }

    @Test("A settings file cannot set the sections that item rules remember")
    func settingsFileCannotSetItemRuleSections() {
        #expect(Defaults.Key.itemRuleShownSections.settingsKind == .dictionary)
        #expect(Defaults.Key.localOnlyKeys.contains(.itemRuleShownSections))
        #expect(Defaults.Key.importableKinds["ItemRuleShownSections"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["ItemRuleShownSections": ["com.example.vpn:VPN": 1], "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["ItemRuleShownSections"])
    }

    @Test("The excluded notification apps stay on this Mac")
    func excludedNotificationAppsStayLocal() {
        #expect(Defaults.Key.notificationsExcludedApps.rawValue == "NotificationsExcludedApps")
        #expect(Defaults.Key.notificationsExcludedApps.settingsKind == .stringArray)
        #expect(Defaults.Key.importableKinds["NotificationsExcludedApps"] == nil)
        #expect(Defaults.Key.localOnlyKeys.contains(.notificationsExcludedApps))
        let result = Defaults.Key.validatedSettings(
            ["NotificationsExcludedApps": ["Mail"], "ShowOnHover": true], ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["NotificationsExcludedApps"])
    }

    @Test("A settings file cannot set the tab the notch hub showed last")
    func settingsFileCannotSetNotchHubLastTab() {
        #expect(Defaults.Key.notchHubLastTab.settingsKind == .string)
        #expect(Defaults.Key.localOnlyKeys.contains(.notchHubLastTab))
        #expect(Defaults.Key.importableKinds["NotchHubLastTab"] == nil)
        let result = Defaults.Key.validatedSettings(["NotchHubLastTab": "timers", "ShowOnHover": true], ownBundleIdentifier: ownBundle)
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["NotchHubLastTab"])
    }

    @Test("A settings file cannot set the version the What's New window last covered")
    func settingsFileCannotSetLastSeenVersion() {
        #expect(Defaults.Key.lastSeenVersion.rawValue == "WhatsNewLastSeenVersion")
        #expect(Defaults.Key.lastSeenVersion.settingsKind == .string)
        #expect(Defaults.Key.localOnlyKeys.contains(.lastSeenVersion))
        #expect(Defaults.Key.importableKinds["WhatsNewLastSeenVersion"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["WhatsNewLastSeenVersion": "9.9.9", "ShowOnHover": true], ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["WhatsNewLastSeenVersion"])
    }

    @Test("The What's New switch travels with a settings file, as a Boolean only")
    func whatsNewSwitchTravels() {
        #expect(Defaults.Key.whatsNewShowsAfterUpdate.rawValue == "WhatsNewShowsAfterUpdate")
        #expect(Defaults.Key.whatsNewShowsAfterUpdate.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.whatsNewShowsAfterUpdate))
        #expect(Defaults.Key.importableKinds["WhatsNewShowsAfterUpdate"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["WhatsNewShowsAfterUpdate": false], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["WhatsNewShowsAfterUpdate"])
        let refused = Defaults.Key.validatedSettings(["WhatsNewShowsAfterUpdate": "yes"], ownBundleIdentifier: ownBundle)
        #expect(refused.accepted.isEmpty)
        #expect(refused.ignored == ["WhatsNewShowsAfterUpdate"])
    }

    @Test("The Command-drag switch travels with a settings file, as a Boolean only")
    func commandDragSwitchTravels() {
        #expect(Defaults.Key.commandDragSetsSection.rawValue == "CommandDragSetsSection")
        #expect(Defaults.Key.commandDragSetsSection.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.commandDragSetsSection))
        #expect(Defaults.Key.importableKinds["CommandDragSetsSection"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["CommandDragSetsSection": false], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["CommandDragSetsSection"])
        let refused = Defaults.Key.validatedSettings(["CommandDragSetsSection": "yes"], ownBundleIdentifier: ownBundle)
        #expect(refused.accepted.isEmpty)
        #expect(refused.ignored == ["CommandDragSetsSection"])
    }

    @Test("The stand-in switch travels with a settings file, as a Boolean only")
    func standInIconsSwitchTravels() {
        #expect(Defaults.Key.standInIcons.rawValue == "StandInIcons")
        #expect(Defaults.Key.standInIcons.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.standInIcons))
        #expect(Defaults.Key.importableKinds["StandInIcons"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["StandInIcons": false], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["StandInIcons"])
        let refused = Defaults.Key.validatedSettings(["StandInIcons": "yes"], ownBundleIdentifier: ownBundle)
        #expect(refused.accepted.isEmpty)
        #expect(refused.ignored == ["StandInIcons"])
    }

    @Test("The all-day setting travels and the hidden calendars do not")
    func calendarSettings() {
        #expect(Defaults.Key.importableKinds["CalendarShowsAllDay"] == .bool)
        #expect(Defaults.Key.importableKinds["CalendarHiddenCalendars"] == nil)
        #expect(Defaults.Key.calendarHiddenCalendars.settingsKind == .stringArray)
        #expect(Defaults.Key.localOnlyKeys.contains(.calendarHiddenCalendars))
        let result = Defaults.Key.validatedSettings(
            ["CalendarShowsAllDay": false, "CalendarHiddenCalendars": ["a"], "ShowOnHover": true], ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["CalendarShowsAllDay", "ShowOnHover"])
        #expect(result.ignored == ["CalendarHiddenCalendars"])
    }

    @Test("The timers' sound travels and their board does not")
    func timersSettings() {
        #expect(Defaults.Key.importableKinds["TimersFinishSound"] == .number)
        #expect(Defaults.Key.importableKinds["TimersBoard"] == nil)
        #expect(Defaults.Key.timersBoard.settingsKind == .data)
        #expect(Defaults.Key.localOnlyKeys.contains(.timersBoard))
        let accepted = Defaults.Key.validatedSettings(["TimersFinishSound": 5], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["TimersFinishSound"])
        for refused: Double in [6, -1, 1.5, .nan] {
            let result = Defaults.Key.validatedSettings(["TimersFinishSound": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
            #expect(result.ignored == ["TimersFinishSound"])
        }
        let board = Defaults.Key.validatedSettings(["TimersBoard": Data(), "ShowOnHover": true], ownBundleIdentifier: ownBundle)
        #expect(board.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(board.ignored == ["TimersBoard"])
    }

    @Test("The Now Playing players travel with a settings file, and only 1, 2 and 3")
    func nowPlayingSettings() {
        #expect(Defaults.Key.importableKinds["NowPlayingPlayers"] == .number)
        #expect(!Defaults.Key.localOnlyKeys.contains(.nowPlayingPlayers))
        for accepted: Double in [1, 2, 3] {
            let result = Defaults.Key.validatedSettings(["NowPlayingPlayers": accepted], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.keys.sorted() == ["NowPlayingPlayers"])
        }
        for refused: Double in [0, 4, 1.5, .nan] {
            let result = Defaults.Key.validatedSettings(["NowPlayingPlayers": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
            #expect(result.ignored == ["NowPlayingPlayers"])
        }
    }

    @Test("The Now Playing switch for the private route is a local-only Boolean that no file can set")
    func nowPlayingReadsAllAppsStaysLocal() {
        #expect(Defaults.Key.nowPlayingReadsAllApps.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.nowPlayingReadsAllApps))
        #expect(Defaults.Key.importableKinds["NowPlayingReadsAllApps"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["NowPlayingReadsAllApps": true, "NowPlayingPlayers": 2, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["NowPlayingPlayers", "ShowOnHover"])
        #expect(result.ignored == ["NowPlayingReadsAllApps"])
    }

    @Test("The Display controls switch for external monitors is a local-only Boolean that no file can set")
    func displayControlsExternalMonitorsStaysLocal() {
        #expect(Defaults.Key.displayControlsExternalMonitors.rawValue == "DisplayControlsExternalMonitors")
        #expect(Defaults.Key.displayControlsExternalMonitors.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.displayControlsExternalMonitors))
        #expect(Defaults.Key.importableKinds["DisplayControlsExternalMonitors"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["DisplayControlsExternalMonitors": true, "DisplayControlsBrightness": false],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["DisplayControlsBrightness"])
        #expect(result.ignored == ["DisplayControlsExternalMonitors"])
    }

    @Test("The dimming levels are a local-only dictionary that no file can set")
    func displayControlsDimLevelsStayLocal() {
        #expect(Defaults.Key.displayControlsDimLevels.rawValue == "DisplayControlsDimLevels")
        #expect(Defaults.Key.displayControlsDimLevels.settingsKind == .dictionary)
        #expect(Defaults.Key.localOnlyKeys.contains(.displayControlsDimLevels))
        #expect(Defaults.Key.importableKinds["DisplayControlsDimLevels"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["DisplayControlsDimLevels": ["A": 0.5], "DisplayControlsBrightness": false],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["DisplayControlsBrightness"])
        #expect(result.ignored == ["DisplayControlsDimLevels"])
    }

    @Test("The System readouts switch for the GPU read is a local-only Boolean that no file can set")
    func readoutsReadsGPUStaysLocal() {
        #expect(Defaults.Key.readoutsReadsGPU.rawValue == "ReadoutsReadsGPU")
        #expect(Defaults.Key.readoutsReadsGPU.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.readoutsReadsGPU))
        #expect(Defaults.Key.importableKinds["ReadoutsReadsGPU"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["ReadoutsReadsGPU": true, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["ReadoutsReadsGPU"])
    }

    @Test("The switch for the local access of AI assistants is a local-only Boolean that no file can set")
    func localAccessServerStaysLocal() {
        #expect(Defaults.Key.localAccessServer.rawValue == "LocalAccessServer")
        #expect(Defaults.Key.localAccessServer.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.localAccessServer))
        #expect(Defaults.Key.importableKinds["LocalAccessServer"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["LocalAccessServer": true, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["LocalAccessServer"])
    }

    @Test("The System readouts switch for the Wi-Fi scan is a local-only Boolean that no file can set")
    func readoutsScansWiFiStaysLocal() {
        #expect(Defaults.Key.readoutsScansWiFi.rawValue == "ReadoutsScansWiFi")
        #expect(Defaults.Key.readoutsScansWiFi.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.readoutsScansWiFi))
        #expect(Defaults.Key.importableKinds["ReadoutsScansWiFi"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["ReadoutsScansWiFi": true, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["ReadoutsScansWiFi"])
    }

    @Test("The marker that offers the undo of an import is a local-only Boolean that no file can set")
    func previousAppImportUndoPendingStaysLocal() {
        #expect(Defaults.Key.previousAppImportUndoPending.rawValue == "PreviousAppImportUndoPending")
        #expect(Defaults.Key.previousAppImportUndoPending.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.previousAppImportUndoPending))
        #expect(Defaults.Key.importableKinds["PreviousAppImportUndoPending"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["PreviousAppImportUndoPending": true, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["PreviousAppImportUndoPending"])
    }

    @Test("The System notifications switch is a per-Mac permission state and no file can set it")
    func systemAlertsNotificationsStaysLocal() {
        #expect(Defaults.Key.systemAlertsNotifications.rawValue == "SystemAlertsNotifications")
        #expect(Defaults.Key.systemAlertsNotifications.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.systemAlertsNotifications))
        #expect(Defaults.Key.importableKinds["SystemAlertsNotifications"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["SystemAlertsNotifications": true, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["SystemAlertsNotifications"])
    }

    @Test("The network speed unit travels with a settings file, as 0 or 1 only")
    func readoutsRateUnitTravels() {
        #expect(Defaults.Key.readoutsRateUnit.rawValue == "ReadoutsRateUnit")
        #expect(Defaults.Key.readoutsRateUnit.settingsKind == .number)
        #expect(Defaults.Key.readoutsRateUnit.numberRule == .wholeNumber(0...1))
        #expect(!Defaults.Key.localOnlyKeys.contains(.readoutsRateUnit))
        #expect(Defaults.Key.importableKinds["ReadoutsRateUnit"] == .number)
        let accepted = Defaults.Key.validatedSettings(["ReadoutsRateUnit": 1], ownBundleIdentifier: ownBundle)
        #expect((accepted.accepted["ReadoutsRateUnit"] as? NSNumber)?.intValue == 1)
        for refused: Any in [2, 0.5, -1] {
            let result = Defaults.Key.validatedSettings(["ReadoutsRateUnit": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted["ReadoutsRateUnit"] == nil)
            #expect(result.ignored == ["ReadoutsRateUnit"])
        }
        #expect(ReadoutRateUnit(rawValue: 1) == .bits)
    }

    @Test("The tile switches of System readouts travel with a settings file, and only known ids")
    func readoutTilesTravel() {
        #expect(Defaults.Key.readoutTiles.rawValue == "ReadoutTiles")
        #expect(Defaults.Key.readoutTiles.settingsKind == .stringArray)
        #expect(!Defaults.Key.localOnlyKeys.contains(.readoutTiles))
        #expect(Defaults.Key.importableKinds["ReadoutTiles"] == .stringArray)
        let result = Defaults.Key.validatedSettings(["ReadoutTiles": ["cpu", "x", "cpu"]], ownBundleIdentifier: ownBundle)
        #expect(result.accepted["ReadoutTiles"] as? [String] == ["cpu"])
        let mixed: [Any] = ["cpu", 1]
        let refused = Defaults.Key.validatedSettings(["ReadoutTiles": mixed], ownBundleIdentifier: ownBundle)
        #expect(refused.accepted["ReadoutTiles"] == nil)
        #expect(refused.ignored == ["ReadoutTiles"])
    }

    @Test("The tile refresh of System readouts travels with a settings file, from 2 to 30 seconds")
    func readoutsTileRefreshTravels() {
        #expect(Defaults.Key.readoutsTileRefresh.rawValue == "ReadoutsTileRefresh")
        #expect(Defaults.Key.readoutsTileRefresh.settingsKind == .number)
        #expect(Defaults.Key.readoutsTileRefresh.numberRule == .wholeNumber(2...30))
        #expect(!Defaults.Key.localOnlyKeys.contains(.readoutsTileRefresh))
        #expect(Defaults.Key.importableKinds["ReadoutsTileRefresh"] == .number)
        let accepted = Defaults.Key.validatedSettings(["ReadoutsTileRefresh": 10], ownBundleIdentifier: ownBundle)
        #expect((accepted.accepted["ReadoutsTileRefresh"] as? NSNumber)?.intValue == 10)
        for refused: Any in [45, 1, 2.5] {
            let result = Defaults.Key.validatedSettings(["ReadoutsTileRefresh": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted["ReadoutsTileRefresh"] == nil)
            #expect(result.ignored == ["ReadoutsTileRefresh"])
        }
    }

    @Test("The notification display time travels with a settings file, from 3 to 30 seconds")
    func notificationsDisplayTimeTravels() {
        #expect(Defaults.Key.notificationsDisplayTime.rawValue == "NotificationsDisplayTime")
        #expect(Defaults.Key.notificationsDisplayTime.settingsKind == .number)
        #expect(Defaults.Key.notificationsDisplayTime.numberRule == .wholeNumber(3...30))
        #expect(!Defaults.Key.localOnlyKeys.contains(.notificationsDisplayTime))
        #expect(Defaults.Key.importableKinds["NotificationsDisplayTime"] == .number)
        let accepted = Defaults.Key.validatedSettings(["NotificationsDisplayTime": 10], ownBundleIdentifier: ownBundle)
        #expect((accepted.accepted["NotificationsDisplayTime"] as? NSNumber)?.intValue == 10)
        for refused: Any in [100, 1, 2.5, "5"] {
            let result = Defaults.Key.validatedSettings(["NotificationsDisplayTime": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted["NotificationsDisplayTime"] == nil)
            #expect(result.ignored == ["NotificationsDisplayTime"])
        }
    }

    @Test("The countdown lead travels with a settings file, from 0 to 15 minutes")
    func calendarCountdownLeadTravels() {
        #expect(Defaults.Key.calendarCountdownLead.rawValue == "CalendarCountdownLead")
        #expect(Defaults.Key.calendarCountdownLead.settingsKind == .number)
        #expect(Defaults.Key.calendarCountdownLead.numberRule == .wholeNumber(0...15))
        #expect(!Defaults.Key.localOnlyKeys.contains(.calendarCountdownLead))
        #expect(Defaults.Key.importableKinds["CalendarCountdownLead"] == .number)
        let accepted = Defaults.Key.validatedSettings(["CalendarCountdownLead": 10], ownBundleIdentifier: ownBundle)
        #expect((accepted.accepted["CalendarCountdownLead"] as? NSNumber)?.intValue == 10)
        for refused: Any in [100, -1, 2.5, "5"] {
            let result = Defaults.Key.validatedSettings(["CalendarCountdownLead": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted["CalendarCountdownLead"] == nil)
            #expect(result.ignored == ["CalendarCountdownLead"])
        }
    }

    @Test("The System alerts rule settings travel with a settings file: five switches and ten whole numbers")
    func systemAlertsKeysTravel() {
        let switches: [Defaults.Key] = [
            .systemAlertsCPU, .systemAlertsMemoryPressure, .systemAlertsThermal,
            .systemAlertsFreeDisk, .systemAlertsMacBattery,
        ]
        for key in switches {
            #expect(key.settingsKind == .bool)
            #expect(!Defaults.Key.localOnlyKeys.contains(key))
            #expect(Defaults.Key.importableKinds[key.rawValue] == .bool)
        }
        #expect(Defaults.Key.systemAlertsCPU.rawValue == "SystemAlertsCPU")
        #expect(Defaults.Key.systemAlertsMacBatteryHold.rawValue == "SystemAlertsMacBatteryHold")
        let numbers: [(Defaults.Key, ClosedRange<Int>)] = [
            (.systemAlertsCPUThreshold, 50...95),
            (.systemAlertsMemoryPressureLevel, 1...2),
            (.systemAlertsThermalLevel, 1...3),
            (.systemAlertsFreeDiskThreshold, 5...200),
            (.systemAlertsMacBatteryThreshold, 5...50),
            (.systemAlertsCPUHold, 0...900),
            (.systemAlertsMemoryPressureHold, 0...900),
            (.systemAlertsThermalHold, 0...900),
            (.systemAlertsFreeDiskHold, 0...900),
            (.systemAlertsMacBatteryHold, 0...900),
        ]
        for (key, range) in numbers {
            #expect(key.settingsKind == .number)
            #expect(key.numberRule == .wholeNumber(Double(range.lowerBound)...Double(range.upperBound)))
            #expect(!Defaults.Key.localOnlyKeys.contains(key))
            #expect(Defaults.Key.importableKinds[key.rawValue] == .number)
            let accepted = Defaults.Key.validatedSettings([key.rawValue: range.lowerBound], ownBundleIdentifier: ownBundle)
            #expect((accepted.accepted[key.rawValue] as? NSNumber)?.intValue == range.lowerBound)
            for refused: Any in [range.upperBound + 1, range.lowerBound - 1, 0.5 + Double(range.lowerBound)] {
                let result = Defaults.Key.validatedSettings([key.rawValue: refused], ownBundleIdentifier: ownBundle)
                #expect(result.accepted[key.rawValue] == nil)
                #expect(result.ignored == [key.rawValue])
            }
        }
    }

    @Test("A CPU threshold of 120 and a hold of 100000 are refused on import")
    func systemAlertsOutOfRangeNumbersAreRefused() {
        let result = Defaults.Key.validatedSettings(
            ["SystemAlertsCPUThreshold": 120, "SystemAlertsCPUHold": 100_000, "SystemAlertsCPU": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["SystemAlertsCPU"])
        #expect(result.ignored == ["SystemAlertsCPUHold", "SystemAlertsCPUThreshold"])
    }

    @Test("The schema accepts exactly the memory and thermal levels that Core keeps")
    func systemAlertsLevelsAgreeWithCore() throws {
        let memoryRule = try #require(Defaults.Key.systemAlertsMemoryPressureLevel.numberRule)
        for number in -2...6 {
            let kept = ThresholdRule.validatedLimit(number, for: .memoryPressure) == number
            #expect((memoryRule.sanitized(NSNumber(value: number)) != nil) == kept, "memory level \(number)")
        }
        let thermalRule = try #require(Defaults.Key.systemAlertsThermalLevel.numberRule)
        for number in -2...6 {
            let kept = ThresholdRule.validatedLimit(number, for: .thermal) == number
            #expect((thermalRule.sanitized(NSNumber(value: number)) != nil) == kept, "thermal level \(number)")
        }
    }

    @Test("The Notch hub's display cutout override is a local-only whole number that no file can set")
    func notchHubCutoutStaysLocal() {
        #expect(Defaults.Key.notchHubCutout.rawValue == "NotchHubCutout")
        #expect(Defaults.Key.notchHubCutout.settingsKind == .number)
        #expect(Defaults.Key.notchHubCutout.numberRule == .wholeNumber(0...3))
        #expect(Defaults.Key.localOnlyKeys.contains(.notchHubCutout))
        #expect(Defaults.Key.importableKinds["NotchHubCutout"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["NotchHubCutout": 2, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["NotchHubCutout"])
    }

    @Test("The Notch hub's position is a local-only whole number from 0 to 1 that no file can set")
    func notchHubPlacementStaysLocal() {
        #expect(Defaults.Key.notchHubPlacement.rawValue == "NotchHubPlacement")
        #expect(Defaults.Key.notchHubPlacement.settingsKind == .number)
        #expect(Defaults.Key.notchHubPlacement.numberRule == .wholeNumber(0...1))
        #expect(Defaults.Key.localOnlyKeys.contains(.notchHubPlacement))
        #expect(Defaults.Key.importableKinds["NotchHubPlacement"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["NotchHubPlacement": 1, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["NotchHubPlacement"])
    }

    @Test("What holzBar does when the menu bar is full travels with a settings file, as 0, 1 or 2 only")
    func makeRoomModeTravels() {
        #expect(Defaults.Key.makeRoomMode.rawValue == "MakeRoomMode")
        #expect(Defaults.Key.makeRoomMode.settingsKind == .number)
        #expect(Defaults.Key.makeRoomMode.numberRule == .wholeNumber(0...2))
        #expect(!Defaults.Key.localOnlyKeys.contains(.makeRoomMode))
        #expect(Defaults.Key.importableKinds["MakeRoomMode"] == .number)
        for accepted: Any in [1, 2] {
            let result = Defaults.Key.validatedSettings(["MakeRoomMode": accepted], ownBundleIdentifier: ownBundle)
            #expect((result.accepted["MakeRoomMode"] as? NSNumber)?.intValue == (accepted as? Int))
        }
        for refused: Any in [7, 1.5, -1] {
            let result = Defaults.Key.validatedSettings(["MakeRoomMode": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted["MakeRoomMode"] == nil)
            #expect(result.ignored == ["MakeRoomMode"])
        }
    }

    @Test("The waiting new-app questions stay on this Mac, as a string array")
    func newAppQuestionPendingStaysLocal() {
        #expect(Defaults.Key.newAppQuestionPending.rawValue == "NewAppQuestionPending")
        #expect(Defaults.Key.newAppQuestionPending.settingsKind == .stringArray)
        #expect(Defaults.Key.importableKinds["NewAppQuestionPending"] == nil)
        #expect(Defaults.Key.localOnlyKeys.contains(.newAppQuestionPending))
        let result = Defaults.Key.validatedSettings(
            ["NewAppQuestionPending": ["com.example.Tool"], "ShowOnHover": true], ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
    }

    @Test("The declined new-app questions stay on this Mac, as a string array")
    func newAppQuestionDeclinedStaysLocal() {
        #expect(Defaults.Key.newAppQuestionDeclined.rawValue == "NewAppQuestionDeclined")
        #expect(Defaults.Key.newAppQuestionDeclined.settingsKind == .stringArray)
        #expect(Defaults.Key.importableKinds["NewAppQuestionDeclined"] == nil)
        #expect(Defaults.Key.localOnlyKeys.contains(.newAppQuestionDeclined))
        let result = Defaults.Key.validatedSettings(
            ["NewAppQuestionDeclined": ["com.example.Tool"], "ShowOnHover": true], ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
    }

    @Test("Whether holzBar asks where a new app goes travels with a settings file, as a Boolean only")
    func asksWhereNewAppGoesTravels() {
        #expect(Defaults.Key.asksWhereNewAppGoes.rawValue == "AsksWhereNewAppGoes")
        #expect(Defaults.Key.asksWhereNewAppGoes.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.asksWhereNewAppGoes))
        #expect(Defaults.Key.importableKinds["AsksWhereNewAppGoes"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["AsksWhereNewAppGoes": true], ownBundleIdentifier: ownBundle)
        #expect((accepted.accepted["AsksWhereNewAppGoes"] as? Bool) == true)
        let refused = Defaults.Key.validatedSettings(["AsksWhereNewAppGoes": "yes"], ownBundleIdentifier: ownBundle)
        #expect(refused.accepted["AsksWhereNewAppGoes"] == nil)
        #expect(refused.ignored == ["AsksWhereNewAppGoes"])
    }

    @Test("The notch hub's settings travel with a settings file, and only the displays within their choices")
    func notchHubSettingsTravel() {
        #expect(Defaults.Key.importableKinds["NotchHubOpensOnHover"] == .bool)
        #expect(Defaults.Key.importableKinds["NotchHubShowsActiveFirst"] == .bool)
        #expect(Defaults.Key.importableKinds["NotchHubDisplays"] == .number)
        let accepted = Defaults.Key.validatedSettings(
            ["NotchHubOpensOnHover": false, "NotchHubShowsActiveFirst": false, "NotchHubDisplays": 2],
            ownBundleIdentifier: ownBundle
        )
        #expect(accepted.accepted.keys.sorted() == ["NotchHubDisplays", "NotchHubOpensOnHover", "NotchHubShowsActiveFirst"])
        // Follow the pointer, the fourth choice, is raw value 3 and imports as 3.
        let followPointer = Defaults.Key.validatedSettings(["NotchHubDisplays": 3], ownBundleIdentifier: ownBundle)
        #expect((followPointer.accepted["NotchHubDisplays"] as? NSNumber)?.intValue == 3)
        for refused: Double in [4, -1, 1.5, .nan] {
            let result = Defaults.Key.validatedSettings(["NotchHubDisplays": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
            #expect(result.ignored == ["NotchHubDisplays"])
        }
    }

    @Test("The Live activities sub-switches travel with a settings file, as Booleans only")
    func liveActivitiesSwitchesTravel() {
        #expect(Defaults.Key.liveActivitiesCapture.settingsKind == .bool)
        #expect(Defaults.Key.liveActivitiesDownloads.settingsKind == .bool)
        #expect(Defaults.Key.importableKinds["LiveActivitiesCapture"] == .bool)
        #expect(Defaults.Key.importableKinds["LiveActivitiesDownloads"] == .bool)
        let accepted = Defaults.Key.validatedSettings(
            ["LiveActivitiesCapture": false, "LiveActivitiesDownloads": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(accepted.accepted.keys.sorted() == ["LiveActivitiesCapture", "LiveActivitiesDownloads"])
        for key in ["LiveActivitiesCapture", "LiveActivitiesDownloads"] {
            for refused: Any in [1.5, "yes", ["a"]] {
                let result = Defaults.Key.validatedSettings([key: refused], ownBundleIdentifier: ownBundle)
                #expect(result.accepted.isEmpty)
                #expect(result.ignored == [key])
            }
        }
    }

    @Test("The file drop settings travel")
    func fileDropSettingsTravel() {
        #expect(Defaults.Key.fileDropOpensOnDrag.settingsKind == .bool)
        #expect(Defaults.Key.fileDropRemovesAfterDrop.settingsKind == .bool)
        #expect(Defaults.Key.importableKinds["FileDropOpensOnDrag"] == .bool)
        #expect(Defaults.Key.importableKinds["FileDropRemovesAfterDrop"] == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.fileDropOpensOnDrag))
        #expect(!Defaults.Key.localOnlyKeys.contains(.fileDropRemovesAfterDrop))
        let accepted = Defaults.Key.validatedSettings(
            ["FileDropOpensOnDrag": false, "FileDropRemovesAfterDrop": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(accepted.accepted.keys.sorted() == ["FileDropOpensOnDrag", "FileDropRemovesAfterDrop"])
        for refused: Any in [1.5, "yes", ["a"]] {
            let result = Defaults.Key.validatedSettings(["FileDropOpensOnDrag": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
    }

    @Test("The accessory alert switches travel as booleans and nothing else")
    func accessoryAlertSettingsTravel() {
        #expect(Defaults.Key.accessoryAlertsOnConnect.settingsKind == .bool)
        #expect(Defaults.Key.accessoryAlertsOnDisconnect.settingsKind == .bool)
        #expect(Defaults.Key.importableKinds["AccessoryAlertsOnConnect"] == .bool)
        #expect(Defaults.Key.importableKinds["AccessoryAlertsOnDisconnect"] == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.accessoryAlertsOnConnect))
        #expect(!Defaults.Key.localOnlyKeys.contains(.accessoryAlertsOnDisconnect))
        let accepted = Defaults.Key.validatedSettings(
            ["AccessoryAlertsOnConnect": false, "AccessoryAlertsOnDisconnect": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(accepted.accepted.keys.sorted() == ["AccessoryAlertsOnConnect", "AccessoryAlertsOnDisconnect"])
        for key in ["AccessoryAlertsOnConnect", "AccessoryAlertsOnDisconnect"] {
            for refused: Any in [1.5, 2, "yes", ["a"]] {
                let result = Defaults.Key.validatedSettings([key: refused], ownBundleIdentifier: ownBundle)
                #expect(result.accepted.isEmpty)
            }
        }
    }

    @Test("The low-battery settings travel as a boolean, a number within 10 to 30 and a boolean")
    func accessoryBatterySettingsTravel() {
        #expect(Defaults.Key.accessoryAlertsOnLowBattery.settingsKind == .bool)
        #expect(Defaults.Key.accessoryAlertsLowBatteryLevel.settingsKind == .number)
        #expect(Defaults.Key.accessoryAlertsReadsBattery.settingsKind == .bool)
        #expect(Defaults.Key.accessoryAlertsLowBatteryLevel.numberRule == .clamped(10...30))
        #expect(!Defaults.Key.localOnlyKeys.contains(.accessoryAlertsOnLowBattery))
        #expect(!Defaults.Key.localOnlyKeys.contains(.accessoryAlertsLowBatteryLevel))
        #expect(!Defaults.Key.localOnlyKeys.contains(.accessoryAlertsReadsBattery))
        let accepted = Defaults.Key.validatedSettings(
            [
                "AccessoryAlertsOnLowBattery": false,
                "AccessoryAlertsLowBatteryLevel": 25,
                "AccessoryAlertsReadsBattery": false,
            ],
            ownBundleIdentifier: ownBundle
        )
        #expect(accepted.accepted.keys.sorted() == [
            "AccessoryAlertsLowBatteryLevel", "AccessoryAlertsOnLowBattery", "AccessoryAlertsReadsBattery",
        ])
        for key in ["AccessoryAlertsOnLowBattery", "AccessoryAlertsReadsBattery"] {
            for refused: Any in [1.5, 2, "yes", ["a"]] {
                #expect(Defaults.Key.validatedSettings([key: refused], ownBundleIdentifier: ownBundle).accepted.isEmpty)
            }
        }
        for refused: Any in ["20", true, ["a"]] {
            let result = Defaults.Key.validatedSettings(["AccessoryAlertsLowBatteryLevel": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
        let clamped = Defaults.Key.validatedSettings(["AccessoryAlertsLowBatteryLevel": 99], ownBundleIdentifier: ownBundle)
        #expect(clamped.accepted["AccessoryAlertsLowBatteryLevel"] as? Double == 30)
    }

    @Test("The Indicators settings travel: the input source switch and its duration, clamped to 0.5 to 3")
    func indicatorsSettingsTravel() {
        #expect(Defaults.Key.indicatorsInputSource.rawValue == "IndicatorsInputSource")
        #expect(Defaults.Key.indicatorsInputSourceDuration.rawValue == "IndicatorsInputSourceDuration")
        #expect(Defaults.Key.indicatorsInputSource.settingsKind == .bool)
        #expect(Defaults.Key.indicatorsInputSourceDuration.settingsKind == .number)
        #expect(Defaults.Key.indicatorsInputSourceDuration.numberRule == .clamped(0.5...3))
        #expect(!Defaults.Key.localOnlyKeys.contains(.indicatorsInputSource))
        #expect(!Defaults.Key.localOnlyKeys.contains(.indicatorsInputSourceDuration))
        #expect(Defaults.Key.importableKinds["IndicatorsInputSource"] == .bool)
        #expect(Defaults.Key.importableKinds["IndicatorsInputSourceDuration"] == .number)
        let accepted = Defaults.Key.validatedSettings(
            ["IndicatorsInputSource": true, "IndicatorsInputSourceDuration": 2],
            ownBundleIdentifier: ownBundle
        )
        #expect(accepted.accepted.keys.sorted() == ["IndicatorsInputSource", "IndicatorsInputSourceDuration"])
        for refused: Any in [1.5, 2, "yes", ["a"]] {
            let result = Defaults.Key.validatedSettings(["IndicatorsInputSource": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
        for refused: Any in ["2", true, ["a"]] {
            let result = Defaults.Key.validatedSettings(["IndicatorsInputSourceDuration": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
        // A number out of range is clamped on import and on every read; a value that is not a number
        // never reaches the model.
        let high = Defaults.Key.validatedSettings(["IndicatorsInputSourceDuration": 9], ownBundleIdentifier: ownBundle)
        #expect(high.accepted["IndicatorsInputSourceDuration"] as? Double == 3)
        let low = Defaults.Key.validatedSettings(["IndicatorsInputSourceDuration": 0.1], ownBundleIdentifier: ownBundle)
        #expect(low.accepted["IndicatorsInputSourceDuration"] as? Double == 0.5)
        #expect(Defaults.Key.indicatorsInputSourceDuration.clamped(9, fallback: 1.5) == 3)
        #expect(Defaults.Key.indicatorsInputSourceDuration.clamped(0.1, fallback: 1.5) == 0.5)
        #expect(Defaults.Key.indicatorsInputSourceDuration.clamped(.nan, fallback: 1.5) == 1.5)
        // The model then snaps what it reads to the nearest choice (96-02's IndicatorLook).
        #expect(IndicatorLook.inputSourceDuration(Defaults.Key.indicatorsInputSourceDuration.clamped(9, fallback: 1.5)) == 3)
        #expect(IndicatorLook.inputSourceDuration(Defaults.Key.indicatorsInputSourceDuration.clamped(0.1, fallback: 1.5)) == 0.5)
        #expect(IndicatorLook.inputSourceDuration(1.7) == 1.5)
    }

    @Test("The Indicators volume and brightness switch is a bool and importable")
    func indicatorsVolumeBrightnessTravels() {
        #expect(Defaults.Key.indicatorsVolumeBrightness.rawValue == "IndicatorsVolumeBrightness")
        #expect(Defaults.Key.indicatorsVolumeBrightness.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.indicatorsVolumeBrightness))
        #expect(Defaults.Key.importableKinds["IndicatorsVolumeBrightness"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["IndicatorsVolumeBrightness": true], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["IndicatorsVolumeBrightness"])
        for refused: Any in [1.5, 2, "yes", ["a"]] {
            let result = Defaults.Key.validatedSettings(["IndicatorsVolumeBrightness": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
    }

    @Test("The Indicators Replace the system display switch is a bool and stays on this Mac")
    func indicatorsReplacesSystemDisplayStaysLocal() {
        #expect(Defaults.Key.indicatorsReplacesSystemDisplay.rawValue == "IndicatorsReplacesSystemDisplay")
        #expect(Defaults.Key.indicatorsReplacesSystemDisplay.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.indicatorsReplacesSystemDisplay))
        #expect(Defaults.Key.importableKinds["IndicatorsReplacesSystemDisplay"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["IndicatorsReplacesSystemDisplay": true, "ShowOnHover": true], ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["IndicatorsReplacesSystemDisplay"])
    }

    @Test("The notch hub's Bounce switch is a bool and importable")
    func notchHubBouncesTravels() {
        #expect(Defaults.Key.notchHubBounces.rawValue == "NotchHubBounces")
        #expect(Defaults.Key.notchHubBounces.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.notchHubBounces))
        #expect(Defaults.Key.importableKinds["NotchHubBounces"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["NotchHubBounces": false], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["NotchHubBounces"])
        for refused: Any in [1.5, 2, "yes", ["a"]] {
            let result = Defaults.Key.validatedSettings(["NotchHubBounces": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
    }

    @Test("The notch hub's Gestures switch is a bool and importable")
    func notchHubGesturesTravels() {
        #expect(Defaults.Key.notchHubGestures.rawValue == "NotchHubGestures")
        #expect(Defaults.Key.notchHubGestures.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.notchHubGestures))
        #expect(Defaults.Key.importableKinds["NotchHubGestures"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["NotchHubGestures": true], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["NotchHubGestures"])
        for refused: Any in [1.5, 2, "yes", ["a"]] {
            let result = Defaults.Key.validatedSettings(["NotchHubGestures": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
    }

    @Test("The display controls' brightness setting travels")
    func displayControlsBrightnessSettingTravels() {
        #expect(Defaults.Key.importableKinds["DisplayControlsBrightness"] == .bool)
        #expect(Defaults.Key.displayControlsBrightness.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.displayControlsBrightness))
        let accepted = Defaults.Key.validatedSettings(["DisplayControlsBrightness": false], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["DisplayControlsBrightness"])
        for refused: Any in [1.5, 2, "yes", ["a"]] {
            let result = Defaults.Key.validatedSettings(["DisplayControlsBrightness": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
    }

    @Test("The Shelf's style and location travel with a settings file, and only as whole numbers within their choices")
    func shelfStyleAndLocationTravel() {
        #expect(Defaults.Key.importableKinds["ShelfStyle"] == .number)
        #expect(Defaults.Key.importableKinds["IceBarLocation"] == .number)
        let accepted = Defaults.Key.validatedSettings(
            ["ShelfStyle": 1, "IceBarLocation": 3],
            ownBundleIdentifier: ownBundle
        )
        #expect(accepted.accepted.keys.sorted() == ["IceBarLocation", "ShelfStyle"])
        for key in ["ShelfStyle", "IceBarLocation"] {
            for refused: Double in [16, -1, 1.5, .nan] {
                let result = Defaults.Key.validatedSettings([key: refused], ownBundleIdentifier: ownBundle)
                #expect(result.accepted.isEmpty)
                #expect(result.ignored == [key])
            }
            let word = Defaults.Key.validatedSettings([key: "floating"], ownBundleIdentifier: ownBundle)
            #expect(word.accepted.isEmpty)
            #expect(word.ignored == [key])
        }
    }

    @Test("The Shelf's find, fold and closed-application settings travel as their kinds, the fold's state stays on this Mac")
    func shelfUpgradeSettings() {
        for key in ["ShelfFindsByTyping", "ShelfShowsClosedApps", "ShelfDragsTiles"] {
            #expect(Defaults.Key.importableKinds[key] == .bool)
            let result = Defaults.Key.validatedSettings([key: 1.5], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
        #expect(Defaults.Key.importableKinds["ShelfAlwaysHiddenFold"] == .number)
        let accepted = Defaults.Key.validatedSettings(["ShelfAlwaysHiddenFold": 1], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["ShelfAlwaysHiddenFold"])
        for refused: Double in [16, -1, 1.5, .nan] {
            let result = Defaults.Key.validatedSettings(["ShelfAlwaysHiddenFold": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
        }
        #expect(Defaults.Key.localOnlyKeys.contains(.shelfAlwaysHiddenFoldOpen))
        #expect(Defaults.Key.importableKinds["ShelfAlwaysHiddenFoldOpen"] == nil)
    }

    @Test("Smart Categories travels with a settings file, as a Boolean only")
    func smartCategoriesTravels() {
        #expect(Defaults.Key.smartCategories.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.smartCategories))
        #expect(Defaults.Key.importableKinds["SmartCategories"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["SmartCategories": false], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["SmartCategories"])
        for refused: Any in [1, 0.5, "yes"] {
            let result = Defaults.Key.validatedSettings(["SmartCategories": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
            #expect(result.ignored == ["SmartCategories"])
        }
    }

    @Test("The hidden item count setting travels with a settings file, as a Boolean only")
    func hiddenItemCountTravels() {
        #expect(Defaults.Key.showsHiddenItemCount.rawValue == "ShowsHiddenItemCount")
        #expect(Defaults.Key.showsHiddenItemCount.settingsKind == .bool)
        #expect(!Defaults.Key.localOnlyKeys.contains(.showsHiddenItemCount))
        #expect(Defaults.Key.importableKinds["ShowsHiddenItemCount"] == .bool)
        let accepted = Defaults.Key.validatedSettings(["ShowsHiddenItemCount": true], ownBundleIdentifier: ownBundle)
        #expect(accepted.accepted.keys.sorted() == ["ShowsHiddenItemCount"])
        for refused: Any in [1, 0.5, "yes"] {
            let result = Defaults.Key.validatedSettings(["ShowsHiddenItemCount": refused], ownBundleIdentifier: ownBundle)
            #expect(result.accepted.isEmpty)
            #expect(result.ignored == ["ShowsHiddenItemCount"])
        }
    }

    @Test("A settings file cannot drop event barrier exits")
    func settingsFileCannotDropBarrierExits() {
        #expect(Defaults.Key.localOnlyKeys.contains(.debugDropsBarrierExitEvent))
        #expect(Defaults.Key.importableKinds["DebugDropsBarrierExitEvent"] == nil)
        let result = Defaults.Key.validatedSettings(["DebugDropsBarrierExitEvent": true, "ShowOnHover": true], ownBundleIdentifier: ownBundle)
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["DebugDropsBarrierExitEvent"])
    }

    @Test("A settings file cannot hang item captures")
    func settingsFileCannotHangItemCaptures() {
        #expect(Defaults.Key.localOnlyKeys.contains(.debugHangsItemImageCapture))
        #expect(Defaults.Key.importableKinds["DebugHangsItemImageCapture"] == nil)
        let result = Defaults.Key.validatedSettings(["DebugHangsItemImageCapture": true, "ShowOnHover": true], ownBundleIdentifier: ownBundle)
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["DebugHangsItemImageCapture"])
    }

    @Test("The click bridge's main-thread fallback stays on this Mac")
    func clickBridgeOnMainThreadStaysLocal() {
        #expect(Defaults.Key.macOS27ClickBridgeOnMainThread.rawValue == "MacOS27ClickBridgeOnMainThread")
        #expect(Defaults.Key.macOS27ClickBridgeOnMainThread.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.macOS27ClickBridgeOnMainThread))
        #expect(Defaults.Key.importableKinds["MacOS27ClickBridgeOnMainThread"] == nil)
        let result = Defaults.Key.validatedSettings(["MacOS27ClickBridgeOnMainThread": true, "ShowOnHover": true], ownBundleIdentifier: ownBundle)
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["MacOS27ClickBridgeOnMainThread"])
    }

    @Test("Numbers out of range are clamped, and infinity and NaN refused")
    func numbersAreClamped() {
        let result = Defaults.Key.validatedSettings([
            "ItemSpacingOffset": 1e300,
            "RehideInterval": -5.0,
            "ShowOnHoverDelay": Double.nan,
            "TempShowInterval": Double.infinity,
            "SpacerWidth": 30.0,
        ], ownBundleIdentifier: ownBundle)
        #expect((result.accepted["ItemSpacingOffset"] as? Double) == 16)
        #expect((result.accepted["RehideInterval"] as? Double) == 0)
        #expect((result.accepted["SpacerWidth"] as? Double) == 30)
        #expect(result.ignored == ["ShowOnHoverDelay", "TempShowInterval"])
    }

    @Test("Whole numbers outside their range or with a fraction are refused")
    func wholeNumbersAreChecked() {
        let result = Defaults.Key.validatedSettings([
            "SpacerCount": 1e300,
            "IceBarLocation": 1.5,
            "RehideStrategy": -1,
            "NewItemsPlacement": 2,
            "SectionDividerStyle": 1.0,
        ], ownBundleIdentifier: ownBundle)
        #expect(result.accepted.keys.sorted() == ["NewItemsPlacement", "SectionDividerStyle"])
        #expect(result.ignored == ["IceBarLocation", "RehideStrategy", "SpacerCount"])
    }

    @Test("A number without a rule must still be finite")
    func numberWithoutRuleMustBeFinite() {
        let result = SettingsSchema.validated(
            ["Finite": 12.5, "Infinite": -Double.infinity],
            kinds: ["Finite": .number, "Infinite": .number]
        )
        #expect(result.accepted.keys.sorted() == ["Finite"])
        #expect(result.ignored == ["Infinite"])
    }

    @Test("Every numeric setting has a rule")
    func everyNumericSettingHasARule() {
        for key in Defaults.Key.allCases where key.settingsKind == .number {
            #expect(key.numberRule != nil, "\(key.rawValue) has no range")
        }
        for key in Defaults.Key.allCases where key.settingsKind != .number {
            #expect(key.numberRule == nil)
        }
    }

    @Test("Stored numbers are clamped when they are read")
    func storedNumbersAreClamped() {
        #expect(Defaults.Key.itemSpacingOffset.clamped(1e300, fallback: 0) == 16)
        #expect(Defaults.Key.itemSpacingOffset.clamped(-1e300, fallback: 0) == -16)
        #expect(Defaults.Key.itemSpacingOffset.clamped(.nan, fallback: 4) == 4)
        #expect(Defaults.Key.tempShowInterval.clamped(60, fallback: 15) == 30)
        #expect(Defaults.Key.showOnHoverDelay.clamped(.infinity, fallback: 0.2) == 0.2)
        #expect(Defaults.Key.rehideInterval.clamped(12, fallback: 15) == 12)
    }

    @Test("Stored key names never change")
    func storedKeyNamesNeverChange() {
        // Renaming a stored key would lose every user's setting and break the import of
        // Ice's settings.
        #expect(Defaults.Key.showHolzBarIcon.rawValue == "ShowIceIcon")
        #expect(Defaults.Key.useShelf.rawValue == "UseIceBar")
        #expect(Defaults.Key.hasImportedPreviousSettings.rawValue == "HasImportedIceSettings")
        #expect(Defaults.Key.macOS27ShelfWaitsForRefresh.rawValue == "MacOS27IceBarWaitsForRefresh")
        #expect(Defaults.Key.debugDropsBarrierExitEvent.rawValue == "DebugDropsBarrierExitEvent")
        #expect(Defaults.Key.debugHangsItemImageCapture.rawValue == "DebugHangsItemImageCapture")
        #expect(Defaults.Key.hotkeys.rawValue == "Hotkeys")
        #expect(Defaults.Key.menuBarAppearanceConfigurationV2.rawValue == "MenuBarAppearanceConfigurationV2")
        #expect(Defaults.Key.holzBarIconShowsCaptureDot.rawValue == "HolzBarIconShowsCaptureDot")
        #expect(Defaults.Key.widgets.rawValue == "Widgets")
        #expect(Defaults.Key.widgetShortcutNames.rawValue == "WidgetShortcutNames")
    }

    @Test("The module switches travel with the settings")
    func moduleSwitchesAreImportable() {
        #expect(Defaults.Key.enabledModules.rawValue == "EnabledModules")
        #expect(!Defaults.Key.localOnlyKeys.contains(.enabledModules))
        #expect(Defaults.Key.importableKinds["EnabledModules"] == .stringArray)
        let result = Defaults.Key.validatedSettings(
            ["EnabledModules": ["notchHub", "widgets"], "ShowOnHover": true], ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted["EnabledModules"] as? [String] == ["notchHub", "widgets"])
        #expect(Defaults.Key.validatedSettings(["EnabledModules": "notchHub"], ownBundleIdentifier: ownBundle).ignored == ["EnabledModules"])
    }

    @Test("A settings file never carries or changes the safety switches")
    func settingsFileLeavesSafetySwitches() {
        #expect(Defaults.Key.settingsFileExcludedKeys == [.holzBarIconShowsCaptureDot])
        #expect(Defaults.Key.staysOutOfSettingsFiles("HolzBarIconShowsCaptureDot"))
        #expect(!Defaults.Key.staysOutOfSettingsFiles("ShowOnHover"))
        #expect(!Defaults.Key.staysOutOfSettingsFiles("holzbariconshowscapturedot"))
        // They are not local-only: the Thaw import, which shows every change first, may set
        // them, and its undo record keeps them.
        for key in Defaults.Key.settingsFileExcludedKeys {
            #expect(!Defaults.Key.localOnlyKeys.contains(key))
            #expect(Defaults.Key.importableKinds[key.rawValue] == .bool)
        }
    }

    @Test("A setting holzBar does not have is skipped, and the others are read")
    func unknownSettingIsSkipped() {
        let result = Defaults.Key.validatedSettings(["AutoZenWhileSharingScreen": true, "ShowOnHover": true], ownBundleIdentifier: ownBundle)
        #expect(result.ignored == ["AutoZenWhileSharingScreen"])
        #expect(result.accepted["ShowOnHover"] as? Bool == true)
    }

    @Test("A file import removes the settings the file lacks")
    func importRemovesMissingKeys() {
        let removed = Defaults.Key.keysRemoved(
            applying: ["A": 1],
            over: ["C": 2, "A": 0, "B": 1]
        )
        #expect(removed == ["B", "C"])
    }

    @Test("A setting in both is never removed")
    func keyInBothIsKept() {
        let current: [String: Any] = ["A": 0, "B": 1]
        let accepted: [String: Any] = ["A": 1, "B": 2]
        #expect(Defaults.Key.keysRemoved(applying: accepted, over: current).isEmpty)
    }

    @Test("Settings keep their kinds")
    func settingsKeepTheirKinds() {
        #expect(Defaults.Key.hotkeys.settingsKind == .dictionary)
        #expect(Defaults.Key.showOnHover.settingsKind == .bool)
        #expect(Defaults.Key.holzBarIconShowsCaptureDot.settingsKind == .bool)
        #expect(Defaults.Key.showsHiddenItemCount.settingsKind == .bool)
        #expect(Defaults.Key.showOnHoverDelay.settingsKind == .number)
        #expect(Defaults.Key.layoutProfiles.settingsKind == .data)
        #expect(Defaults.Key.automationRules.settingsKind == .data)
        #expect(Defaults.Key.knownItemTags.settingsKind == .stringArray)
        #expect(Defaults.Key.currentLayoutProfile.settingsKind == .string)
    }

    @Test("The lock for hidden items and the assistant flag are local to the Mac")
    func localKeys() {
        #expect(Defaults.Key.localOnlyKeys.contains(.lockHiddenItems))
        #expect(Defaults.Key.localOnlyKeys.contains(.cleanUpOffered))
        let result = Defaults.Key.validatedSettings(["LockHiddenItems": false, "ShowOnHover": true], ownBundleIdentifier: ownBundle)
        #expect(result.ignored == ["LockHiddenItems"])
        #expect(result.accepted["ShowOnHover"] as? Bool == true)
    }

    @Test("An imported rule list loses the rules that use a script")
    func importedRulesLoseScripts() throws {
        let plain = AutomationRule(
            name: "Plain",
            clauses: [AutomationClause(condition: .lowPowerMode)],
            action: .keepAwake(true)
        )
        let scripted = AutomationRule(
            name: "Scripted",
            clauses: [AutomationClause(condition: .lowPowerMode)],
            action: .runScript("go.sh")
        )
        let data = try JSONEncoder().encode([plain, scripted])
        let result = Defaults.Key.validatedSettings(["AutomationRules": data], ownBundleIdentifier: ownBundle)
        let accepted = try #require(result.accepted["AutomationRules"] as? Data)
        let rules = try JSONDecoder().decode([AutomationRule].self, from: accepted)
        #expect(rules == [plain])
        let broken = Defaults.Key.validatedSettings(["AutomationRules": Data("nonsense".utf8)], ownBundleIdentifier: ownBundle)
        #expect(broken.accepted["AutomationRules"] == nil)
        #expect(broken.ignored == ["AutomationRules"])
    }

    @Test("The widgets travel, their Shortcut names stay")
    func widgetsTravelShortcutNamesStay() {
        #expect(Defaults.Key.widgets.settingsKind == .data)
        #expect(Defaults.Key.widgetShortcutNames.settingsKind == .dictionary)
        #expect(!Defaults.Key.localOnlyKeys.contains(.widgets))
        #expect(Defaults.Key.localOnlyKeys.contains(.widgetShortcutNames))
        #expect(Defaults.Key.importableKinds["Widgets"] == .data)
        #expect(Defaults.Key.importableKinds["WidgetShortcutNames"] == nil)
        let result = Defaults.Key.validatedSettings([
            "WidgetShortcutNames": ["0A1B2C3D-0000-4000-8000-000000000001": "Focus"],
            "ShowOnHover": true,
        ], ownBundleIdentifier: ownBundle)
        #expect(result.ignored == ["WidgetShortcutNames"])
        #expect(result.accepted["ShowOnHover"] as? Bool == true)
    }

    @Test("An imported widget list is normalised before it is applied (T-35)")
    func importedWidgetsAreNormalised() throws {
        let elements: [[String: Any]] = (0...WidgetDefinition.maximumCount).map { index in
            [
                "id": UUID().uuidString,
                "kind": "text",
                "source": "cpu",
                "preset": "percent",
                "refreshSeconds": 5,
                "shortcutName": "Secret \(index)",
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: elements)
        let result = Defaults.Key.validatedSettings(["Widgets": data], ownBundleIdentifier: ownBundle)
        let accepted = try #require(result.accepted["Widgets"] as? Data)
        #expect(result.ignored.isEmpty)
        let objects = try #require(try JSONSerialization.jsonObject(with: accepted) as? [[String: Any]])
        #expect(objects.count == WidgetDefinition.maximumCount)
        #expect(objects.allSatisfy { $0["shortcutName"] == nil })
        #expect(WidgetList.decode(accepted).count == WidgetDefinition.maximumCount)
        let broken = Defaults.Key.validatedSettings(["Widgets": Data(#"{"kind": "text"}"#.utf8)], ownBundleIdentifier: ownBundle)
        #expect(broken.accepted["Widgets"] == nil)
        #expect(broken.ignored == ["Widgets"])
    }

    @Test("A settings file never conceals holzBar itself in the macOS 27 layout")
    func settingsFileCannotConcealHolzBar() throws {
        let widget = "holzBar.Widget.0A1B2C3D-0000-4000-8000-000000000001"
        let result = Defaults.Key.validatedSettings(
            ["MacOS27Layout": ["com.holzcloud.holzBar": 2, "com.holzcloud.holzbar": 1, "com.example.tool": 1, widget: 1]],
            ownBundleIdentifier: ownBundle
        )
        let layout = try #require(result.accepted["MacOS27Layout"] as? [String: Int])
        #expect(layout == ["com.example.tool": 1, widget: 1])
        #expect(result.ignored.isEmpty)

        // The identifier is the caller's: another build's own bundle is the one refused.
        let fork = Defaults.Key.validatedSettings(
            ["MacOS27Layout": ["com.example.fork": 2, "com.holzcloud.holzBar": 1]],
            ownBundleIdentifier: "com.example.fork"
        )
        #expect(fork.accepted["MacOS27Layout"] as? [String: Int] == ["com.holzcloud.holzBar": 1])
    }

    @Test("A settings file over 8 MB is refused before it is read")
    func settingsFileSizeLimit() {
        #expect(SettingsSchema.maximumImportSize == 8 * 1024 * 1024)
        #expect(SettingsSchema.acceptsImport(ofSize: 0))
        #expect(SettingsSchema.acceptsImport(ofSize: 8 * 1024 * 1024))
        #expect(!SettingsSchema.acceptsImport(ofSize: 8 * 1024 * 1024 + 1))
    }
}
