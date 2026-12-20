//
//  LocalAccessActions.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// What the app does for a tool call of an AI assistant.
///
/// The status is the text of the Shortcuts action and the AppleScript command, with no name in
/// it. A change to a section will go through the path of every other change from outside: the limit on commands and the refusal on a display set to Collapse
/// apply, and nothing changes while the menu bar manager is off. No call reads or changes
/// anything that a `holzbar://` URL cannot, and no text holds the name of an app, a menu bar
/// item, a network, a device or a profile.
@MainActor
enum LocalAccessActions {
    static func perform(_ action: MCPAction, appState: AppState) async -> MCPCallResult {
        guard appState.isSetUp else {
            return ("holzBar is not ready yet.", true)
        }
        switch action {
        case .getStatus:
            // Works while the menu bar manager is off.
            let text = await LocalStatusReader.read(appState: appState)
            if text.utf8.count > MCPProtocol.maximumMessageBytes {
                return ("Result too large.", true)
            }
            return (text, false)
        case .section(let verb, let section):
            return change(verb, section, appState: appState)
        }
    }

    private static func change(_ verb: MCPSectionVerb, _ section: MCPSection, appState: AppState) -> MCPCallResult {
        ("Nothing changed.", true)
    }
}
