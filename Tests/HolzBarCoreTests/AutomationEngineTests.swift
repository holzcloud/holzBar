// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("AutomationEngine")
struct AutomationEngineTests {
    private typealias Engine = AutomationEngine

    private func rule(
        _ name: String,
        _ conditions: [AutomationCondition],
        match: AutomationMatch = .all,
        action: AutomationAction,
        restores: Bool = true
    ) -> AutomationRule {
        AutomationRule(
            name: name,
            match: match,
            clauses: conditions.map { AutomationClause(condition: $0) },
            action: action,
            restoresWhenEnded: restores
        )
    }

    private let office = AutomationCondition.displayConnected("DISPLAY-1")
    private let battery = AutomationCondition.power(.battery)

    private func facts(
        displays: Set<String> = [],
        power: AutomationPowerSource = .adapter
    ) -> AutomationFacts {
        AutomationFacts(powerSource: power, connectedDisplays: displays)
    }

    private func run(
        _ rules: [AutomationRule],
        _ facts: AutomationFacts,
        profile: String? = "Home",
        keepsAwake: Bool = false,
        state: Engine.State = Engine.State(),
        allowsScripts: Bool = true
    ) -> Engine.Result {
        Engine.evaluate(
            rules: rules,
            facts: facts,
            context: Engine.Context(currentProfile: profile, isKeepAwakeOn: keepsAwake),
            state: state,
            allowsScripts: allowsScripts
        )
    }

    @Test("A rule acts once when it becomes true, not while it stays true")
    func actsOnce() {
        let rules = [rule("Office", [office], action: .applyProfile("Office"))]
        let first = run(rules, facts(displays: ["DISPLAY-1"]))
        #expect(first.effects == [.applyProfile("Office")])
        let second = run(rules, facts(displays: ["DISPLAY-1"]), profile: "Home", state: first.state)
        #expect(second.effects.isEmpty)
    }

    @Test("A mood is applied once, and the one before comes back when the rule ends")
    func moodRule() {
        let rules = [rule("Office look", [office], action: .applyMood("Day"))]
        let context = Engine.Context(currentProfile: nil, currentMood: "Night")
        let started = Engine.evaluate(rules: rules, facts: facts(displays: ["DISPLAY-1"]), context: context, state: Engine.State())
        #expect(started.effects == [.applyMood("Day")])
        let after = Engine.Context(currentProfile: nil, currentMood: "Day")
        let ended = Engine.evaluate(rules: rules, facts: facts(), context: after, state: started.state)
        #expect(ended.effects == [.applyMood("Night")])
    }

    @Test("A look changed by hand has no mood to go back to")
    func moodWithoutPrevious() {
        let rules = [rule("Office look", [office], action: .applyMood("Day"))]
        let context = Engine.Context(currentProfile: nil, currentMood: nil)
        let started = Engine.evaluate(rules: rules, facts: facts(displays: ["DISPLAY-1"]), context: context, state: Engine.State())
        let after = Engine.Context(currentProfile: nil, currentMood: "Day")
        let ended = Engine.evaluate(rules: rules, facts: facts(), context: after, state: started.state)
        #expect(ended.effects.isEmpty)
    }

    @Test("A rule that is not true does nothing")
    func staysQuiet() {
        let rules = [rule("Office", [office], action: .applyProfile("Office"))]
        #expect(run(rules, facts()).effects.isEmpty)
    }

    @Test("The previous profile comes back when the rule ends")
    func restoresPrevious() {
        let rules = [rule("Office", [office], action: .applyProfile("Office"))]
        let started = run(rules, facts(displays: ["DISPLAY-1"]), profile: "Home")
        let ended = run(rules, facts(), profile: "Office", state: started.state)
        #expect(ended.effects == [.applyProfile("Home")])
        #expect(ended.state.active.isEmpty)
        #expect(ended.state.undo.isEmpty)
    }

    @Test("The previous profile stays away when the rule is told not to restore")
    func keepsWhenAsked() {
        let rules = [rule("Office", [office], action: .applyProfile("Office"), restores: false)]
        let started = run(rules, facts(displays: ["DISPLAY-1"]))
        let ended = run(rules, facts(), profile: "Office", state: started.state)
        #expect(ended.effects.isEmpty)
    }

