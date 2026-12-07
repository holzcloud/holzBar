//
//  DDCBus.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: DDC/CI on Apple silicon, follows
//  MonitorControl (https://github.com/MonitorControl/MonitorControl, MIT License) and
//  m1ddc by waydabber (https://github.com/waydabber/m1ddc, MIT License)
//

import Dispatch
import Foundation

/// The one place the app talks DDC/CI to external monitors.
///
/// A transfer blocks for tens of milliseconds, so the bus runs on a serial queue of its own,
/// never on the main actor or the cooperative pool, and a transfer has no suspension point:
/// two transfers never interleave. The bus does nothing until it is called: creating it only
/// creates its queue, and the functions of ``IOAVServiceBridge`` are looked up at the first
/// ``load()``. The callers create it only while External monitors (DDC) is on, count its
/// failures and switch the part off by themselves. Nothing is logged or stored.
actor DDCBus {
    /// Whether this Mac can use the bus at all: only Macs with Apple silicon.
    nonisolated static var supportsThisMac: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }

    private nonisolated let queue = DispatchSerialQueue(label: "com.holzcloud.holzBar.DDCBus", qos: .userInitiated)

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    private var loadResult: PrivateFeatureGate.LoadResult?
    private var session: DDCSession<IOAVServiceBridge>?

    init() {}

    /// Looks the functions up the first time; later calls return the same result.
    func load() -> PrivateFeatureGate.LoadResult {
        if let loadResult {
            return loadResult
        }
        let result: PrivateFeatureGate.LoadResult
        if let bridge = IOAVServiceBridge.load() {
            session = DDCSession(transport: bridge)
            result = .loaded
        } else {
            result = .symbolMissing
        }
        loadResult = result
        return result
    }

    /// One report per display, in the given order. Before a successful ``load()`` every display
    /// reports that it was not asked.
    func survey(_ displays: [DDCDisplayMatch.Display], opening: Int) -> [DDCDisplayReport] {
        guard session != nil else {
            return displays.map { DDCDisplayReport(id: $0.id, outcome: .noAnswer(tried: false)) }
        }
        return session?.survey(displays, opening: opening) ?? []
    }

    /// Reads a control of a display.
    func read(_ control: DDCControl, of display: UInt32) -> DDCControlValue? {
        session?.read(control, of: display)
    }

    /// Reads a control after a write, searching the registry again once if it gives nothing.
    func readBack(_ control: DDCControl, of display: UInt32) -> DDCControlValue? {
        session?.readBack(control, of: display)
    }

    /// Sets a control of a display that was read before. `true` only when the monitor was sent
    /// the value.
    func write(_ control: DDCControl, raw: UInt16, to display: UInt32) -> Bool {
        session?.write(control, raw: raw, to: display) ?? false
    }
}
