// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("URLCommand")
struct URLCommandTests {
    /// The command in `string`, or `nil` when it is none (or not even a URL).
    private func parse(_ string: String) -> URLCommand? {
        guard let url = URL(string: string) else {
            return nil
        }
        return URLCommand(url: url, scheme: "holzbar")
    }

    /// The action of the command in `string`, or `nil` when it is no command.
    private func action(_ string: String) -> URLCommand.Action? {
        parse(string)?.action
    }

    @Test("A command and its argument are read")
    func commandAndArgument() throws {
        let command = try #require(parse("holzbar://toggle/always-hidden"))
        #expect(command.name == "toggle")
        #expect(command.arguments == ["always-hidden"])
    }

    @Test("Profile names keep their case and spaces")
    func profileNameKeepsCaseAndSpaces() throws {
        let command = try #require(parse("holzbar://profile/My%20Work"))
        #expect(command.name == "profile")
        #expect(command.arguments == ["My Work"])
    }

    @Test("An encoded slash stays in the profile name")
    func encodedSlashStaysInProfileName() {
        // Integrations/Raycast/holzbar-profile.sh encodes "/" for this.
        #expect(action("holzbar://profile/Home%2FOffice") == .applyProfile("Home/Office"))
        #expect(action("holzbar://profile/Home/Office") == .applyProfile("Home"))
    }

    @Test("The command is case-insensitive")
    func commandIsCaseInsensitive() throws {
        let command = try #require(parse("HOLZBAR://Toggle/Hidden"))
        #expect(command.name == "toggle")
        #expect(command.arguments == ["Hidden"])
    }

    @Test("Another scheme is not a command")
    func anotherScheme() {
        #expect(parse("https://holzcloud.ch/toggle") == nil)
    }

    @Test("A URL without a command is ignored")
    func urlWithoutCommand() {
        #expect(parse("holzbar:") == nil)
        #expect(parse("holzbar:///") == nil)
    }

    @Test("A command without arguments has none")
    func commandWithoutArguments() throws {
        let command = try #require(parse("holzbar://settings"))
        #expect(command.name == "settings")
        #expect(command.arguments.isEmpty)
    }

    @Test("Show and hide pick the section")
    func showAndHidePickSection() {
        #expect(action("holzbar://show/always-hidden") == .show(.alwaysHidden))
        #expect(action("holzbar://toggle/AlwaysHidden") == .toggle(.alwaysHidden))
        #expect(action("holzbar://hide") == .hide(.hidden))
        #expect(action("holzbar://show/hidden") == .show(.hidden))
    }

    @Test("The old Shelf command still works")
    func oldShelfCommandWorks() throws {
        let shelf = try #require(parse("holzbar://shelf/toggle"))
        let iceBar = try #require(parse("holzbar://ice-bar/toggle"))
        #expect(shelf.action == .toggleShelf)
        #expect(iceBar.action == shelf.action)
    }

    @Test("A profile needs a name")
    func profileNeedsName() {
        #expect(action("holzbar://profile") == .unknown)
        #expect(action("holzbar://profile/Work") == .applyProfile("Work"))
    }

    @Test("An automation rule is turned on or off by name")
    func automationRules() {
        #expect(action("holzbar://automation/enable/Office") == .automationRule(name: "Office", isEnabled: true))
        #expect(action("holzbar://automation/DISABLE/Night%20shift") == .automationRule(name: "Night shift", isEnabled: false))
        #expect(action("holzbar://automation") == .unknown)
        #expect(action("holzbar://automation/enable") == .unknown)
        #expect(action("holzbar://automation/list") == .unknown)
        #expect(action("holzbar://automation/create/Office") == .unknown)
    }

    @Test("Unknown commands are recognised")
    func unknownCommands() {
        #expect(action("holzbar://launch-rockets") == .unknown)
    }

    @Test("Every other command maps to its action")
    func otherCommands() {
        #expect(action("holzbar://search") == .search)
        #expect(action("holzbar://settings") == .settings)
        #expect(action("holzbar://auto-rehide/toggle") == .toggleAutoRehide)
        #expect(action("holzbar://application-menus/toggle") == .toggleApplicationMenus)
    }

    /// Every action, with a sample argument.
    private let allActions: [URLCommand.Action] = [
        .toggle(.hidden),
        .show(.alwaysHidden),
        .hide(.hidden),
        .search,
        .settings,
        .toggleShelf,
        .toggleAutoRehide,
        .toggleApplicationMenus,
        .applyProfile("Work"),
        .automationRule(name: "Office", isEnabled: true),
        .unknown,
    ]

    @Test("Only lasting changes ask first")
    func lastingChangesAsk() {
        let asking: [URLCommand.Action] = [
            .applyProfile("Work"),
            .automationRule(name: "Office", isEnabled: true),
            .toggleShelf,
            .toggleAutoRehide,
        ]
        for action in allActions {
            let expected: URLCommand.Decision = asking.contains(action) ? .ask : .perform
            #expect(action.decision == expected)
        }
    }

    @Test("The throttle lets 8 commands through in 2 seconds")
    func throttleLimit() {
        var throttle = URLCommand.Throttle()
        let start = ContinuousClock.now
        for index in 0..<URLCommand.Throttle.limit {
            let allowed = throttle.allows(at: start.advanced(by: .milliseconds(index * 10)))
            #expect(allowed)
        }
        let ninth = throttle.allows(at: start.advanced(by: .milliseconds(100)))
        #expect(!ninth)
        // Refused calls are not recorded: they cannot keep the window full.
        for _ in 0..<10 {
            let refused = throttle.allows(at: start.advanced(by: .milliseconds(1000)))
            #expect(!refused)
        }
        let afterWindow = throttle.allows(at: start.advanced(by: .seconds(2)))
        #expect(afterWindow)
    }

    @Test("Commands spread over more than 2 seconds are all allowed")
    func throttleAllowsSlowCommands() {
        var throttle = URLCommand.Throttle()
        let start = ContinuousClock.now
        for index in 0..<40 {
            let allowed = throttle.allows(at: start.advanced(by: .milliseconds(index * 300)))
            #expect(allowed)
        }
    }
}