    @Test("The user's own change in the meantime is not overwritten")
    func respectsUserChange() {
        let rules = [rule("Office", [office], action: .applyProfile("Office"))]
        let started = run(rules, facts(displays: ["DISPLAY-1"]))
        let ended = run(rules, facts(), profile: "Travel", state: started.state)
        #expect(ended.effects.isEmpty)
    }

    @Test("The profile that is already applied is not applied again")
    func skipsActiveProfile() {
        let rules = [rule("Office", [office], action: .applyProfile("Office"))]
        let result = run(rules, facts(displays: ["DISPLAY-1"]), profile: "Office")
        #expect(result.effects.isEmpty)
        #expect(result.state.active.count == 1)
        #expect(result.state.undo.isEmpty)
    }

    @Test("All clauses must hold, or any of them")
    func allAndAny() {
        let clauses = [office, battery]
        let all = [rule("All", clauses, action: .keepAwake(true))]
        let any = [rule("Any", clauses, match: .any, action: .keepAwake(true))]
        let onlyDisplay = facts(displays: ["DISPLAY-1"])
        #expect(run(all, onlyDisplay).effects.isEmpty)
        #expect(run(any, onlyDisplay).effects == [.setKeepAwake(true)])
        #expect(run(all, facts(displays: ["DISPLAY-1"], power: .battery)).effects == [.setKeepAwake(true)])
    }

    @Test("Keeping the Mac awake is undone when the rule ends")
    func keepAwakeRestores() {
        let rules = [rule("Power", [battery], action: .keepAwake(true))]
        let started = run(rules, facts(power: .battery))
        #expect(started.effects == [.setKeepAwake(true)])
        let ended = Engine.evaluate(
            rules: rules,
            facts: facts(),
            context: Engine.Context(currentProfile: "Home", isKeepAwakeOn: true),
            state: started.state
        )
        #expect(ended.effects == [.setKeepAwake(false)])
    }

    @Test("A Mac that is already kept awake needs no new effect")
    func keepAwakeAlreadyOn() {
        let rules = [rule("Power", [battery], action: .keepAwake(true))]
        let result = Engine.evaluate(
            rules: rules,
            facts: facts(power: .battery),
            context: Engine.Context(currentProfile: nil, isKeepAwakeOn: true),
            state: Engine.State()
        )
        #expect(result.effects.isEmpty)
        #expect(result.state.undo.isEmpty)
    }

    @Test("The VPN condition reads the network kinds")
    func vpnCondition() {
        let vpn = AutomationCondition.network(.vpn)
        #expect(vpn.evaluate(in: AutomationFacts(networkKinds: [.wifi, .vpn])) == true)
        #expect(vpn.evaluate(in: AutomationFacts(networkKinds: [.wifi])) == false)
        #expect(vpn.evaluate(in: AutomationFacts()) == nil)
    }

    @Test("The sound output and Bluetooth conditions read their own facts and observers")
    func audioAndBluetoothConditions() {
        let headphones = AutomationCondition.audioOutput("Headphones")
        let pods = AutomationCondition.bluetoothConnected("Pods")
        let onHeadphones = AutomationFacts(audioOutputName: "Headphones")
        let onSpeakers = AutomationFacts(audioOutputName: "Speakers")
        let podsOn = AutomationFacts(connectedBluetoothDevices: ["Pods", "Mouse"])
        let podsOff = AutomationFacts(connectedBluetoothDevices: ["Mouse"])
        let unknown = AutomationFacts()
        #expect(headphones.evaluate(in: onHeadphones) == true)
        #expect(headphones.evaluate(in: onSpeakers) == false)
        #expect(headphones.evaluate(in: unknown) == nil)
        #expect(pods.evaluate(in: podsOn) == true)
        #expect(pods.evaluate(in: podsOff) == false)
        #expect(pods.evaluate(in: unknown) == nil)
        #expect(headphones.source == .audioOutput)
        #expect(pods.source == .bluetooth)
        #expect(headphones.isValid)
        #expect(pods.isValid)
        #expect(AutomationCondition.audioOutput("").isValid == false)
    }

    @Test("The camera and microphone conditions read their own facts and one observer")
    func captureConditions() {
        let facts = AutomationFacts(isCameraInUse: true, isMicrophoneInUse: false)
        #expect(AutomationCondition.cameraInUse.evaluate(in: facts) == true)
        #expect(AutomationCondition.microphoneInUse.evaluate(in: facts) == false)
        #expect(AutomationCondition.cameraInUse.evaluate(in: AutomationFacts()) == nil)
        #expect(AutomationCondition.microphoneInUse.evaluate(in: AutomationFacts()) == nil)
        #expect(AutomationCondition.cameraInUse.source == .capture)
        #expect(AutomationCondition.microphoneInUse.source == .capture)
        #expect(AutomationCondition.cameraInUse.isValid)
        let call = rule("Call", [.cameraInUse], action: .keepAwake(true))
        #expect(AutomationRule.sources(of: [call]) == [.capture])
    }

