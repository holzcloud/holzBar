//
//  LocalMCPTools.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

// The tools an AI assistant on this Mac may call, and the check of their arguments. The names,
// descriptions and texts are for the assistant and are not translated.
//
// No tool takes or returns the name of an app, a menu bar item, a network, a device or a
// profile, and none changes anything but the state of a section.

/// What a section tool does to its section.
nonisolated enum MCPSectionVerb: String, Equatable, Sendable {
    case show
    case hide
    case toggle
}

/// The sections a tool may change.
nonisolated enum MCPSection: String, Equatable, Sendable {
    case hidden
    case alwaysHidden
}

/// A tool call whose arguments were checked.
nonisolated enum MCPAction: Equatable, Sendable {
    case getStatus
    case section(MCPSectionVerb, MCPSection)

    /// The tool the action stands for.
    var toolName: String {
        switch self {
        case .getStatus: "get_status"
        case .section(let verb, _): "\(verb.rawValue)_section"
        }
    }

    /// The arguments in their canonical form, never copied from what the assistant sent.
    var arguments: [String: MCPJSON] {
        switch self {
        case .getStatus: [:]
        case .section(_, let section): ["section": .string(section.rawValue)]
        }
    }
}

/// What the check of a call found.
nonisolated enum MCPToolValidation: Equatable, Sendable {
    case action(MCPAction)
    /// The call names a tool but its arguments are wrong; the text names no value of them.
    case invalid(text: String)
    case unknownTool
}

/// A tool as `tools/list` shows it.
nonisolated struct MCPToolDefinition: Equatable, Sendable {
    let name: String
    let title: String
    let description: String
    /// The schema of the arguments, which never allows more than it lists.
    let inputSchema: MCPJSON

    /// The tool as a JSON object.
    var json: MCPJSON {
        .object([
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
        ])
    }
}

nonisolated enum MCPTools {
    /// The tools, in the order `tools/list` gives them.
    static let all: [MCPToolDefinition] = [
        MCPToolDefinition(
            name: "get_status",
            title: "Get holzBar status",
            description: "Returns what holzBar knows about this Mac and about itself as JSON text: the menu bar manager, the sections, the modules, the system values, the input device as a kind and a count, and the network type. It holds no names of apps, menu bar items, networks, devices or profiles.",
            inputSchema: .object(["type": .string("object"), "additionalProperties": .bool(false)])
        ),
        MCPToolDefinition(
            name: "show_section",
            title: "Show a menu bar section",
            description: "Reveals the hidden or the always-hidden menu bar section. holzBar may ignore it: while the menu bar manager is off, on a display set to collapse, or after too many commands in a short time. Read the status to see the result. No names of menu bar items are available.",
            inputSchema: sectionSchema
        ),
        MCPToolDefinition(
            name: "hide_section",
            title: "Hide a menu bar section",
            description: "Hides the hidden or the always-hidden menu bar section again. holzBar may ignore it while the menu bar manager is off or after too many commands in a short time. Read the status to see the result.",
            inputSchema: sectionSchema
        ),
        MCPToolDefinition(
            name: "toggle_section",
            title: "Toggle a menu bar section",
            description: "Shows the section if it is hidden and hides it if it is shown. holzBar may ignore it: while the menu bar manager is off, on a display set to collapse, or after too many commands in a short time. Read the status to see the result.",
            inputSchema: sectionSchema
        ),
    ]

    /// The names of the tools.
    static let names = all.map(\.name)

    /// The schema of the three section tools.
    private static let sectionSchema: MCPJSON = .object([
        "type": .string("object"),
        "properties": .object([
            "section": .object([
                "type": .string("string"),
                "enum": .array([.string(MCPSection.hidden.rawValue), .string(MCPSection.alwaysHidden.rawValue)]),
                "description": .string("The section: hidden or alwaysHidden."),
            ]),
        ]),
        "required": .array([.string("section")]),
        "additionalProperties": .bool(false),
    ])

    private static let statusTakesNothing = "Invalid arguments: this tool takes no arguments."
    private static let sectionIsRequired = "Invalid arguments: 'section' is required and must be 'hidden' or 'alwaysHidden'."
    private static let onlySection = "Invalid arguments: this tool takes only 'section'."

    /// Checks a call.
    ///
    /// - Parameters:
    ///   - name: The tool's name.
    ///   - arguments: The arguments the assistant sent.
    static func action(forName name: String, arguments: [String: MCPJSON]) -> MCPToolValidation {
        switch name {
        case "get_status":
            return arguments.isEmpty ? .action(.getStatus) : .invalid(text: statusTakesNothing)
        case "show_section", "hide_section", "toggle_section":
            guard let verb = MCPSectionVerb(rawValue: String(name.dropLast("_section".count))) else {
                return .unknownTool
            }
            // Exact and case-sensitive: the value is one of two words.
            guard
                case .string(let word)? = arguments["section"],
                let section = MCPSection(rawValue: word)
            else {
                return .invalid(text: sectionIsRequired)
            }
            guard arguments.count == 1 else {
                return .invalid(text: onlySection)
            }
            return .action(.section(verb, section))
        default:
            return .unknownTool
        }
    }
}
