//
//  NetworkTypeMonitor.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation
import Network

/// Reports the kind of the network the Mac is on, from the system's path monitor.
///
/// The monitor only observes whether a path exists and over which kind of interface it runs: it
/// opens no connection and sends nothing. It reports on every change of the path and not on a
/// timer, so nothing polls. It exists only between ``start(onChange:)`` and ``stop()``, and an
/// update of a monitor that was stopped meanwhile is ignored. This is the only file of the status
/// row that names the Network framework.
@MainActor
final class NetworkTypeMonitor {
    private var monitor: NWPathMonitor?

    /// Whether the monitor runs.
    var isRunning: Bool {
        monitor != nil
    }

    /// Starts the monitor. Does nothing while it runs. `onChange` gets the kind of the path at the
    /// start and after each change, on the main actor.
    func start(onChange: @escaping @MainActor (NetworkType) -> Void) {
        guard monitor == nil else {
            return
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let type = NetworkTypeRule.resolve(
                isSatisfied: path.status == .satisfied,
                usesEthernet: path.usesInterfaceType(.wiredEthernet),
                usesWiFi: path.usesInterfaceType(.wifi),
                usesOther: path.usesInterfaceType(.other)
            )
            Task { @MainActor in
                self?.deliver(type, from: monitor, to: onChange)
            }
        }
        monitor.start(queue: .global(qos: .utility))
        self.monitor = monitor
    }

    /// Stops the monitor. Does nothing when it does not run.
    func stop() {
        monitor?.cancel()
        monitor = nil
    }

    /// Reads the kind of the network once: starts a monitor, takes its first answer and stops it
    /// again. `nil` when no answer comes within `timeout`. Nothing outlives the call.
    static func readOnce(timeout: Duration = .seconds(1)) async -> NetworkType? {
        let monitor = NetworkTypeMonitor()
        let answer = OneAnswer()
        let timer = Task {
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            answer.finish(nil)
        }
        let type = await withCheckedContinuation { (continuation: CheckedContinuation<NetworkType?, Never>) in
            answer.continuation = continuation
            monitor.start { answer.finish($0) }
        }
        timer.cancel()
        monitor.stop()
        return type
    }

    private func deliver(
        _ type: NetworkType,
        from sender: NWPathMonitor,
        to onChange: @MainActor (NetworkType) -> Void
    ) {
        // An update of a monitor that was stopped meanwhile is stale.
        guard sender === monitor else {
            return
        }
        onChange(type)
    }
}

/// The one answer of ``NetworkTypeMonitor/readOnce(timeout:)``: the first of the update and the
/// timeout resumes the waiting call, any later one is ignored.
@MainActor
private final class OneAnswer {
    var continuation: CheckedContinuation<NetworkType?, Never>?

    func finish(_ type: NetworkType?) {
        continuation?.resume(returning: type)
        continuation = nil
    }
}
