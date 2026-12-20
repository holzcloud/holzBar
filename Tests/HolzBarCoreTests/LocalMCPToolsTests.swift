// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("LocalMCPTools")
struct LocalMCPToolsTests {
    private static let sectionTools = ["show_section", "hide_section", "toggle_section"]

    @Test("The tools are the status and the three section tools, and none names a profile")
    func names() {
        #expect(MCPTools.names == ["get_status", "show_section", "hide_section", "toggle_section"])
        #expect(!MCPTools.names.contains { $0.contains("profile") })
        #expect(MCPTools.all.map(\.name) == MCPTools.names)
    }

    @Test("Every schema is an object that allows nothing beyond what it lists")
    func schemas() {
        for tool in MCPTools.all {
            let schema = tool.inputSchema.objectValue
            #expect(schema?["type"] == .string("object"), "\(tool.name)")
            #expect(schema?["additionalProperties"] == .bool(false), "\(tool.name)")
        }
        for name in Self.sectionTools {
            let schema = MCPTools.all.first { $0.name == name }?.inputSchema.objectValue
            let section = schema?["properties"]?.objectValue?["section"]?.objectValue
            #expect(section?["enum"] == .array([.string("hidden"), .string("alwaysHidden")]))
            #expect(schema?["required"] == .array([.string("section")]))
            #expect(schema?["properties"]?.objectValue?.keys.sorted() == ["section"])
        }
    }

    @Test("A section tool with a valid section is the matching action")
    func validSections() {
        let verbs: [(String, MCPSectionVerb)] = [("show_section", .show), ("hide_section", .hide), ("toggle_section", .toggle)]
        let sections: [(String, MCPSection)] = [("hidden", .hidden), ("alwaysHidden", .alwaysHidden)]
        for (name, verb) in verbs {
            for (word, section) in sections {
                #expect(MCPTools.action(forName: name, arguments: ["section": .string(word)]) == .action(.section(verb, section)))
            }
        }
    }

    @Test("Any other section, a missing one or an extra property is invalid, and the text names no value")
    func invalidSections() {
        let marker = "zz-marker-zz"
        let bad: [MCPJSON] = [
            .string("Hidden"), .string("always-hidden"), .string(""), .int(1), .null,
            .array([.string("hidden")]), .string(String(repeating: "x", count: 70000)), .string(marker),
        ]
        let required = "Invalid arguments: 'section' is required and must be 'hidden' or 'alwaysHidden'."
        for name in Self.sectionTools {
            for value in bad {
                #expect(MCPTools.action(forName: name, arguments: ["section": value]) == .invalid(text: required), "\(name)")
            }
            #expect(MCPTools.action(forName: name, arguments: [:]) == .invalid(text: required))
            #expect(MCPTools.action(forName: name, arguments: [marker: .string("hidden")]) == .invalid(text: required))
            let extra = MCPTools.action(forName: name, arguments: ["section": .string("hidden"), marker: .string(marker)])
            #expect(extra == .invalid(text: "Invalid arguments: this tool takes only 'section'."))
            if case .invalid(let text) = extra {
                #expect(!text.contains(marker))
            }
        }
    }

    @Test("get_status takes no arguments")
    func statusArguments() {
        #expect(MCPTools.action(forName: "get_status", arguments: [:]) == .action(.getStatus))
        let invalid = MCPTools.action(forName: "get_status", arguments: ["zz-marker-zz": .bool(true)])
        #expect(invalid == .invalid(text: "Invalid arguments: this tool takes no arguments."))
    }

    @Test("A name that is none of the four is unknown, whatever it looks like")
    func unknownNames() {
        for name in ["list_profiles", "apply_profile", "get_Status", "", "show_section ", "section", "_section"] {
            #expect(MCPTools.action(forName: name, arguments: [:]) == .unknownTool, "\(name)")
        }
    }

    @Test("The descriptions say what the tool may not do, and only the status one speaks of profiles")
    func descriptions() {
        for tool in MCPTools.all {
            let text = tool.description.lowercased()
            #expect(text.contains("profile") == (tool.name == "get_status"), "\(tool.name)")
        }
        for name in Self.sectionTools {
            let tool = MCPTools.all.first { $0.name == name }
            #expect(tool?.description.contains("Read the status") == true, "\(name)")
        }
        let status = MCPTools.all.first { $0.name == "get_status" }
        #expect(status?.description.contains("no names") == true)
        #expect(status?.description.contains("or profiles") == true)
    }

    @Test("An action gives back the tool and arguments it was made from")
    func actionNames() {
        for action in [MCPAction.getStatus, .section(.show, .hidden), .section(.toggle, .alwaysHidden), .section(.hide, .hidden)] {
            #expect(MCPTools.names.contains(action.toolName))
            #expect(MCPTools.action(forName: action.toolName, arguments: action.arguments) == .action(action))
        }
    }
}