    @Test("The first rule that applies a profile wins; the other waits")
    func firstProfileWins() {
        let rules = [
            rule("A", [office], action: .applyProfile("A")),
            rule("B", [office], action: .applyProfile("B")),
        ]
        let first = run(rules, facts(displays: ["DISPLAY-1"]))
        #expect(first.effects == [.applyProfile("A")])
        #expect(first.state.active == [rules[0].id])
        // Once the first is gone, its change is undone and the second may act.
        let withoutFirst = [rules[1]]
        let later = run(withoutFirst, facts(displays: ["DISPLAY-1"]), profile: "A", state: first.state)
        #expect(later.effects == [.applyProfile("Home"), .applyProfile("B")])
    }

    @Test("A removed or disabled rule ends like a rule that stopped being true")
    func removedRuleEnds() {
        var rules = [rule("Office", [office], action: .applyProfile("Office"))]
        let started = run(rules, facts(displays: ["DISPLAY-1"]))
        rules[0].isEnabled = false
        let ended = run(rules, facts(displays: ["DISPLAY-1"]), profile: "Office", state: started.state)
        #expect(ended.effects == [.applyProfile("Home")])
    }

    @Test("An unknown fact never makes a clause true, even when negated")
    func unknownFacts() {
        let wifi = AutomationCondition.wifiNetwork("Home")
        let plain = AutomationClause(condition: wifi)
        let negated = AutomationClause(condition: wifi, isNegated: true)
        let unknown = AutomationFacts()
        #expect(plain.evaluate(in: unknown) == nil)
        #expect(negated.evaluate(in: unknown) == nil)
        #expect(plain.evaluate(in: AutomationFacts(wifiName: "Home")) == true)
        #expect(negated.evaluate(in: AutomationFacts(wifiName: "Home")) == false)
        #expect(negated.evaluate(in: AutomationFacts(wifiName: "Cafe")) == true)
    }

    @Test("A rule without clauses never holds")
    func emptyRule() {
        let empty = rule("Empty", [], action: .keepAwake(true))
        #expect(!empty.isMet(in: facts()))
        #expect(!empty.isValid)
    }

    @Test("A time span inside one day")
    func daytimeWindow() {
        let window = AutomationTimeWindow(startMinute: 9 * 60, endMinute: 17 * 60, weekdays: [2, 3, 4, 5, 6])
        #expect(window.contains(minuteOfDay: 9 * 60, weekday: 2))
        #expect(window.contains(minuteOfDay: 16 * 60 + 59, weekday: 6))
        #expect(!window.contains(minuteOfDay: 17 * 60, weekday: 2))
        #expect(!window.contains(minuteOfDay: 12 * 60, weekday: 1))
    }

    @Test("A time span over midnight belongs to the day it starts")
    func overnightWindow() {
        let window = AutomationTimeWindow(startMinute: 22 * 60, endMinute: 6 * 60, weekdays: [6])
        #expect(window.contains(minuteOfDay: 23 * 60, weekday: 6))
        #expect(window.contains(minuteOfDay: 2 * 60, weekday: 7))
        #expect(!window.contains(minuteOfDay: 2 * 60, weekday: 6))
        #expect(!window.contains(minuteOfDay: 23 * 60, weekday: 7))
        let sundayMorning = AutomationTimeWindow(startMinute: 22 * 60, endMinute: 6 * 60, weekdays: [7])
        #expect(sundayMorning.contains(minuteOfDay: 60, weekday: 1))
    }

    @Test("Without weekdays a span runs every day; an empty span never")
    func everyDay() {
        let window = AutomationTimeWindow(startMinute: 60, endMinute: 120, weekdays: [])
        #expect(window.contains(minuteOfDay: 90, weekday: 4))
        let empty = AutomationTimeWindow(startMinute: 60, endMinute: 60, weekdays: [])
        #expect(!empty.contains(minuteOfDay: 60, weekday: 4))
    }

