//
//  HolzBarScripting.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit

// holzBar's AppleScript dictionary (`Resources/holzBar.sdef`).
//
// A script can show, hide and toggle a section, apply a profile, turn a rule on or off, read a
// few names and read the status text. The status command only reads and returns text: the
// closed list of fields of the Shortcuts action, with no name in it. A script cannot create,
// change or delete a rule, a profile, a script or a setting, and it cannot touch scripts at all. Every command is turned into the same
// `URLCommand` that `holzbar://` URLs use, so it gets the same decision: lasting changes ask
// the user first, and a display set to Collapse keeps its hidden items hidden. holzBar sends
// no Apple events itself.

/// The base of the commands of the dictionary. A subclass names the URL command it stands for.
@objc(HolzBarScriptCommand)
nonisolated class HolzBarScriptCommand: NSScriptCommand {
    /// The command to hand to the URL command path, given the direct parameter.
    func urlCommand(for parameter: String?) -> URLCommand? {
        nil
    }

    override func performDefaultImplementation() -> Any? {
        let command = urlCommand(for: directParameter as? String)
        // Apple events arrive on the main thread.
        let failure: (number: Int, message: String)? = MainActor.assumeIsolated {
            guard let appState = AppState.current, appState.isSetUp else {
                return (-1708, String(localized: "holzBar is not ready yet."))
            }
            guard let command else {
                return (-1708, String(localized: "holzBar does not know that command."))
            }
            if let message = Self.unknownTarget(of: command, appState: appState) {
                return (-1728, message)
            }
            URLCommands.perform(command, appState: appState)
            return nil
        }
        if let failure {
            fail(number: failure.number, message: failure.message)
        }
        return nil
    }

    /// Why the command names something that does not exist, if it does. A script gets an
    /// error for a profile or a rule that is not there; a URL is ignored.
    @MainActor
    private static func unknownTarget(of command: URLCommand, appState: AppState) -> String? {
        switch command.action {
        case .applyProfile(let name):
            appState.profiles.profile(named: name) == nil ? String(localized: "There is no layout profile with that name.") : nil
        case .automationRule(let name, _):
            appState.automation.rule(named: name) == nil ? String(localized: "There is no automation rule with that name.") : nil
        default:
            nil
        }
    }

    private func fail(number: Int, message: String) {
        scriptErrorNumber = number
        scriptErrorString = message
    }
}

@objc(HolzBarSectionCommand)
nonisolated class HolzBarSectionCommand: HolzBarScriptCommand {
    var verb: String { "toggle" }

    override func urlCommand(for parameter: String?) -> URLCommand? {
        let name = parameter?.lowercased().replacingOccurrences(of: " ", with: "-") ?? "hidden"
        guard ["hidden", "always-hidden"].contains(name) else {
            return nil
        }
        return URLCommand(name: verb, arguments: [name])
    }
}

@objc(HolzBarShowSectionCommand)
nonisolated final class HolzBarShowSectionCommand: HolzBarSectionCommand {
    override var verb: String { "show" }
}

@objc(HolzBarHideSectionCommand)
nonisolated final class HolzBarHideSectionCommand: HolzBarSectionCommand {
    override var verb: String { "hide" }
}

@objc(HolzBarToggleSectionCommand)
nonisolated final class HolzBarToggleSectionCommand: HolzBarSectionCommand {}

@objc(HolzBarApplyProfileCommand)
nonisolated final class HolzBarApplyProfileCommand: HolzBarScriptCommand {
    override func urlCommand(for parameter: String?) -> URLCommand? {
        parameter.flatMap { $0.isEmpty ? nil : URLCommand(name: "profile", arguments: [$0]) }
    }
}

@objc(HolzBarEnableRuleCommand)
nonisolated final class HolzBarEnableRuleCommand: HolzBarScriptCommand {
    override func urlCommand(for parameter: String?) -> URLCommand? {
        parameter.flatMap { $0.isEmpty ? nil : URLCommand(name: "automation", arguments: ["enable", $0]) }
    }
}

@objc(HolzBarDisableRuleCommand)
nonisolated final class HolzBarDisableRuleCommand: HolzBarScriptCommand {
    override func urlCommand(for parameter: String?) -> URLCommand? {
        parameter.flatMap { $0.isEmpty ? nil : URLCommand(name: "automation", arguments: ["disable", $0]) }
    }
}

// MARK: - Status

/// Returns the status text of the Shortcuts action "Get holzBar Status", byte for byte. It does
/// not go through the URL command path: it reads and changes nothing. The Apple event waits for
/// the read (up to a few seconds) without blocking the main thread: the command is suspended
/// and finishes when the text is there.
@objc(HolzBarReadStatusCommand)
nonisolated final class HolzBarReadStatusCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        // Apple events arrive on the main thread.
        let state: AppState? = MainActor.assumeIsolated {
            guard let appState = AppState.current, appState.isSetUp else {
                return nil
            }
            return appState
        }
        guard let state else {
            scriptErrorNumber = -1708
            scriptErrorString = String(localized: "holzBar is not ready yet.")
            return nil
        }
        suspendExecution()
        let finish = ResumeBox(command: self)
        Task { @MainActor in
            finish.resume(withResult: await LocalStatusReader.read(appState: state))
        }
        return nil
    }
}

/// Hands the suspended command to the task that resumes it. The command is touched only on the
/// main actor, where the task runs.
private nonisolated final class ResumeBox: @unchecked Sendable {
    private let command: NSScriptCommand

    init(command: NSScriptCommand) {
        self.command = command
    }

    @MainActor
    func resume(withResult result: String) {
        command.resumeExecution(withResult: result)
    }
}

// MARK: - Properties of the application

/// What a script can read. Only names the user chose, and Booleans; no paths, no network names,
/// no app lists and nothing about scripts.
extension NSApplication {
    @objc var holzBarProfileNames: [String] {
        AppState.current?.profiles.profiles.map(\.name) ?? []
    }

    @objc var holzBarCurrentProfile: String? {
        AppState.current?.profiles.currentProfileName
    }

    @objc var holzBarRuleNames: [String] {
        AppState.current?.automation.rules.map(\.name) ?? []
    }

    @objc var holzBarEnabledRuleNames: [String] {
        AppState.current?.automation.rules.filter(\.isEnabled).map(\.name) ?? []
    }

    @objc var holzBarHiddenSectionIsShown: Bool {
        AppState.current?.menuBarManager.section(withName: .hidden)?.isHidden == false
    }
}
