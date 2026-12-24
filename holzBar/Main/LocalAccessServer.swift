//
//  LocalAccessServer.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation
import Observation

/// The local connection that the running holzBar offers to the relay of an AI assistant.
///
/// It exists only while the switch "Local access" is on: ``start()`` creates it, ``stop()``
/// invalidates it, and the app delegate stops it at termination. With the switch off nothing
/// listens, no queue holds work and no process of holzBar is started. This is the one place in
/// the app that creates the connection; it is a named Mach port of the user's session, not a
/// network socket, and it needs no entitlement.
///
/// Any process of the user's session can reach the connection, and the server cannot tell the
/// sender. It grants no more than a `holzbar://` URL does: every change goes through
/// `URLCommands` (the limit on commands, the refusal on a display set to Collapse), and every
/// change is refused while the menu bar manager is off.
@MainActor
@Observable
final class LocalAccessServer {
    /// Whether the connection exists.
    enum State: Equatable {
        /// Nothing listens.
        case stopped
        /// The connection exists.
        case running
        /// The connection could not be created, or went away: another process uses its name.
        /// It is tried again only when the switch is turned off and on or holzBar starts again.
        case unavailable
    }

    /// What the connection is in.
    private(set) var state = State.stopped

    @ObservationIgnored private var port: CFMessagePort?

    /// The one queue the connection's callout runs on, never the main thread.
    @ObservationIgnored private let queue = DispatchQueue(label: "ch.holzcloud.holzBar.local-access", qos: .utility)

    /// Creates the connection. Does nothing while it exists.
    func start() {
        guard state != .running else {
            return
        }
        var context = CFMessagePortContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
        // A nil port means another process uses the name: no retry, no other way to a port.
        guard
            let created = CFMessagePortCreateLocal(
                nil,
                LocalAccessLaunch.portName as CFString,
                localAccessCallout,
                &context,
                nil
            ),
            CFMessagePortIsValid(created)
        else {
            state = .unavailable
            return
        }
        CFMessagePortSetInvalidationCallBack(created, localAccessInvalidation)
        CFMessagePortSetDispatchQueue(created, queue)
        port = created
        state = .running
    }

    /// Removes the connection and everything that belongs to it. Safe to call at any time.
    func stop() {
        if let port {
            // Its own invalidation is no news.
            CFMessagePortSetInvalidationCallBack(port, nil)
            CFMessagePortSetDispatchQueue(port, nil)
            CFMessagePortInvalidate(port)
        }
        port = nil
        state = .stopped
    }

    /// The system invalidated the connection while it ran.
    fileprivate func connectionWasInvalidated() {
        guard state == .running else {
            return
        }
        port = nil
        state = .unavailable
    }
}

// MARK: - Callouts

/// The connection went away on its own: the state says so.
private nonisolated func localAccessInvalidation(_ port: CFMessagePort?, _ info: UnsafeMutableRawPointer?) {
    Task { @MainActor in
        AppState.current?.localAccessServer.connectionWasInvalidated()
    }
}

/// A request of the relay. Runs on the connection's own queue.
private nonisolated func localAccessCallout(
    _ port: CFMessagePort?,
    _ messageID: Int32,
    _ data: CFData?,
    _ info: UnsafeMutableRawPointer?
) -> Unmanaged<CFData>? {
    let reply = LocalAccessCall.answer(messageID: messageID, data: data as Data?)
    return Unmanaged.passRetained(reply as CFData)
}

/// What the app answers to a request, and how long it waits for the main actor.
private nonisolated enum LocalAccessCall {
    /// The longest the queue waits for the main actor. The relay waits 12 seconds, so this text
    /// arrives before the relay gives up.
    static let timeout: DispatchTimeInterval = .seconds(10)

    /// The reply data for one request. It never throws and logs nothing.
    static func answer(messageID: Int32, data: Data?) -> Data {
        func failure(_ text: String) -> Data {
            MCPPortMessage.encodeReply(text: text, isError: true)
        }
        guard messageID == MCPPortMessage.toolCallID, let data else {
            return failure("Bad request.")
        }
        switch MCPPortMessage.decodeRequest(data) {
        case .tooLarge:
            return failure("Request too large.")
        case .malformed:
            return failure("Bad request.")
        case .request(let name, let arguments):
            // The relay is not trusted: the call is checked again.
            switch MCPTools.action(forName: name, arguments: arguments) {
            case .unknownTool:
                return failure("Unknown tool.")
            case .invalid(let text):
                return failure(text)
            case .action(let action):
                let result = run(action) ?? ("holzBar took too long to answer; the change may still happen, so read the status before you repeat it.", true)
                return MCPPortMessage.encodeReply(text: result.text, isError: result.isError)
            }
        }
    }

    /// Hands the action to the main actor and waits for it, on this queue, for at most
    /// ``timeout``. A call that has not started when the wait ends never starts. One that has
    /// started runs to its end, so the text of the timeout says that the change may still
    /// happen; the connection is serial, so a second request can also wait behind the first.
    private static func run(_ action: MCPAction) -> MCPCallResult? {
        let ticket = Ticket()
        Task { @MainActor in
            guard ticket.begin() else {
                return
            }
            guard let appState = AppState.current else {
                ticket.finish(("holzBar is not ready yet.", true))
                return
            }
            ticket.finish(await LocalAccessActions.perform(action, appState: appState))
        }
        _ = ticket.semaphore.wait(timeout: .now() + timeout)
        return ticket.abandon()
    }

    /// The meeting point of the queue and the main actor.
    private final class Ticket: @unchecked Sendable {
        private enum Phase {
            case waiting
            case running
            case done(MCPCallResult)
            case abandoned
        }

        let semaphore = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var phase = Phase.waiting

        /// The main actor starts the work; `false` when the queue has given up already.
        func begin() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard case .waiting = phase else {
                return false
            }
            phase = .running
            return true
        }

        /// The main actor is done; the result is dropped when the queue has given up.
        func finish(_ result: MCPCallResult) {
            lock.lock()
            defer { lock.unlock() }
            guard case .running = phase else {
                return
            }
            phase = .done(result)
            semaphore.signal()
        }

        /// The queue stops waiting: the result if there is one, otherwise nothing, and from now
        /// on the main actor's work does not start or its result is dropped.
        func abandon() -> MCPCallResult? {
            lock.lock()
            defer { lock.unlock() }
            if case .done(let result) = phase {
                return result
            }
            phase = .abandoned
            return nil
        }
    }
}
