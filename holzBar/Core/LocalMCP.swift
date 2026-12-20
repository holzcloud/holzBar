//
//  LocalMCP.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

// The message handling of the local access of AI assistants, written from the public
// specification of the Model Context Protocol (modelcontextprotocol.io). It has no input or
// output: a line goes in and the reply line comes out, and a tool call goes to the closure the
// caller passes.
// The relay process (`LocalAccessRelay`) and the running app (`LocalAccessServer`) both use it.
//
// The protocol text is for the assistant and is not translated.

// MARK: - JSON

/// A JSON value. A small own type instead of `JSONSerialization`: the same parse and the same
/// bytes on every platform, a number that stays an integer, and a Boolean that is never mistaken
/// for a number.
nonisolated enum MCPJSON: Equatable, Sendable {
    case null
    case bool(Bool)
    /// A number without a fraction or exponent that fits in 64 bits.
    case int(Int64)
    /// Any other number.
    case number(Double)
    case string(String)
    case array([MCPJSON])
    case object([String: MCPJSON])

    /// The value as one compact line: keys sorted, no space, no escaped slash, and no raw line
    /// break, since every control character is escaped.
    var compact: String {
        var output = ""
        append(to: &output)
        return output
    }

    private func append(to output: inout String) {
        switch self {
        case .null:
            output += "null"
        case .bool(let value):
            output += value ? "true" : "false"
        case .int(let value):
            output += String(value)
        case .number(let value):
            output += value.isFinite ? String(value) : "null"
        case .string(let value):
            Self.append(value, to: &output)
        case .array(let values):
            output += "["
            for (offset, value) in values.enumerated() {
                if offset > 0 {
                    output += ","
                }
                value.append(to: &output)
            }
            output += "]"
        case .object(let members):
            output += "{"
            for (offset, key) in members.keys.sorted().enumerated() {
                if offset > 0 {
                    output += ","
                }
                Self.append(key, to: &output)
                output += ":"
                members[key]?.append(to: &output)
            }
            output += "}"
        }
    }

    private static func append(_ text: String, to output: inout String) {
        output += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": output += "\\\""
            case "\\": output += "\\\\"
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            case "\u{08}": output += "\\b"
            case "\u{0C}": output += "\\f"
            default:
                if scalar.value < 0x20 {
                    let digits = String(scalar.value, radix: 16)
                    output += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        output += "\""
    }

    /// Reads one JSON value, or `nil` for anything that is not exactly one. Nesting deeper than
    /// ``maximumDepth`` is refused, so a hostile line cannot exhaust the stack.
    static func parse(_ text: String) -> MCPJSON? {
        var parser = Parser(bytes: Array(text.utf8))
        parser.skipSpace()
        guard let value = parser.value(depth: 0) else {
            return nil
        }
        parser.skipSpace()
        return parser.index == parser.bytes.count ? value : nil
    }

    /// The deepest nesting a message may have.
    static let maximumDepth = 64

    /// The text of a string value, or `nil` for another kind.
    var stringValue: String? {
        if case .string(let text) = self {
            text
        } else {
            nil
        }
    }

    /// The members of an object value, or `nil` for another kind.
    var objectValue: [String: MCPJSON]? {
        if case .object(let members) = self {
            members
        } else {
            nil
        }
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
        }

        mutating func skipSpace() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) {
                index += 1
            }
        }

        mutating func value(depth: Int) -> MCPJSON? {
            guard depth <= MCPJSON.maximumDepth, index < bytes.count else {
                return nil
            }
            switch bytes[index] {
            case UInt8(ascii: "{"):
                return object(depth: depth)
            case UInt8(ascii: "["):
                return array(depth: depth)
            case UInt8(ascii: "\""):
                return string().map(MCPJSON.string)
            case UInt8(ascii: "t"):
                return literal("true", as: .bool(true))
            case UInt8(ascii: "f"):
                return literal("false", as: .bool(false))
            case UInt8(ascii: "n"):
                return literal("null", as: .null)
            default:
                return number()
            }
        }

        mutating func literal(_ word: String, as value: MCPJSON) -> MCPJSON? {
            let expected = Array(word.utf8)
            guard index + expected.count <= bytes.count,
                  Array(bytes[index..<index + expected.count]) == expected
            else {
                return nil
            }
            index += expected.count
            return value
        }

        mutating func object(depth: Int) -> MCPJSON? {
            index += 1
            var members = [String: MCPJSON]()
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
                index += 1
                return .object(members)
            }
            while true {
                skipSpace()
                guard index < bytes.count, bytes[index] == UInt8(ascii: "\""), let key = string() else {
                    return nil
                }
                skipSpace()
                guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else {
                    return nil
                }
                index += 1
                skipSpace()
                guard let member = value(depth: depth + 1) else {
                    return nil
                }
                members[key] = member
                skipSpace()
                guard index < bytes.count else {
                    return nil
                }
                if bytes[index] == UInt8(ascii: ",") {
                    index += 1
                    continue
                }
                guard bytes[index] == UInt8(ascii: "}") else {
                    return nil
                }
                index += 1
                return .object(members)
            }
        }

        mutating func array(depth: Int) -> MCPJSON? {
            index += 1
            var values = [MCPJSON]()
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "]") {
                index += 1
                return .array(values)
            }
            while true {
                skipSpace()
                guard let element = value(depth: depth + 1) else {
                    return nil
                }
                values.append(element)
                skipSpace()
                guard index < bytes.count else {
                    return nil
                }
                if bytes[index] == UInt8(ascii: ",") {
                    index += 1
                    continue
                }
                guard bytes[index] == UInt8(ascii: "]") else {
                    return nil
                }
                index += 1
                return .array(values)
            }
        }

        /// The four hexadecimal digits of a `\u` escape.
        mutating func hexUnit() -> UInt32? {
            guard index + 4 <= bytes.count else {
                return nil
            }
            var unit: UInt32 = 0
            for byte in bytes[index..<index + 4] {
                let digit: UInt32
                switch byte {
                case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = UInt32(byte - UInt8(ascii: "0"))
                case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = UInt32(byte - UInt8(ascii: "a")) + 10
                case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = UInt32(byte - UInt8(ascii: "A")) + 10
                default: return nil
                }
                unit = unit * 16 + digit
            }
            index += 4
            return unit
        }

        mutating func string() -> String? {
            index += 1
            var collected = [UInt8]()
            while index < bytes.count {
                let byte = bytes[index]
                index += 1
                switch byte {
                case UInt8(ascii: "\""):
                    return String(bytes: collected, encoding: .utf8)
                case 0x00..<0x20:
                    return nil
                case UInt8(ascii: "\\"):
                    guard index < bytes.count else {
                        return nil
                    }
                    let escape = bytes[index]
                    index += 1
                    switch escape {
                    case UInt8(ascii: "\""): collected.append(UInt8(ascii: "\""))
                    case UInt8(ascii: "\\"): collected.append(UInt8(ascii: "\\"))
                    case UInt8(ascii: "/"): collected.append(UInt8(ascii: "/"))
                    case UInt8(ascii: "b"): collected.append(0x08)
                    case UInt8(ascii: "f"): collected.append(0x0C)
                    case UInt8(ascii: "n"): collected.append(0x0A)
                    case UInt8(ascii: "r"): collected.append(0x0D)
                    case UInt8(ascii: "t"): collected.append(0x09)
                    case UInt8(ascii: "u"):
                        guard var code = hexUnit() else {
                            return nil
                        }
                        if (0xD800..<0xDC00).contains(code) {
                            // A high surrogate needs its low surrogate right behind it.
                            guard index + 2 <= bytes.count,
                                  bytes[index] == UInt8(ascii: "\\"),
                                  bytes[index + 1] == UInt8(ascii: "u")
                            else {
                                return nil
                            }
                            index += 2
                            guard let low = hexUnit(), (0xDC00..<0xE000).contains(low) else {
                                return nil
                            }
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                        }
                        guard let scalar = Unicode.Scalar(code) else {
                            return nil
                        }
                        collected.append(contentsOf: Array(String(Character(scalar)).utf8))
                    default:
                        return nil
                    }
                default:
                    collected.append(byte)
                }
            }
            return nil
        }

        mutating func number() -> MCPJSON? {
            let start = index
            var isInteger = true
            if index < bytes.count, bytes[index] == UInt8(ascii: "-") {
                index += 1
            }
            guard index < bytes.count, isDigit(bytes[index]) else {
                return nil
            }
            if bytes[index] == UInt8(ascii: "0") {
                index += 1
            } else {
                while index < bytes.count, isDigit(bytes[index]) {
                    index += 1
                }
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
                isInteger = false
                index += 1
                guard index < bytes.count, isDigit(bytes[index]) else {
                    return nil
                }
                while index < bytes.count, isDigit(bytes[index]) {
                    index += 1
                }
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
                isInteger = false
                index += 1
                if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                    index += 1
                }
                guard index < bytes.count, isDigit(bytes[index]) else {
                    return nil
                }
                while index < bytes.count, isDigit(bytes[index]) {
                    index += 1
                }
            }
            guard let text = String(bytes: bytes[start..<index], encoding: .utf8) else {
                return nil
            }
            if isInteger, let value = Int64(text) {
                return .int(value)
            }
            return Double(text).map(MCPJSON.number)
        }

        func isDigit(_ byte: UInt8) -> Bool {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
        }
    }
}

