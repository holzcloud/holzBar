//
//  LocalAccessRelay.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The mode of the one executable that an AI assistant starts with the argument `--mcp`.
///
/// It speaks the Model Context Protocol on standard input and output, one JSON message per line,
/// and passes each tool call to the running holzBar over the local connection that holzBar
/// offers only while its switch is on. Nothing else of the app runs: the entry point
/// (`HolzBarMain`) branches here before AppKit, SwiftUI or the app delegate start, so no
/// second menu bar manager, no Dock icon and no window can appear.
///
/// The file imports Foundation and nothing else. The process prints nothing to standard error,
/// logs nothing, starts no process and opens no file or network socket; it ends with the input.
nonisolated enum LocalAccessRelay {
    /// What the assistant is told when holzBar cannot be reached.
    private static let unreachable: MCPCallResult = (
        "holzBar is not running, or Local access is switched off in Settings.",
        true
    )

    /// Reads standard input until it ends, answers every line, and exits.
    static func run() -> Never {
        // A client that went away must end the process, not kill it with a signal.
        signal(SIGPIPE, SIG_IGN)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        var session = MCPSession()
        var splitter = MCPLineSplitter()
        var buffer = [UInt8](repeating: 0, count: 4096)

        func handle(_ events: [MCPLineSplitter.Event]) {
            for event in events {
                let reply: String?
                switch event {
                case .tooLarge:
                    reply = MCPProtocol.tooLargeLine()
                case .line(let bytes):
                    if let line = String(data: Data(bytes), encoding: .utf8) {
                        reply = MCPProtocol.respond(to: line, session: &session, serverVersion: version, call: forward)
                    } else {
                        reply = MCPProtocol.parseErrorLine()
                    }
                }
                if let reply, !write(reply) {
                    exit(0)
                }
            }
        }

        while true {
            let count = read(STDIN_FILENO, &buffer, buffer.count)
            if count < 0, errno == EINTR {
                continue
            }
            guard count > 0 else {
                handle(splitter.finish())
                exit(0)
            }
            handle(splitter.feed(buffer[0..<count]))
        }
    }

    /// Writes one reply and its line break, and flushes.
    private static func write(_ line: String) -> Bool {
        var bytes = Array(line.utf8)
        bytes.append(0x0A)
        do {
            try FileHandle.standardOutput.write(contentsOf: bytes)
            return true
        } catch {
            return false
        }
    }

    /// Passes a tool call to the running app and waits for its answer.
    private static func forward(_ action: MCPAction) -> MCPCallResult {
        guard let port = CFMessagePortCreateRemote(nil, LocalAccessLaunch.portName as CFString) else {
            return unreachable
        }
        var returned: Unmanaged<CFData>?
        let request = MCPPortMessage.encodeRequest(action) as CFData
        // The app answers within 10 seconds, so its own timeout text arrives before this one.
        let code = CFMessagePortSendRequest(
            port,
            MCPPortMessage.toolCallID,
            request,
            5,
            12,
            CFRunLoopMode.defaultMode.rawValue,
            &returned
        )
        let reply = returned?.takeRetainedValue()
        switch code {
        case kCFMessagePortSuccess:
            if let reply, let result = MCPPortMessage.decodeReply(reply as Data) {
                return result
            }
            return unreachable
        case kCFMessagePortSendTimeout:
            return ("holzBar did not accept the request in time.", true)
        case kCFMessagePortReceiveTimeout:
            return ("holzBar did not answer in time.", true)
        default:
            return unreachable
        }
    }
}