    @Test("Every kind of condition reads its own fact")
    func conditionKinds() {
        let facts = AutomationFacts(
            powerSource: .battery,
            batteryPercent: 15,
            isLowPowerMode: true,
            runningApps: ["com.example.a"],
            frontmostApp: "com.example.b",
            minuteOfDay: 600,
            weekday: 3,
            connectedDisplays: ["D"],
            networkKinds: [.wifi, .expensive],
            wifiName: "Home"
        )
        #expect(AutomationCondition.power(.battery).evaluate(in: facts) == true)
        #expect(AutomationCondition.power(.adapter).evaluate(in: facts) == false)
        #expect(AutomationCondition.batteryBelow(20).evaluate(in: facts) == true)
        #expect(AutomationCondition.batteryBelow(15).evaluate(in: facts) == false)
        #expect(AutomationCondition.lowPowerMode.evaluate(in: facts) == true)
        #expect(AutomationCondition.appRunning("com.example.a").evaluate(in: facts) == true)
        #expect(AutomationCondition.appFrontmost("com.example.a").evaluate(in: facts) == false)
        #expect(AutomationCondition.displayConnected("D").evaluate(in: facts) == true)
        #expect(AutomationCondition.network(.ethernet).evaluate(in: facts) == false)
        #expect(AutomationCondition.network(.expensive).evaluate(in: facts) == true)
        #expect(AutomationCondition.wifiNetwork("Home").evaluate(in: facts) == true)
    }

    @Test("A rule survives a JSON round trip")
    func codable() throws {
        let original = rule(
            "Night",
            [
                .time(AutomationTimeWindow(startMinute: 1320, endMinute: 360, weekdays: [1, 7])),
                .appRunning("com.example.a"),
            ],
            match: .any,
            action: .showSection(.alwaysHidden)
        )
        let data = try JSONEncoder().encode([original])
        let decoded = try JSONDecoder().decode([AutomationRule].self, from: data)
        #expect(decoded == [original])
    }

    @Test("Validation drops rules out of range and keeps at most fifty")
    func validation() {
        let good = rule("Good", [.batteryBelow(20)], action: .keepAwake(true))
        let badBattery = rule("Bad", [.batteryBelow(120)], action: .keepAwake(true))
        let badName = rule("", [.lowPowerMode], action: .keepAwake(true))
        let longSSID = rule("Long", [.wifiNetwork(String(repeating: "a", count: 33))], action: .keepAwake(true))
        let badProfile = rule("Profile", [.lowPowerMode], action: .applyProfile(""))
        let validated = AutomationRule.validated([good, badBattery, badName, longSSID, badProfile, good])
        #expect(validated == [good])

        let many = (0..<60).map { rule("Rule \($0)", [.lowPowerMode], action: .keepAwake(true)) }
        #expect(AutomationRule.validated(many).count == AutomationRule.maximumCount)
    }