// MARK: - Request id

/// The id of a request: a string or an integer, given back unchanged.
nonisolated enum MCPRequestID: Equatable, Sendable {
    case int(Int64)
    case string(String)

    /// The id in a message, or `nil` for a value that is no valid id (a Boolean, null, a
    /// fraction, an array or an object).
    init?(_ value: MCPJSON) {
        switch value {
        case .int(let number): self = .int(number)
        case .string(let text): self = .string(text)
        default: return nil
        }
    }

    var json: MCPJSON {
        switch self {
        case .int(let number): .int(number)
        case .string(let text): .string(text)
        }
    }
}

// MARK: - Session

/// What the process remembers: whether a client has used the older handshake.
nonisolated struct MCPSession: Equatable, Sendable {
    /// Whether an `initialize` request succeeded on this process. Only ever set.
    var isLegacy = false
}

/// What a tool call answers: the text and whether it is an error.
typealias MCPCallResult = (text: String, isError: Bool)

// MARK: - Protocol

/// The message handling: one line in, at most one line out.
nonisolated enum MCPProtocol {
    /// The newest revision, which needs no handshake.
    static let modernVersion = "2026-07-28"
    /// The revision of the older handshake with `initialize`.
    static let legacyVersion = "2025-11-25"

    /// The most bytes of a line, a request or a reply.
    static let maximumMessageBytes = 65536

    /// What the server tells a client about itself.
    static let instructions = "holzBar is a menu bar manager for macOS. Use get_status to read its state and show_section, hide_section or toggle_section to reveal or hide a menu bar section. No names of apps or menu bar items are available."

    static let versionKey = "io.modelcontextprotocol/protocolVersion"
    static let capabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
    static let serverInfoKey = "io.modelcontextprotocol/serverInfo"

    /// The error codes of the replies.
    enum Code {
        static let parseError = -32700
        static let invalidRequest = -32600
        static let methodNotFound = -32601
        static let invalidParams = -32602
        static let unsupportedVersion = -32022
    }

    // MARK: Replies

    /// The reply to a line that is not text in UTF-8 (the reader finds those).
    static func parseErrorLine() -> String {
        errorLine(id: nil, code: Code.parseError, message: "Parse error")
    }

    /// The reply to a line that is too long (the reader finds those).
    static func tooLargeLine() -> String {
        errorLine(id: nil, code: Code.invalidRequest, message: "Message too large")
    }

    /// The reply of a tool call: one text item and whether it is an error. A session that used
    /// the older handshake gets the older shape.
    static func toolResultLine(
        id: MCPRequestID,
        text: String,
        isError: Bool,
        session: MCPSession,
        serverVersion: String
    ) -> String {
        toolResultLine(id: id, text: text, isError: isError, era: session.isLegacy ? .legacy : .modern, serverVersion: serverVersion)
    }

    private enum Era {
        case modern
        case legacy
    }

    private struct Failure: Error {
        let code: Int
        let message: String
        let data: MCPJSON?

        static let invalidParams = Failure(code: Code.invalidParams, message: "Invalid params", data: nil)

        static func missing(_ key: String) -> Failure {
            Failure(code: Code.invalidParams, message: "Invalid params", data: .object(["missing": .string(key)]))
        }
    }

    private static func errorLine(id: MCPRequestID?, code: Int, message: String, data: MCPJSON? = nil) -> String {
        var error: [String: MCPJSON] = ["code": .int(Int64(code)), "message": .string(message)]
        if let data {
            error["data"] = data
        }
        return MCPJSON.object([
            "error": .object(error),
            "id": id?.json ?? .null,
            "jsonrpc": .string("2.0"),
        ]).compact
    }

    private static func errorLine(id: MCPRequestID?, _ failure: Failure) -> String {
        errorLine(id: id, code: failure.code, message: failure.message, data: failure.data)
    }

    private static func resultLine(id: MCPRequestID, result: [String: MCPJSON]) -> String {
        MCPJSON.object(["id": id.json, "jsonrpc": .string("2.0"), "result": .object(result)]).compact
    }

    private static func serverInfo(_ serverVersion: String) -> MCPJSON {
        .object(["name": .string("holzBar"), "version": .string(serverVersion)])
    }

    /// A result of the newest revision carries its type and the server's name and version.
    private static func decorated(_ result: [String: MCPJSON], serverVersion: String) -> [String: MCPJSON] {
        var result = result
        result["resultType"] = .string("complete")
        result["_meta"] = .object([serverInfoKey: serverInfo(serverVersion)])
        return result
    }

    private static func toolResultLine(
        id: MCPRequestID,
        text: String,
        isError: Bool,
        era: Era,
        serverVersion: String
    ) -> String {
        var result: [String: MCPJSON] = [
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "isError": .bool(isError),
        ]
        if era == .modern {
            result = decorated(result, serverVersion: serverVersion)
        }
        return resultLine(id: id, result: result)
    }

    // MARK: Request

    /// Answers one line.
    ///
    /// - Parameters:
    ///   - line: The line without its line break.
    ///   - session: What the process remembers; a successful `initialize` sets it.
    ///   - serverVersion: The app's version.
    ///   - call: Runs a tool call that was validated; called at most once, only for `tools/call`.
    /// - Returns: The reply without a line break, or `nil` where nothing is answered.
    static func respond(
        to line: String,
        session: inout MCPSession,
        serverVersion: String,
        call: (MCPAction) -> MCPCallResult
    ) -> String? {
        // A line over the limit is not parsed at all.
        guard line.utf8.count <= maximumMessageBytes else {
            return tooLargeLine()
        }
        guard let message = MCPJSON.parse(line) else {
            return parseErrorLine()
        }
        guard case .object(let members) = message else {
            return errorLine(id: nil, code: Code.invalidRequest, message: "Invalid request")
        }
        // A message without an id is a notification: it never gets a reply.
        guard let rawID = members["id"] else {
            return nil
        }
        guard let id = MCPRequestID(rawID) else {
            return errorLine(id: nil, code: Code.invalidRequest, message: "Invalid request")
        }
        guard members["jsonrpc"] == .string("2.0"), case .string(let method)? = members["method"] else {
            return errorLine(id: id, code: Code.invalidRequest, message: "Invalid request")
        }
        let params = members["params"]
        switch method {
        case "server/discover":
            return resultLine(id: id, result: decorated(discoverResult(), serverVersion: serverVersion))
        case "ping":
            return resultLine(id: id, result: [:])
        case "initialize":
            return initialize(id: id, params: params, session: &session, serverVersion: serverVersion)
        case "tools/list":
            return answer(id: id, params: params, session: session) { era, _ in
                var result: [String: MCPJSON] = ["tools": .array(MCPTools.all.map(\.json))]
                if era == .modern {
                    result = decorated(result, serverVersion: serverVersion)
                }
                return resultLine(id: id, result: result)
            }
        case "tools/call":
            return answer(id: id, params: params, session: session) { era, members in
                toolCall(id: id, params: members, era: era, serverVersion: serverVersion, call: call)
            }
        default:
            return errorLine(id: id, code: Code.methodNotFound, message: "Method not found")
        }
    }

    private static func discoverResult() -> [String: MCPJSON] {
        [
            "supportedVersions": .array([.string(modernVersion)]),
            "capabilities": .object(["tools": .object([:])]),
            "instructions": .string(instructions),
        ]
    }

    private static func initialize(
        id: MCPRequestID,
        params: MCPJSON?,
        session: inout MCPSession,
        serverVersion: String
    ) -> String {
        guard case .string? = params?.objectValue?["protocolVersion"] else {
            return errorLine(id: id, .invalidParams)
        }
        // Whatever version the client names, the one this server supports is the answer.
        session.isLegacy = true
        return resultLine(id: id, result: [
            "protocolVersion": .string(legacyVersion),
            "capabilities": .object(["tools": .object([:])]),
            "serverInfo": serverInfo(serverVersion),
            "instructions": .string(instructions),
        ])
    }

    /// Checks the era of a request that needs one, then builds the reply.
    private static func answer(
        id: MCPRequestID,
        params: MCPJSON?,
        session: MCPSession,
        _ build: (Era, [String: MCPJSON]) -> String
    ) -> String {
        let members: [String: MCPJSON]
        switch params {
        case nil: members = [:]
        case .object(let object)?: members = object
        default: return errorLine(id: id, .invalidParams)
        }
        switch era(of: members, session: session) {
        case .success(let era): return build(era, members)
        case .failure(let failure): return errorLine(id: id, failure)
        }
    }

    /// The era of a request: the newest one carries its version in `_meta`, the older one
    /// follows an `initialize` of the same process.
    private static func era(of params: [String: MCPJSON], session: MCPSession) -> Result<Era, Failure> {
        let meta: [String: MCPJSON]
        switch params["_meta"] {
        case nil: meta = [:]
        case .object(let object)?: meta = object
        default: return .failure(.invalidParams)
        }
        let version = meta[versionKey]
        let capabilities = meta[capabilitiesKey]
        if version == nil, capabilities == nil {
            return session.isLegacy ? .success(.legacy) : .failure(.missing(versionKey))
        }
        guard let version else {
            return .failure(.missing(versionKey))
        }
        guard let capabilities else {
            return .failure(.missing(capabilitiesKey))
        }
        guard case .string(let requested) = version, case .object = capabilities else {
            return .failure(.invalidParams)
        }
        guard requested == modernVersion else {
            return .failure(Failure(
                code: Code.unsupportedVersion,
                message: "Unsupported protocol version",
                data: .object([
                    "supported": .array([.string(modernVersion)]),
                    // Cut short: the only text of a request that comes back.
                    "requested": .string(String(requested.prefix(64))),
                ])
            ))
        }
        return .success(.modern)
    }

    private static func toolCall(
        id: MCPRequestID,
        params: [String: MCPJSON],
        era: Era,
        serverVersion: String,
        call: (MCPAction) -> MCPCallResult
    ) -> String {
        guard case .string(let name)? = params["name"] else {
            return errorLine(id: id, .invalidParams)
        }
        let arguments: [String: MCPJSON]
        switch params["arguments"] {
        case nil: arguments = [:]
        case .object(let object)?: arguments = object
        default: return errorLine(id: id, .invalidParams)
        }
        switch MCPTools.action(forName: name, arguments: arguments) {
        case .unknownTool:
            // The name is not echoed.
            return errorLine(id: id, code: Code.invalidParams, message: "Unknown tool")
        case .invalid(let text):
            return toolResultLine(id: id, text: text, isError: true, era: era, serverVersion: serverVersion)
        case .action(let action):
            let result = call(action)
            return toolResultLine(id: id, text: result.text, isError: result.isError, era: era, serverVersion: serverVersion)
        }
    }
}

