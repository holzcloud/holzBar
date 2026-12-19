// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("WiFiScanList")
struct WiFiScanListTests {
    private func entry(_ name: String?, _ signal: Int) -> WiFiScanEntry {
        WiFiScanEntry(name: name, signal: signal)
    }

    @Test("An empty scan gives no rows")
    func empty() {
        #expect(WiFiScanList.rows([]).isEmpty)
    }

    @Test("Signals that cannot be real are dropped")
    func impossibleSignals() {
        let rows = WiFiScanList.rows([
            entry("zero", 0),
            entry("positive", 12),
            entry("too weak", -128),
            entry("edge weak", -127),
            entry("edge strong", -1),
        ])
        #expect(rows.compactMap(\.name) == ["edge strong", "edge weak"])
    }

    @Test("A name shows once with its strongest signal")
    func sameNameOnce() {
        let rows = WiFiScanList.rows([entry("Home", -75), entry("Home", -45), entry("Home", -60)])
        #expect(rows.count == 1)
        #expect(rows[0].bars == 4)
    }

    @Test("Unnamed entries make one hidden row with the strongest of their signals")
    func hiddenRow() {
        let rows = WiFiScanList.rows([entry(nil, -85), entry("   ", -55), entry("", -90), entry("Cafe", -40)])
        #expect(rows.map(\.name) == ["Cafe", nil])
        #expect(rows[1].bars == 3)
    }

    @Test("Rows sort by signal, then name, and the hidden row comes last among equals")
    func order() {
        let rows = WiFiScanList.rows([
            entry("beta", -60),
            entry(nil, -60),
            entry("alpha", -60),
            entry("strong", -30),
            entry("weak", -90),
        ])
        #expect(rows.map(\.name) == ["strong", "alpha", "beta", nil, "weak"])
    }

    @Test("Names sort in the Finder's order when the signals are equal")
    func naturalNameOrder() {
        let rows = WiFiScanList.rows([entry("net 10", -50), entry("net 9", -50)])
        #expect(rows.compactMap(\.name) == ["net 9", "net 10"])
    }

    @Test("At most twelve rows stay, the strongest ones")
    func capsRows() {
        let entries = (0 ..< 20).map { entry("net \($0)", -40 - $0) }
        let rows = WiFiScanList.rows(entries)
        #expect(rows.count == WiFiScanList.maximumRows)
        #expect(rows.first?.name == "net 0")
        #expect(rows.last?.name == "net 11")
    }

    @Test("A name is cut at 32 characters")
    func cutsLongNames() {
        let long = String(repeating: "x", count: 40)
        let rows = WiFiScanList.rows([entry(long, -50)])
        #expect(rows.first?.name == String(repeating: "x", count: 32))
    }

    @Test("Names that are the same after the cut show once")
    func sameAfterCut() {
        let base = String(repeating: "y", count: 32)
        let rows = WiFiScanList.rows([entry(base + "a", -70), entry(base + "b", -50)])
        #expect(rows.count == 1)
        #expect(rows[0].bars == 4)
    }

    @Test("Two different names never share a row key, and the hidden row has its own")
    func keys() {
        let rows = WiFiScanList.rows([entry("a", -50), entry("b", -50), entry(nil, -50)])
        #expect(Set(rows.map(\.id)).count == 3)
    }

    @Test("The bars follow the boundaries, inclusive on the stronger side")
    func bars() {
        #expect(WiFiScanList.bars(forSignal: -30) == 4)
        #expect(WiFiScanList.bars(forSignal: -50) == 4)
        #expect(WiFiScanList.bars(forSignal: -51) == 3)
        #expect(WiFiScanList.bars(forSignal: -60) == 3)
        #expect(WiFiScanList.bars(forSignal: -61) == 2)
        #expect(WiFiScanList.bars(forSignal: -70) == 2)
        #expect(WiFiScanList.bars(forSignal: -71) == 1)
        #expect(WiFiScanList.bars(forSignal: -80) == 1)
        #expect(WiFiScanList.bars(forSignal: -81) == 0)
        #expect(WiFiScanList.bars(forSignal: -120) == 0)
    }
}

@Suite("WiFiScanAccess")
struct WiFiScanAccessTests {
    @Test("The system's answer maps to not asked, denied or allowed")
    func mapping() {
        #expect(WiFiScanAccess.from(rawStatus: 0) == .notAsked)
        #expect(WiFiScanAccess.from(rawStatus: 1) == .denied)
        #expect(WiFiScanAccess.from(rawStatus: 2) == .denied)
        #expect(WiFiScanAccess.from(rawStatus: 3) == .allowed)
        #expect(WiFiScanAccess.from(rawStatus: 4) == .allowed)
        #expect(WiFiScanAccess.from(rawStatus: 5) == .denied)
        #expect(WiFiScanAccess.from(rawStatus: -1) == .denied)
    }
}

@Suite("WiFiScanGate")
struct WiFiScanGateTests {
    @Test("The first scan may start")
    func first() {
        var gate = WiFiScanGate()
        let allowed = gate.begin(now: 0)
        #expect(allowed)
    }

    @Test("A second scan during a scan is refused, however late it asks")
    func notTwiceAtOnce() {
        var gate = WiFiScanGate()
        let first = gate.begin(now: 100)
        let same = gate.begin(now: 100)
        let later = gate.begin(now: 1000)
        #expect(first)
        #expect(!same)
        #expect(!later)
    }

    @Test("After a scan ends the next waits for the gap")
    func gap() {
        var gate = WiFiScanGate()
        let first = gate.begin(now: 10)
        gate.finish()
        let tooSoon = gate.begin(now: 12)
        let almost = gate.begin(now: 14.9)
        let ready = gate.begin(now: 15)
        #expect(first)
        #expect(!tooSoon)
        #expect(!almost)
        #expect(ready)
    }

    @Test("A refused request does not move the start")
    func refusedKeepsStart() {
        var gate = WiFiScanGate()
        _ = gate.begin(now: 10)
        gate.finish()
        let refused = gate.begin(now: 14)
        let ready = gate.begin(now: 15)
        #expect(!refused)
        #expect(ready)
    }

    @Test("Reset forgets the last start and a running scan")
    func reset() {
        var gate = WiFiScanGate()
        _ = gate.begin(now: 10)
        gate.reset()
        let again = gate.begin(now: 10.5)
        #expect(again)
    }
}
