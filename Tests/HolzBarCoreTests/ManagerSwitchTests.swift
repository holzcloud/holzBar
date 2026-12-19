// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("Manage the menu bar switch")
struct ManagerSwitchTests {
    private let ownBundle = "com.holzcloud.holzBar"

    @Test("Nothing stored means on, a stored value is what it says")
    func storedValue() {
        #expect(ManagerSwitch.isOn(stored: nil))
        #expect(ManagerSwitch.isOn(stored: true))
        #expect(!ManagerSwitch.isOn(stored: false))
    }

    @Test("The target passes through while on and is always empty while off")
    func target() {
        let sets: [Set<String>] = [["a", "b"], ["c"]]
        #expect(ManagerSwitch.target(sets, isOn: true) == sets)
        #expect(ManagerSwitch.target(sets, isOn: false).isEmpty)
        #expect(ManagerSwitch.target([], isOn: true).isEmpty)
        #expect(ManagerSwitch.target([], isOn: false).isEmpty)
    }

    @Test("Both dividers are out while off; on, the always-hidden one follows its setting")
    func dividers() {
        for alwaysHidden in [false, true] {
            for enabled in [false, true] {
                #expect(!ManagerSwitch.dividerBelongsInMenuBar(
                    isAlwaysHidden: alwaysHidden, alwaysHiddenEnabled: enabled, isOn: false
                ))
            }
        }
        #expect(ManagerSwitch.dividerBelongsInMenuBar(isAlwaysHidden: false, alwaysHiddenEnabled: false, isOn: true))
        #expect(ManagerSwitch.dividerBelongsInMenuBar(isAlwaysHidden: false, alwaysHiddenEnabled: true, isOn: true))
        #expect(!ManagerSwitch.dividerBelongsInMenuBar(isAlwaysHidden: true, alwaysHiddenEnabled: false, isOn: true))
        #expect(ManagerSwitch.dividerBelongsInMenuBar(isAlwaysHidden: true, alwaysHiddenEnabled: true, isOn: true))
    }

    @Test("The Shelf is never used while off and follows the request while on")
    func shelf() {
        #expect(!ManagerSwitch.usesShelf(requested: true, isOn: false))
        #expect(!ManagerSwitch.usesShelf(requested: false, isOn: false))
        #expect(ManagerSwitch.usesShelf(requested: true, isOn: true))
        #expect(!ManagerSwitch.usesShelf(requested: false, isOn: true))
    }

    @Test("Automatic layout work is allowed only while on")
    func automaticWork() {
        #expect(ManagerSwitch.allowsAutomaticLayoutWork(isOn: true))
        #expect(!ManagerSwitch.allowsAutomaticLayoutWork(isOn: false))
    }

    @Test("A launch sets up with the switch off whatever the permissions are, and as before with it on")
    func launchRule() {
        #expect(ManagerSwitch.launchSetsUp(isOn: false, permissionsAreMissing: true))
        #expect(ManagerSwitch.launchSetsUp(isOn: false, permissionsAreMissing: false))
        #expect(ManagerSwitch.launchSetsUp(isOn: true, permissionsAreMissing: false))
        #expect(!ManagerSwitch.launchSetsUp(isOn: true, permissionsAreMissing: true))
    }

    @Test("The Accessibility check restarts on activation only while on")
    func accessibilityPolling() {
        #expect(ManagerSwitch.pollsForAccessibility(isOn: true))
        #expect(!ManagerSwitch.pollsForAccessibility(isOn: false))
    }

    @Test("Monitors may run with the switch on, and with it off only once Accessibility is granted")
    func monitorsGate() {
        #expect(ManagerSwitch.monitorsMayRun(isOn: true, hasAccessibility: false))
        #expect(ManagerSwitch.monitorsMayRun(isOn: true, hasAccessibility: true))
        #expect(!ManagerSwitch.monitorsMayRun(isOn: false, hasAccessibility: false))
        #expect(ManagerSwitch.monitorsMayRun(isOn: false, hasAccessibility: true))
    }

    @Test("A click on the icon toggles the section while on, opens the hub or else the menu while off")
    func iconClick() {
        #expect(ManagerSwitch.iconClick(isOn: true, hubIsActive: true) == .toggleSection)
        #expect(ManagerSwitch.iconClick(isOn: true, hubIsActive: false) == .toggleSection)
        #expect(ManagerSwitch.iconClick(isOn: false, hubIsActive: true) == .openHub)
        #expect(ManagerSwitch.iconClick(isOn: false, hubIsActive: false) == .showMenu)
    }

    @Test("The menu offers the manager's commands only while on")
    func menuCommands() {
        #expect(ManagerSwitch.menuOffersSectionCommands(isOn: true))
        #expect(!ManagerSwitch.menuOffersSectionCommands(isOn: false))
    }

    @Test("The switch is a local-only Boolean that no settings file can set")
    func keyStaysLocal() {
        #expect(Defaults.Key.managesMenuBar.rawValue == "ManagesMenuBar")
        #expect(Defaults.Key.managesMenuBar.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.managesMenuBar))
        #expect(Defaults.Key.importableKinds["ManagesMenuBar"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["ManagesMenuBar": false, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["ManagesMenuBar"])
    }
}