// MARK: - Reading lines

/// Cuts the bytes of standard input into lines without ever holding more than the limit.
nonisolated struct MCPLineSplitter: Sendable {
    /// What a chunk of input holds.
    enum Event: Equatable, Sendable {
        /// A line without its line break and without a trailing carriage return.
        case line([UInt8])
        /// A line over the limit: its start is dropped and so is the rest up to the line break.
        case tooLarge
    }

    private var pending = [UInt8]()
    private var isSkipping = false

    init() {}

    /// Takes the next bytes; returns the lines they complete. An empty line is dropped.
    mutating func feed<Bytes: Sequence>(_ bytes: Bytes) -> [Event] where Bytes.Element == UInt8 {
        var events = [Event]()
        for byte in bytes {
            if byte == 0x0A {
                if isSkipping {
                    isSkipping = false
                } else if let event = completeLine() {
                    events.append(event)
                }
                continue
            }
            guard !isSkipping else {
                continue
            }
            // One byte more than the limit is kept: it may be the carriage return of the line break.
            if pending.count > MCPProtocol.maximumMessageBytes {
                pending.removeAll(keepingCapacity: false)
                isSkipping = true
                events.append(.tooLarge)
            } else {
                pending.append(byte)
            }
        }
        return events
    }

    /// The end of the input: an unfinished last line counts as a line.
    mutating func finish() -> [Event] {
        defer {
            pending.removeAll()
            isSkipping = false
        }
        guard !isSkipping, let event = completeLine() else {
            return []
        }
        return [event]
    }

    private mutating func completeLine() -> Event? {
        var line = pending
        pending.removeAll(keepingCapacity: true)
        if line.last == 0x0D {
            line.removeLast()
        }
        if line.count > MCPProtocol.maximumMessageBytes {
            return .tooLarge
        }
        return line.isEmpty ? nil : .line(line)
    }
}

