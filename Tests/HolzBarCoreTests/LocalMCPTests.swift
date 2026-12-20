// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("LocalMCP")
struct LocalMCPTests {
    // MARK: Helpers

    private static let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}"#

    /// What a run of one line gave: the reply, the calls the closure saw and the session after.
    private struct Run {
        var reply: String?
        var calls: [MCPAction]
        var session: MCPSession

        /// The reply as an object.
        var object: [String: MCPJSON] {
            guard let reply, let object = MCPJSON.parse(reply)?.objectValue else {
                return [:]
            }
            return object
        }

        var result: [String: MCPJSON] { object["result"]?.objectValue ?? [:] }
        var error: [String: MCPJSON] { object["error"]?.objectValue ?? [:] }
    }

    private static func run(
        _ line: String,
        session: MCPSession = MCPSession(),
        answer: MCPCallResult = ("status text", false)
    ) -> Run {
        var session = session
        var calls = [MCPAction]()
        let reply = MCPProtocol.respond(to: line, session: &session, serverVersion: "9.9.9") { action in
            calls.append(action)
            return answer
        }
        return Run(reply: reply, calls: calls, session: session)
    }

    private static func request(_ method: String, id: String = "1", params: String? = nil) -> String {
        let params = params.map { #","params":\#($0)"# } ?? ""
        return #"{"jsonrpc":"2.0","id":\#(id),"method":"\#(method)"\#(params)}"#
    }

    private static func modern(_ method: String, _ extra: String = "") -> String {
        request(method, params: "{\(meta)\(extra)}")
    }

    private static let serverInfo: MCPJSON = .object([
        "io.modelcontextprotocol/serverInfo": .object(["name": .string("holzBar"), "version": .string("9.9.9")])
    ])

    private static let discoverResult: [String: MCPJSON] = [
        "resultType": .string("complete"),
        "supportedVersions": .array([.string("2026-07-28")]),
        "capabilities": .object(["tools": .object([:])]),
        "_meta": serverInfo,
        "instructions": .string(MCPProtocol.instructions),
    ]

    // MARK: Discover and initialize

    @Test("server/discover answers the fixed result")
    func discover() {
        let full = Self.run(Self.modern("server/discover"))
        #expect(full.result == Self.discoverResult)
        #expect(full.result["capabilities"]?.objectValue?.keys.sorted() == ["tools"])
        #expect(full.object["id"] == .int(1))
        #expect(full.object["jsonrpc"] == .string("2.0"))
        #expect(full.calls.isEmpty)
    }

    @Test("server/discover needs no parameters and does not check the version")
    func discoverWithoutParams() {
        #expect(Self.run(Self.request("server/discover")).result == Self.discoverResult)
        let old = Self.request("server/discover", params: #"{"_meta":{"io.modelcontextprotocol/protocolVersion":"1900-01-01"}}"#)
        #expect(Self.run(old).result == Self.discoverResult)
    }

    @Test("initialize answers with the older revision and sets the session")
    func initialize() {
        let run = Self.run(Self.request("initialize", params: #"{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"x","version":"1"}}"#))
        let result = run.result
        #expect(result["protocolVersion"] == .string("2025-11-25"))
        #expect(result["capabilities"]?.objectValue?.keys.sorted() == ["tools"])
        #expect(result["serverInfo"] == .object(["name": .string("holzBar"), "version": .string("9.9.9")]))
        #expect(result["instructions"] == .string(MCPProtocol.instructions))
        #expect(result["resultType"] == nil)
        #expect(result["_meta"] == nil)
        #expect(run.session.isLegacy)
    }

    @Test("initialize with another version still answers with the one the server supports")
    func initializeOtherVersions() {
        for version in ["2024-11-05", "2099-01-01"] {
            let run = Self.run(Self.request("initialize", params: #"{"protocolVersion":"\#(version)"}"#))
            #expect(run.result["protocolVersion"] == .string("2025-11-25"))
        }
    }

    @Test("initialize without a version or with a number is an invalid-params error, and leaves the session")
    func initializeInvalid() {
        for params in ["{}", #"{"protocolVersion":1}"#, "[]"] {
            let run = Self.run(Self.request("initialize", params: params))
            #expect(run.error["code"] == .int(-32602))
            #expect(!run.session.isLegacy)
        }
        #expect(Self.run(Self.request("initialize")).error["code"] == .int(-32602))
    }

    // MARK: Notifications and ping

    @Test("A message without an id gets no reply, whatever it holds")
    func notifications() {
        let lines = [
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#,
            #"{"jsonrpc":"2.0","method":"anything/else"}"#,
            #"{"jsonrpc":"2.0","method":"notifications/x","params":"wrong"}"#,
            #"{"jsonrpc":"1.0","method":"x"}"#,
            #"{"method":5}"#,
            "{}",
        ]
        for line in lines {
            let run = Self.run(line)
            #expect(run.reply == nil)
            #expect(run.calls.isEmpty)
        }
    }

    @Test("ping answers an empty result, in both eras, without a type")
    func ping() {
        for line in [Self.request("ping"), Self.modern("ping")] {
            let run = Self.run(line)
            #expect(run.result.isEmpty)
            #expect(run.object["result"] == .object([:]))
        }
    }

    // MARK: Tool list

    @Test("tools/list gives the four tools in order, with the keys of the newest revision")
    func toolsList() throws {
        let run = Self.run(Self.modern("tools/list"))
        let tools = try #require(run.result["tools"])
        guard case .array(let list) = tools else {
            Issue.record("tools is not an array")
            return
        }
        #expect(list.count == 4)
        #expect(list.compactMap { $0.objectValue?["name"]?.stringValue } == ["get_status", "show_section", "hide_section", "toggle_section"])
        for tool in list {
            let object = try #require(tool.objectValue)
            #expect(object.keys.sorted() == ["description", "inputSchema", "name", "title"])
            #expect(object["inputSchema"]?.objectValue?["additionalProperties"] == .bool(false))
        }
        #expect(run.result["resultType"] == .string("complete"))
        #expect(run.result["_meta"] == Self.serverInfo)
        #expect(run.result["nextCursor"] == nil)
    }

    @Test("A cursor changes nothing")
    func toolsListCursor() {
        let plain = Self.run(Self.modern("tools/list"))
        let withCursor = Self.run(Self.modern("tools/list", #","cursor":"abc""#))
        #expect(plain.reply == withCursor.reply)
    }

    @Test("A request without the version of the newest revision needs an earlier initialize")
    func eraOfARequest() {
        let bare = Self.run(Self.request("tools/list"))
        #expect(bare.error["code"] == .int(-32602))
        #expect(bare.error["data"] == .object(["missing": .string("io.modelcontextprotocol/protocolVersion")]))
        let session = Self.run(Self.request("initialize", params: #"{"protocolVersion":"2025-11-25"}"#)).session
        let legacy = Self.run(Self.request("tools/list"), session: session)
        #expect(legacy.result["tools"] != nil)
        #expect(legacy.result["resultType"] == nil)
        #expect(legacy.result["_meta"] == nil)
        // A `_meta` that holds neither key is no sign of the newest revision.
        let other = Self.run(Self.request("tools/list", params: #"{"_meta":{"progressToken":1}}"#), session: session)
        #expect(other.result["tools"] != nil)
    }

    @Test("A `_meta` with only one of the two fields names the missing one")
    func halfMeta() {
        let onlyVersion = Self.run(Self.request("tools/list", params: #"{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}"#))
        #expect(onlyVersion.error["code"] == .int(-32602))
        #expect(onlyVersion.error["data"] == .object(["missing": .string("io.modelcontextprotocol/clientCapabilities")]))
        let onlyCapabilities = Self.run(Self.request("tools/list", params: #"{"_meta":{"io.modelcontextprotocol/clientCapabilities":{}}}"#))
        #expect(onlyCapabilities.error["data"] == .object(["missing": .string("io.modelcontextprotocol/protocolVersion")]))
    }

    @Test("Another version of the newest era is an unsupported-version error that cuts the version")
    func unsupportedVersion() {
        func line(_ version: String) -> String {
            Self.request("tools/list", params: #"{"_meta":{"io.modelcontextprotocol/protocolVersion":\#(version),"io.modelcontextprotocol/clientCapabilities":{}}}"#)
        }
        let old = Self.run(line(#""1900-01-01""#))
        #expect(old.error["code"] == .int(-32022))
        #expect(old.error["message"] == .string("Unsupported protocol version"))
        let data = old.error["data"]?.objectValue
        #expect(data?["supported"] == .array([.string("2026-07-28")]))
        #expect(data?["requested"] == .string("1900-01-01"))
        let long = Self.run(line("\"" + String(repeating: "x", count: 200) + "\""))
        #expect(long.error["data"]?.objectValue?["requested"] == .string(String(repeating: "x", count: 64)))
        #expect(Self.run(line("20260728")).error["code"] == .int(-32602))
    }

    // MARK: Tool call

    private static func call(_ name: String, arguments: String? = nil) -> String {
        let arguments = arguments.map { #","arguments":\#($0)"# } ?? ""
        return modern("tools/call", #","name":"\#(name)"\#(arguments)"#)
    }

    @Test("A valid call goes to the closure once and its text comes back as one text item")
    func validCall() {
        let run = Self.run(Self.call("get_status"))
        #expect(run.calls == [.getStatus])
        #expect(run.result["content"] == .array([.object(["type": .string("text"), "text": .string("status text")])]))
        #expect(run.result["isError"] == .bool(false))
        #expect(run.result["resultType"] == .string("complete"))
        let section = Self.run(Self.call("show_section", arguments: #"{"section":"alwaysHidden"}"#))
        #expect(section.calls == [.section(.show, .alwaysHidden)])
    }

    @Test("An error of the closure shows as isError")
    func errorCall() {
        let run = Self.run(Self.call("get_status"), answer: ("nope", true))
        #expect(run.result["isError"] == .bool(true))
        #expect(run.result["content"] == .array([.object(["type": .string("text"), "text": .string("nope")])]))
    }

    @Test("A call in the older era carries neither type nor server info")
    func legacyCall() {
        let session = MCPSession(isLegacy: true)
        let line = Self.request("tools/call", params: #"{"name":"get_status","arguments":{}}"#)
        let run = Self.run(line, session: session)
        #expect(run.calls == [.getStatus])
        #expect(run.result["resultType"] == nil)
        #expect(run.result["_meta"] == nil)
        #expect(run.result["isError"] == .bool(false))
    }

    @Test("An unknown tool is a protocol error that does not name it")
    func unknownTool() {
        let run = Self.run(Self.call("zz-marker-zz"))
        #expect(run.error["code"] == .int(-32602))
        #expect(run.error["message"] == .string("Unknown tool"))
        #expect(!(run.reply ?? "").contains("zz-marker-zz"))
        #expect(run.calls.isEmpty)
    }

    @Test("Invalid arguments are a tool error without the value, and the closure is not called")
    func invalidArguments() {
        let run = Self.run(Self.call("show_section", arguments: #"{"section":"zz-marker-zz"}"#))
        #expect(run.calls.isEmpty)
        #expect(run.result["isError"] == .bool(true))
        let text = run.result["content"].flatMap { value -> String? in
            guard case .array(let items) = value else { return nil }
            return items.first?.objectValue?["text"]?.stringValue
        }
        #expect(text == "Invalid arguments: 'section' is required and must be 'hidden' or 'alwaysHidden'.")
        #expect(!(run.reply ?? "").contains("zz-marker-zz"))
    }

    @Test("A call with a missing name or arguments of the wrong type is an invalid-params error")
    func invalidCallParams() {
        let lines = [
            Self.modern("tools/call"),
            Self.modern("tools/call", #","arguments":{}"#),
            Self.modern("tools/call", #","name":7"#),
            Self.modern("tools/call", #","name":"get_status","arguments":"x""#),
            Self.modern("tools/call", #","name":"get_status","arguments":null"#),
        ]
        for line in lines {
            let run = Self.run(line)
            #expect(run.error["code"] == .int(-32602))
            #expect(run.calls.isEmpty)
        }
    }

    // MARK: Malformed lines

    @Test("Text that is no JSON is a parse error with a null id")
    func parseErrors() {
        for line in ["not json", "{", "}{", "{\"a\":", "nul", "[1,", "{\"a\":1,}", "01", "\"\\ud800\""] {
            let run = Self.run(line)
            #expect(run.error["code"] == .int(-32700))
            #expect(run.object["id"] == .null)
        }
    }

    @Test("A batch and a value that is no object are invalid requests")
    func notAnObject() {
        let batch = Self.run(#"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#)
        #expect(batch.error["code"] == .int(-32600))
        #expect(batch.object["id"] == .null)
        for line in ["5", "\"x\"", "null", "true"] {
            let run = Self.run(line)
            #expect(run.error["code"] == .int(-32600))
            #expect(run.object["id"] == .null)
        }
    }

    @Test("A request without a method or with the wrong protocol marker is invalid")
    func invalidRequests() {
        for line in [
            #"{"jsonrpc":"2.0","id":1}"#,
            #"{"jsonrpc":"2.0","id":1,"method":5}"#,
            #"{"jsonrpc":"1.0","id":1,"method":"ping"}"#,
            #"{"id":1,"method":"ping"}"#,
        ] {
            let run = Self.run(line)
            #expect(run.error["code"] == .int(-32600))
            #expect(run.object["id"] == .int(1))
        }
    }

    @Test("An unknown method is not found and is not named")
    func unknownMethod() {
        for method in ["prompts/list", "resources/list", "server/other"] {
            let run = Self.run(Self.request(method))
            #expect(run.error["code"] == .int(-32601))
            #expect(!(run.reply ?? "").contains(method))
        }
    }

    @Test("An id comes back unchanged, and a bad id is an invalid request with a null id")
    func ids() {
        for id in ["1", "0", "-5", "\"abc\"", "\"\"", "9007199254740993", "-9223372036854775808"] {
            let run = Self.run(Self.request("ping", id: id))
            let reply = run.reply ?? ""
            #expect(reply.contains("\"id\":\(id)"), "id \(id)")
        }
        for id in ["null", "true", "false", "1.5", "[1]", "{}", "1e2", "9223372036854775808"] {
            let run = Self.run(Self.request("ping", id: id))
            #expect(run.error["code"] == .int(-32600), "id \(id)")
            #expect(run.object["id"] == .null)
        }
    }

    @Test("A string id with escapes comes back as the same string")
    func escapedID() {
        let run = Self.run(#"{"jsonrpc":"2.0","id":"a\"b\\c\u00e9\ud83d\ude00\/","method":"ping"}"#)
        #expect(run.object["id"] == .string("a\"b\\cé\u{1F600}/"))
    }

    // MARK: Output

    @Test("A reply is one line, with sorted keys, and the same input gives the same bytes")
    func replyFormat() {
        let run = Self.run(Self.call("get_status"), answer: ("line one\nline two\r\t\u{1}", false))
        let reply = run.reply ?? ""
        #expect(!reply.contains("\n"))
        #expect(!reply.contains("\r"))
        #expect(reply == Self.run(Self.call("get_status"), answer: ("line one\nline two\r\t\u{1}", false)).reply)
        let order = ["\"id\":", "\"jsonrpc\":", "\"result\":"]
        let positions = order.compactMap { reply.range(of: $0)?.lowerBound }
        #expect(positions.count == 3)
        #expect(positions == positions.sorted())
        // The text is escaped, not cut.
        #expect(run.result["content"] == .array([.object(["type": .string("text"), "text": .string("line one\nline two\r\t\u{1}")])]))
    }

    @Test("A line of exactly the limit is read and one byte more is refused without a parse")
    func lineLimit() {
        let ping = Self.request("ping")
        let padded = ping + String(repeating: " ", count: MCPProtocol.maximumMessageBytes - ping.utf8.count)
        #expect(padded.utf8.count == 65536)
        #expect(Self.run(padded).result.isEmpty)
        #expect(Self.run(padded).object["result"] == .object([:]))
        let over = padded + " "
        let run = Self.run(over)
        #expect(run.error["code"] == .int(-32600))
        #expect(run.error["message"] == .string("Message too large"))
        #expect(run.object["id"] == .null)
        // Not parsed: an unparsable long line is still too large, not a parse error.
        let garbage = Self.run(String(repeating: "x", count: 65537))
        #expect(garbage.error["code"] == .int(-32600))
        // The limit counts bytes, not characters.
        let wide = Self.run(String(repeating: "\u{00E9}", count: 40000))
        #expect(wide.error["message"] == .string("Message too large"))
    }

    @Test("A tool result line is a JSON text that a parser reads back")
    func toolResultRoundTrip() throws {
        let text = "quote \" backslash \\ unicode \u{00E9}\u{1F600} slash / tab \t"
        let line = MCPProtocol.toolResultLine(id: .string("x"), text: text, isError: true, session: MCPSession(), serverVersion: "1")
        let data = try #require(line.data(using: .utf8))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["id"] as? String == "x")
        let result = try #require(root["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        #expect(content.first?["text"] as? String == text)
        #expect(result["isError"] as? Bool == true)
        #expect(!line.contains("\\/"))
    }

    @Test("The parse of a number that is not an integer of 64 bits is not an id")
    func numbers() {
        #expect(MCPJSON.parse("-0") == .int(0))
        #expect(MCPJSON.parse("12") == .int(12))
        #expect(MCPJSON.parse("1.5") == .number(1.5))
        #expect(MCPJSON.parse("1E2") == .number(100))
        #expect(MCPJSON.parse("9223372036854775808") == .number(9223372036854775808))
        #expect(MCPJSON.parse("1.") == nil)
        #expect(MCPJSON.parse("-") == nil)
        #expect(MCPJSON.parse("+1") == nil)
    }

    @Test("Nesting beyond the limit is refused")
    func depth() {
        let fine = String(repeating: "[", count: 60) + String(repeating: "]", count: 60)
        #expect(MCPJSON.parse(fine) != nil)
        let deep = String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000)
        #expect(MCPJSON.parse(deep) == nil)
    }

    // MARK: Lines

    @Test("The splitter cuts lines, drops a carriage return and ignores empty lines")
    func splitter() {
        var splitter = MCPLineSplitter()
        #expect(splitter.feed(Array("ab\r\ncd\n\n\r\nef".utf8)) == [.line(Array("ab".utf8)), .line(Array("cd".utf8))])
        #expect(splitter.feed(Array("g\n".utf8)) == [.line(Array("efg".utf8))])
        #expect(splitter.finish().isEmpty)
        splitter = MCPLineSplitter()
        _ = splitter.feed(Array("last".utf8))
        #expect(splitter.finish() == [.line(Array("last".utf8))])
    }

    @Test("The splitter keeps no more than the limit and says so once per line")
    func splitterLimit() {
        var splitter = MCPLineSplitter()
        let exact = [UInt8](repeating: 0x61, count: 65536)
        #expect(splitter.feed(exact + [0x0A]) == [.line(exact)])
        #expect(splitter.feed(exact + [0x0D, 0x0A]) == [.line(exact)])
        let over = [UInt8](repeating: 0x61, count: 65537)
        #expect(splitter.feed(over + [0x0A]) == [.tooLarge])
        // A long line in pieces, with a good line behind it.
        let huge = [UInt8](repeating: 0x62, count: 200_000)
        var events = [MCPLineSplitter.Event]()
        for start in stride(from: 0, to: huge.count, by: 4096) {
            events += splitter.feed(huge[start..<min(start + 4096, huge.count)])
        }
        events += splitter.feed(Array("\nok\n".utf8))
        #expect(events == [.tooLarge, .line(Array("ok".utf8))])
        // An unfinished line that is too long is answered once at the end of the input, and one
        // that was already answered is not answered again.
        _ = splitter.feed(over)
        #expect(splitter.finish() == [.tooLarge])
        _ = splitter.feed([UInt8](repeating: 0x63, count: 70000))
        #expect(splitter.finish().isEmpty)
    }

    // MARK: Port messages

    @Test("A request of each tool goes through the port codec unchanged")
    func requestRoundTrip() {
        let actions: [MCPAction] = [
            .getStatus,
            .section(.show, .hidden), .section(.hide, .alwaysHidden), .section(.toggle, .hidden),
        ]
        for action in actions {
            let data = MCPPortMessage.encodeRequest(action)
            #expect(MCPPortMessage.decodeRequest(data) == .request(name: action.toolName, arguments: action.arguments))
            #expect(MCPTools.action(forName: action.toolName, arguments: action.arguments) == .action(action))
        }
    }

    @Test("The port codec refuses what is not a request")
    func requestDecodeFailures() {
        func decode(_ text: String) -> MCPPortMessage.RequestDecoding {
            MCPPortMessage.decodeRequest(Data(text.utf8))
        }
        #expect(decode(#"{"arguments":{},"name":"get_status","v":2}"#) == .malformed)
        #expect(decode(#"{"arguments":{},"name":"get_status"}"#) == .malformed)
        #expect(decode("not json") == .malformed)
        #expect(decode("[]") == .malformed)
        #expect(decode(#"{"arguments":[],"name":"get_status","v":1}"#) == .malformed)
        #expect(decode(#"{"arguments":{},"name":5,"v":1}"#) == .malformed)
        #expect(MCPPortMessage.decodeRequest(Data([0xFF, 0xFE])) == .malformed)
        let valid = #"{"arguments":{},"name":"get_status","v":1}"#
        #expect(decode(valid + String(repeating: " ", count: 65536 - valid.utf8.count)) == .request(name: "get_status", arguments: [:]))
        #expect(decode(valid + String(repeating: " ", count: 65537 - valid.utf8.count)) == .tooLarge)
    }

    @Test("The reply codec round trips and replaces a reply that would not fit")
    func replyRoundTrip() {
        let data = MCPPortMessage.encodeReply(text: "hello \"you\"", isError: true)
        let decoded = MCPPortMessage.decodeReply(data)
        #expect(decoded?.text == "hello \"you\"")
        #expect(decoded?.isError == true)
        let big = MCPPortMessage.decodeReply(MCPPortMessage.encodeReply(text: String(repeating: "x", count: 70000), isError: false))
        #expect(big?.text == "Result too large.")
        #expect(big?.isError == true)
        #expect(MCPPortMessage.decodeReply(Data("garbage".utf8)) == nil)
        #expect(MCPPortMessage.decodeReply(Data(#"{"text":1,"isError":true}"#.utf8)) == nil)
        #expect(MCPPortMessage.decodeReply(Data(#"{"text":"a"}"#.utf8)) == nil)
    }

    // MARK: Launch

    @Test("Only the path and the argument make the program the relay")
    func isRelay() {
        #expect(LocalAccessLaunch.isRelay(["/x/holzBar", "--mcp"]))
        #expect(!LocalAccessLaunch.isRelay([]))
        #expect(!LocalAccessLaunch.isRelay(["/x/holzBar"]))
        #expect(!LocalAccessLaunch.isRelay(["/x/holzBar", "--mcp", "x"]))
        #expect(!LocalAccessLaunch.isRelay(["/x/holzBar", "--mcp", "--mcp"]))
        #expect(!LocalAccessLaunch.isRelay(["/x/holzBar", "--MCP"]))
        #expect(!LocalAccessLaunch.isRelay(["/x/holzBar", "-mcp"]))
        #expect(!LocalAccessLaunch.isRelay(["/x/holzBar", "x"]))
    }

    @Test("The connection has a fixed name in holzBar's namespace")
    func portName() {
        #expect(LocalAccessLaunch.portName == "com.holzcloud.holzBar.local-access")
        #expect(LocalAccessLaunch.portName.hasPrefix("com.holzcloud.holzBar."))
    }

    @Test("The command shows the path as it is, or quoted when it needs quotes")
    func commandLine() {
        #expect(LocalAccessLaunch.commandLine(executablePath: "/Applications/holzBar.app/Contents/MacOS/holzBar")
            == "/Applications/holzBar.app/Contents/MacOS/holzBar --mcp")
        #expect(LocalAccessLaunch.commandLine(executablePath: "/Users/a b/holzBar.app/Contents/MacOS/holzBar")
            == "'/Users/a b/holzBar.app/Contents/MacOS/holzBar' --mcp")
        #expect(LocalAccessLaunch.commandLine(executablePath: "/Users/o'x/holzBar") == "'/Users/o'\\''x/holzBar' --mcp")
    }
}