    @Test("The observers needed are those of the enabled rules")
    func neededSources() {
        var timeRule = rule(
            "Time",
            [.time(AutomationTimeWindow(startMinute: 60, endMinute: 120, weekdays: []))],
            action: .keepAwake(true)
        )
        let powerRule = rule("Power", [battery, .batteryBelow(20)], action: .keepAwake(true))
        #expect(AutomationRule.sources(of: [timeRule, powerRule]) == [.time, .power])
        timeRule.isEnabled = false
        #expect(AutomationRule.sources(of: [timeRule, powerRule]) == [.power])
        #expect(AutomationRule.sources(of: []).isEmpty)
        #expect(AutomationRule.timeWindows(of: [timeRule, powerRule]).isEmpty)
    }

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        return calendar
    }

    private func date(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    @Test("The next boundary is the nearest start or end, wrapping past midnight")
    func nextBoundary() {
        let windows = [AutomationTimeWindow(startMinute: 9 * 60, endMinute: 17 * 60, weekdays: [])]
        let utc = calendar("UTC")
        #expect(AutomationSchedule.secondsUntilNextBoundary(of: windows, after: date(utc, 2027, 1, 5, 8), calendar: utc) == 3600.0)
        #expect(AutomationSchedule.secondsUntilNextBoundary(of: windows, after: date(utc, 2027, 1, 5, 12), calendar: utc) == 5.0 * 3600)
        #expect(AutomationSchedule.secondsUntilNextBoundary(of: windows, after: date(utc, 2027, 1, 5, 17), calendar: utc) == 16.0 * 3600)
        #expect(AutomationSchedule.secondsUntilNextBoundary(of: [], after: date(utc, 2027, 1, 5, 8), calendar: utc) == nil)
    }

    @Test("The next boundary is right on a day with a daylight saving change")
    func nextBoundaryAcrossDaylightSaving() {
        let windows = [AutomationTimeWindow(startMinute: 4 * 60, endMinute: 4 * 60 + 1, weekdays: [])]
        let newYork = calendar("America/New_York")
        // Spring forward 2027-03-14: 01:30 to 04:00 is 1.5 hours of real time, not 2.5.
        let spring = date(newYork, 2027, 3, 14, 1, 30)
        #expect(AutomationSchedule.secondsUntilNextBoundary(of: windows, after: spring, calendar: newYork) == 1.5 * 3600)
        // Fall back 2027-11-07: 01:30 (the first one) to 04:00 is 3.5 hours of real time.
        let fall = Date(timeIntervalSince1970: date(newYork, 2027, 11, 7, 0, 30).timeIntervalSince1970 + 3600)
        #expect(AutomationSchedule.secondsUntilNextBoundary(of: windows, after: fall, calendar: newYork) == 3.5 * 3600)
    }

    @Test("Answers combine with unknown ones staying unknown unless another decides")
    func combine() {
        #expect(AutomationMatch.all.combine([true, true]) == true)
        #expect(AutomationMatch.all.combine([true, nil]) == nil)
        #expect(AutomationMatch.all.combine([false, nil]) == false)
        #expect(AutomationMatch.any.combine([false, nil]) == nil)
        #expect(AutomationMatch.any.combine([true, nil]) == true)
        #expect(AutomationMatch.any.combine([false, false]) == false)
        #expect(AutomationMatch.all.combine([]) == nil)
    }

    @Test("An item follows its rule: holds while the condition holds, still when unknown")
    func itemFollowsRule() throws {
        let rule = rule(
            "VPN item",
            [.network(.vpn)],
            action: .showItemOnlyWhile(itemKey: "com.example.vpn:VPN", hiding: .alwaysHidden)
        )
        let holds = try #require(ItemVisibility.follow(of: rule, facts: AutomationFacts(networkKinds: [.vpn])))
        #expect(holds.itemKey == "com.example.vpn:VPN" && holds.holds == true)
        // The Always hidden choice hides in the third section.
        #expect(holds.hiding == 2)
        let fails = try #require(ItemVisibility.follow(of: rule, facts: AutomationFacts(networkKinds: [.wifi])))
        #expect(fails.holds == false)
        // The facts do not tell: the rule is followed, but nothing is known.
        let unknown = try #require(ItemVisibility.follow(of: rule, facts: AutomationFacts()))
        #expect(unknown.holds == nil)
        var off = rule
        off.isEnabled = false
        #expect(ItemVisibility.follow(of: off, facts: AutomationFacts(networkKinds: [.vpn])) == nil)
        let other = self.rule("Other", [.network(.vpn)], action: .keepAwake(true))
        #expect(ItemVisibility.follow(of: other, facts: AutomationFacts(networkKinds: [.vpn])) == nil)
        let hidden = self.rule(
            "Hidden item",
            [.network(.vpn)],
            action: .showItemOnlyWhile(itemKey: "a:A", hiding: .hidden)
        )
        #expect(ItemVisibility.follow(of: hidden, facts: AutomationFacts(networkKinds: [.vpn]))?.hiding == 1)
    }

    @Test("With the always-hidden section off, a rule hides into Hidden and settles there")
    func alwaysHiddenRuleFoldsWhenSectionIsOff() throws {
        let rule = rule(
            "VPN item",
            [.network(.vpn)],
            action: .showItemOnlyWhile(itemKey: "com.example.vpn:VPN", hiding: .alwaysHidden)
        )
        let facts = AutomationFacts(networkKinds: [.wifi])
        #expect(ItemVisibility.follow(of: rule, facts: facts, alwaysHiddenEnabled: true)?.hiding == 2)
        let folded = try #require(ItemVisibility.follow(of: rule, facts: facts, alwaysHiddenEnabled: false))
        #expect(folded.hiding == 1 && folded.holds == false)
        // The item sits in Hidden, where the folded layout puts it: no move, not on the first look
        // and not after holzBar had put it in always-hidden while the section was on.
        let first = ItemVisibility.decide(holds: false, hiding: folded.hiding, actual: 1, memory: ItemRuleMemory())
        #expect(first.moveTo == nil && first.revert == nil)
        var memory = ItemRuleMemory()
        memory.applied = .init(section: 2, isHiding: true)
        let after = ItemVisibility.decide(holds: false, hiding: folded.hiding, actual: 1, memory: memory)
        #expect(after.moveTo == nil && after.revert == nil)
        // A visible item is moved to Hidden, and deciding again there yields no move.
        let move = ItemVisibility.decide(holds: false, hiding: folded.hiding, actual: 0, memory: ItemRuleMemory())
        #expect(move.moveTo == 1)
        let again = ItemVisibility.decide(holds: false, hiding: folded.hiding, actual: 1, memory: move.memory)
        #expect(again.moveTo == nil && again.revert == nil)
    }

    @Test("An item has one rule, and only the rules that are on control it")
    func itemRules() throws {
        let first = rule("A", [battery], action: .showItemOnlyWhile(itemKey: "a:A", hiding: .hidden))
        var second = rule("B", [battery], action: .showItemOnlyWhile(itemKey: "b:B", hiding: .hidden))
        second.isEnabled = false
        let other = rule("Other", [battery], action: .keepAwake(true))
        let rules = [first, second, other]
        #expect(ItemVisibility.controlledKeys(in: rules) == ["a:A"])
        #expect(ItemVisibility.rule(forItemKey: "b:B", in: rules)?.id == second.id)
        #expect(ItemVisibility.rule(forItemKey: "c:C", in: rules) == nil)

        // A new rule for an item that has one replaces it; the other rules stay.
        let replacement = rule("A again", [battery], action: .showItemOnlyWhile(itemKey: "a:A", hiding: .alwaysHidden))
        let saved = ItemVisibility.saving(replacement, in: rules)
        #expect(saved.map(\.name) == ["B", "Other", "A again"])
        // Saving the same rule again edits it in place.
        var edited = replacement
        edited.name = "Edited"
        #expect(ItemVisibility.saving(edited, in: saved).map(\.name) == ["B", "Other", "Edited"])
        // A rule that is not valid, or not of this kind, changes nothing.
        var invalid = replacement
        invalid.clauses = []
        #expect(ItemVisibility.saving(invalid, in: rules) == rules)
        #expect(ItemVisibility.saving(other, in: rules) == rules)
    }

    @Test("A full list takes no new item rule")
    func itemRuleLimit() {
        let full = (0..<AutomationRule.maximumCount).map { rule("R\($0)", [battery], action: .keepAwake(true)) }
        let added = rule("New", [battery], action: .showItemOnlyWhile(itemKey: "a:A", hiding: .hidden))
        #expect(ItemVisibility.saving(added, in: full) == full)
    }

    @Test("A profile leaves the items that rules control where they are")
    func controlledItemsAreRemoved() {
        let sections = ["a:A": 1, "b:B": 2, "c:C": 0]
        let kept = ItemVisibility.removingControlled(from: sections) { $0 == "a:A" }
        #expect(kept == ["b:B": 2, "c:C": 0])
        #expect(ItemVisibility.removingControlled(from: sections) { _ in false } == sections)
    }

    @Test("The engine leaves rules that follow a condition to the item logic")
    func engineSkipsItemRules() {
        let rule = rule(
            "Item",
            [battery],
            action: .showItemOnlyWhile(itemKey: "com.example.app:Item", hiding: .hidden)
        )
        let result = run([rule], facts(power: .battery))
        #expect(result.effects.isEmpty)
        #expect(result.state.active.isEmpty)
        #expect(rule.isValid)
        #expect(!AutomationAction.showItemOnlyWhile(itemKey: "", hiding: .hidden).isValid)
    }

    @Test("A script runs once when its rule starts, and not again when it ends unless asked")
    func scriptAction() {
        let rules = [rule("Backup", [battery], action: .runScript("backup.sh"), restores: false)]
        let started = run(rules, facts(power: .battery))
        #expect(started.effects == [.runScript("backup.sh", .ruleStarted)])
        let again = run(rules, facts(power: .battery), state: started.state)
        #expect(again.effects.isEmpty)
        let ended = run(rules, facts(), state: again.state)
        #expect(ended.effects.isEmpty)
    }

    @Test("A script runs again with rule-ended when its rule ends and the end option is on")
    func scriptEndRun() {
        let rules = [rule("Backup", [battery], action: .runScript("backup.sh"), restores: true)]
        let started = run(rules, facts(power: .battery))
        #expect(started.effects == [.runScript("backup.sh", .ruleStarted)])
        #expect(started.state.undo[rules[0].id]?.restore == .runScript("backup.sh", .ruleEnded))
        let again = run(rules, facts(power: .battery), state: started.state)
        #expect(again.effects.isEmpty)
        let ended = run(rules, facts(), state: again.state)
        #expect(ended.effects == [.runScript("backup.sh", .ruleEnded)])
        #expect(ended.state.active.isEmpty)
        #expect(ended.state.undo.isEmpty)
        let afterwards = run(rules, facts(), state: ended.state)
        #expect(afterwards.effects.isEmpty)
    }

    @Test("Disabling or removing an active script rule runs its end script")
    func scriptEndOnDisable() {
        var rules = [rule("Backup", [battery], action: .runScript("backup.sh"), restores: true)]
        let started = run(rules, facts(power: .battery))
        rules[0].isEnabled = false
        let disabled = run(rules, facts(power: .battery), state: started.state)
        #expect(disabled.effects == [.runScript("backup.sh", .ruleEnded)])
        let removed = run([], facts(power: .battery), state: started.state)
        #expect(removed.effects == [.runScript("backup.sh", .ruleEnded)])
    }

    @Test("A script runs when its rule starts again after it ended")
    func scriptRunsAgainAfterEnd() {
        let rules = [rule("Backup", [battery], action: .runScript("backup.sh"), restores: true)]
        let started = run(rules, facts(power: .battery))
        let ended = run(rules, facts(), state: started.state)
        let restarted = run(rules, facts(power: .battery), state: ended.state)
        #expect(restarted.effects == [.runScript("backup.sh", .ruleStarted)])
    }

    @Test("A change from outside runs no end script and keeps no undo entry for it")
    func outsideChangeRunsNoEndScript() {
        var rules = [rule("Backup", [battery], action: .runScript("backup.sh"), restores: true)]
        let started = run(rules, facts(power: .battery))
        rules[0].isEnabled = false
        let outside = run(rules, facts(power: .battery), state: started.state, allowsScripts: false)
        #expect(outside.effects.isEmpty)
        #expect(outside.state.active.isEmpty)
        #expect(outside.state.undo.isEmpty)
        let later = run(rules, facts(power: .battery), state: outside.state, allowsScripts: true)
        #expect(later.effects.isEmpty)
    }

    @Test("A script rule does not start in a pass from outside and starts in the next pass that allows it")
    func outsideChangeStartsNoScript() {
        let rules = [rule("Backup", [battery], action: .runScript("backup.sh"), restores: true)]
        let held = run(rules, facts(power: .battery), allowsScripts: false)
        #expect(held.effects.isEmpty)
        #expect(held.state.active.isEmpty)
        let later = run(rules, facts(power: .battery), state: held.state)
        #expect(later.effects == [.runScript("backup.sh", .ruleStarted)])
    }

    @Test("A pass from outside still starts and ends every other kind of rule")
    func outsideChangeLeavesOtherRules() {
        let rules = [
            rule("Profile", [office], action: .applyProfile("Office")),
            rule("Peek", [battery], action: .showSection(.hidden)),
            rule("Awake", [battery], action: .keepAwake(true)),
        ]
        let on = facts(displays: ["DISPLAY-1"], power: .battery)
        let held = run(rules, on, allowsScripts: false)
        let normal = run(rules, on)
        #expect(held == normal)
        #expect(held.effects == [.applyProfile("Office"), .showSection(.hidden), .setKeepAwake(true)])
        let endedHeld = run(rules, facts(), profile: "Office", keepsAwake: true, state: held.state, allowsScripts: false)
        let endedNormal = run(rules, facts(), profile: "Office", keepsAwake: true, state: normal.state)
        #expect(endedHeld == endedNormal)
        #expect(endedHeld.effects.contains(.applyProfile("Home")))
    }

    @Test("Script conditions are asked on the events of power, network, apps and displays, never a timer")
    func scriptEventSources() {
        let condition = rule("Check", [.scriptSucceeds("check.sh")], action: .keepAwake(true))
        #expect(AutomationRule.sources(of: [condition]) == [.scripts])
        #expect(AutomationRule.observedSources(of: [condition]) == [.scripts, .power, .network, .runningApps, .displays])
        #expect(!AutomationRule.observedSources(of: [condition]).contains(.time))
        var disabled = condition
        disabled.isEnabled = false
        #expect(AutomationRule.observedSources(of: [disabled]).isEmpty)
        let plain = rule("Power", [battery], action: .keepAwake(true))
        #expect(AutomationRule.observedSources(of: [plain]) == AutomationRule.sources(of: [plain]))
        // A script action alone asks no condition and needs no extra observer.
        let action = rule("Go", [battery], action: .runScript("go.sh"))
        #expect(AutomationRule.observedSources(of: [action]) == [.power])
    }

    @Test("A script condition reads the last answer and is unknown without one")
    func scriptCondition() {
        let condition = AutomationCondition.scriptSucceeds("check.sh")
        var known = AutomationFacts()
        #expect(condition.evaluate(in: known) == nil)
        known.scriptResults = ["check.sh": true, "other.sh": false]
        #expect(condition.evaluate(in: known) == true)
        known.scriptResults["check.sh"] = false
        #expect(condition.evaluate(in: known) == false)
        #expect(condition.source == .scripts)
        #expect(!AutomationCondition.scriptSucceeds("../x").isValid)
    }

    @Test("An imported list loses its script rules and keeps the others")
    func importDropsScriptRules() throws {
        let plain = rule("Plain", [battery], action: .keepAwake(true))
        let withCondition = rule("A", [.scriptSucceeds("check.sh")], action: .keepAwake(true))
        let withAction = rule("B", [battery], action: .runScript("go.sh"))
        let data = try JSONEncoder().encode([plain, withCondition, withAction])
        let stripped = try #require(AutomationRule.removingScriptRules(from: data))
        let rules = try JSONDecoder().decode([AutomationRule].self, from: stripped)
        #expect(rules == [plain])
        #expect(AutomationRule.removingScriptRules(from: Data("nonsense".utf8)) == nil)
        #expect(withCondition.usesScript && withAction.usesScript && !plain.usesScript)
        #expect(AutomationRule.scriptRuleCount(in: data) == 2)
        #expect(AutomationRule.scriptRuleCount(in: Data("nonsense".utf8)) == 0)
    }

    @Test("One unreadable rule neither drops the list nor is lost by a save")
    func unreadableRuleIsKept() throws {
        let good = rule("Good", [battery], action: .keepAwake(true))
        let encoded = try JSONEncoder().encode(good)
        let goodObject = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let unknown: [String: Any] = ["id": UUID().uuidString, "name": "Future", "clauses": [["condition": ["somethingNew": [:]]]]]
        let data = try JSONSerialization.data(withJSONObject: [unknown, goodObject])

        let list = try #require(AutomationRuleList.decode(data))
        #expect(list.rules == [good])
        #expect(list.unreadable.count == 1)
        #expect(AutomationRule.validated(list.rules) == [good])

        let saved = try AutomationRuleList.encode(rules: list.rules, unreadable: list.unreadable)
        let again = try #require(AutomationRuleList.decode(saved))
        #expect(again.rules == [good])
        #expect(again.unreadable == list.unreadable)

        let imported = try #require(AutomationRule.removingScriptRules(from: data))
        #expect(try JSONDecoder().decode([AutomationRule].self, from: imported) == [good])
        #expect(AutomationRuleList.decode(Data("nonsense".utf8)) == nil)
        #expect(try AutomationRuleList.decode(AutomationRuleList.encode(rules: [], unreadable: []))?.rules == [])
    }

    @Test("A stored rule with an action holzBar does not have is skipped, kept, and costs no other rule")
    func unknownActionIsSkipped() throws {
        let good = rule("Good", [battery], action: .keepAwake(true))
        let goodObject = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(good)) as? [String: Any])
        var old = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(rule("Quiet", [battery], action: .keepAwake(true)))) as? [String: Any])
        old["action"] = ["zen": ["_0": true]]
        let data = try JSONSerialization.data(withJSONObject: [old, goodObject])

        let list = try #require(AutomationRuleList.decode(data))
        #expect(list.rules == [good])
        #expect(list.unreadable.count == 1)
        let saved = try AutomationRuleList.encode(rules: list.rules, unreadable: list.unreadable)
        #expect(AutomationRuleList.decode(saved) == list)
        let imported = try #require(AutomationRule.removingScriptRules(from: data))
        #expect(try JSONDecoder().decode([AutomationRule].self, from: imported) == [good])
    }
}