// MARK: - Port messages

/// What the relay and the running app say to each other over the local connection.
nonisolated enum MCPPortMessage {
    /// The one kind of message: a tool call.
    static let toolCallID: Int32 = 1

    /// What the app made of a request.
    enum RequestDecoding: Equatable, Sendable {
        case request(name: String, arguments: [String: MCPJSON])
        case tooLarge
        case malformed
    }

    /// The request of a validated action, in its canonical form.
    static func encodeRequest(_ action: MCPAction) -> Data {
        encodeRequest(name: action.toolName, arguments: action.arguments)
    }

    static func encodeRequest(name: String, arguments: [String: MCPJSON]) -> Data {
        let message = MCPJSON.object(["arguments": .object(arguments), "name": .string(name), "v": .int(1)])
        return Data(message.compact.utf8)
    }

    static func decodeRequest(_ data: Data) -> RequestDecoding {
        guard data.count <= MCPProtocol.maximumMessageBytes else {
            return .tooLarge
        }
        guard
            let text = String(data: data, encoding: .utf8),
            let members = MCPJSON.parse(text)?.objectValue,
            members["v"] == .int(1),
            case .string(let name)? = members["name"],
            case .object(let arguments)? = members["arguments"]
        else {
            return .malformed
        }
        return .request(name: name, arguments: arguments)
    }

    /// The reply; a text that would not fit is replaced by an error that says so.
    static func encodeReply(text: String, isError: Bool) -> Data {
        let reply = Data(MCPJSON.object(["isError": .bool(isError), "text": .string(text)]).compact.utf8)
        if reply.count <= MCPProtocol.maximumMessageBytes {
            return reply
        }
        return Data(MCPJSON.object(["isError": .bool(true), "text": .string("Result too large.")]).compact.utf8)
    }

    static func decodeReply(_ data: Data) -> MCPCallResult? {
        guard
            data.count <= MCPProtocol.maximumMessageBytes,
            let text = String(data: data, encoding: .utf8),
            let members = MCPJSON.parse(text)?.objectValue,
            case .string(let reply)? = members["text"],
            case .bool(let isError)? = members["isError"]
        else {
            return nil
        }
        return (reply, isError)
    }
}

// MARK: - Launch

/// How the one executable is started for the assistant, and the name of the local connection.
nonisolated enum LocalAccessLaunch {
    /// The argument that makes the executable the relay.
    static let argument = "--mcp"

    /// The name of the local connection that the running app offers while the switch is on.
    static let portName = "com.holzcloud.holzBar.local-access"

    /// Whether the program was started as the relay: exactly its path and the argument.
    static func isRelay(_ arguments: [String]) -> Bool {
        arguments.count == 2 && arguments[1] == argument
    }

    /// The command an assistant is configured with, for a shell or a settings file: the path
    /// of the executable, quoted where it needs it, and the argument.
    static func commandLine(executablePath: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+@%:,=~")
        let needsQuotes = executablePath.isEmpty || executablePath.unicodeScalars.contains { !plain.contains($0) }
        let path = needsQuotes ? "'" + executablePath.replacingOccurrences(of: "'", with: "'\\''") + "'" : executablePath
        return path + " " + argument
    }
}
