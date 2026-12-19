//
//  WiFiScanRows.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// One network a scan found: its name, when macOS shares it, and its signal strength.
nonisolated struct WiFiScanEntry: Equatable, Sendable {
    /// The network's name, or `nil` for a hidden network or a name macOS did not share.
    let name: String?
    /// The received signal strength in dBm: a negative number, closer to zero is stronger.
    let signal: Int
}

/// One row of the scan's list.
nonisolated struct WiFiScanRow: Equatable, Sendable, Identifiable {
    /// A key that is the same for the same name; the hidden networks share one key.
    let id: String
    /// The network's name, or `nil` for the one row that stands for every hidden network.
    let name: String?
    /// The signal in bars, from 0 to 4.
    let bars: Int
}

/// Which scanned networks the Wi-Fi scan's list shows, in which order, and with how many bars.
nonisolated enum WiFiScanList {
    /// The most rows the list shows.
    static let maximumRows = 12

    /// The longest name the list shows, in characters: a network name is at most 32 bytes.
    static let maximumNameLength = 32

    /// The key of the row of the hidden networks.
    private static let hiddenID = "hidden"

    /// The rows for the networks a scan found.
    ///
    /// An entry whose signal cannot be a real one (zero or above, or below -127 dBm) is dropped.
    /// Every name shows once, with the strongest signal of the entries that carry it; every entry
    /// without a name (or with a name of spaces only) becomes one row, "hidden", with the strongest
    /// signal of those. Rows sort by signal, strongest first, then by name, and the hidden row
    /// comes last among equals; at most ``maximumRows`` stay.
    static func rows(_ entries: [WiFiScanEntry]) -> [WiFiScanRow] {
        var strongest: [String: Int] = [:]
        var hiddenSignal: Int?
        for entry in entries where (-127 ... -1).contains(entry.signal) {
            guard let name = shown(entry.name) else {
                hiddenSignal = max(hiddenSignal ?? entry.signal, entry.signal)
                continue
            }
            strongest[name] = max(strongest[name] ?? entry.signal, entry.signal)
        }
        var found = strongest.map { name, signal in
            (row: WiFiScanRow(id: "name:" + name, name: name, bars: bars(forSignal: signal)), signal: signal)
        }
        if let hiddenSignal {
            found.append((WiFiScanRow(id: hiddenID, name: nil, bars: bars(forSignal: hiddenSignal)), hiddenSignal))
        }
        let ordered = found.sorted { lhs, rhs in
            if lhs.signal != rhs.signal {
                return lhs.signal > rhs.signal
            }
            switch (lhs.row.name, rhs.row.name) {
            case (nil, _): return false
            case (_?, nil): return true
            case let (leftName?, rightName?):
                switch leftName.localizedStandardCompare(rightName) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return leftName < rightName
                }
            }
        }.map(\.row)
        return Array(ordered.prefix(maximumRows))
    }

    /// The signal in bars: 4 at -50 dBm and stronger, 3 from -60, 2 from -70, 1 from -80 and 0
    /// below that.
    static func bars(forSignal signal: Int) -> Int {
        if signal >= -50 {
            return 4
        }
        if signal >= -60 {
            return 3
        }
        if signal >= -70 {
            return 2
        }
        return signal >= -80 ? 1 : 0
    }

    /// The name as the list shows it: cut at ``maximumNameLength`` characters, or `nil` when
    /// there is none or it is spaces only.
    private static func shown(_ name: String?) -> String? {
        guard let name, !name.allSatisfy(\.isWhitespace) else {
            return nil
        }
        return String(name.prefix(maximumNameLength))
    }
}

/// What the system's Location Services answer means for the scan.
nonisolated enum WiFiScanAccess: Equatable, Sendable {
    /// The user has not been asked yet.
    case notAsked
    /// The user said no, or Location Services is restricted.
    case denied
    /// The user said yes.
    case allowed

    /// The meaning of the raw value of the system's authorization status: 0 is not asked, 1 and 2
    /// are restricted and denied, 3 and 4 are allowed; anything else counts as denied.
    static func from(rawStatus: Int32) -> WiFiScanAccess {
        switch rawStatus {
        case 0: .notAsked
        case 3, 4: .allowed
        default: .denied
        }
    }
}

/// The rule that lets one scan run at a time, and not more often than every ``minimumGap``
/// seconds. The caller passes a time in seconds from a clock that never goes back.
nonisolated struct WiFiScanGate: Sendable {
    /// The shortest time between the starts of two scans, in seconds.
    static let minimumGap = 5.0

    private var isRunning = false
    private var lastStart: Double?

    /// Whether a scan may start at `now`. When it may, the gate counts it as running until
    /// ``finish()``.
    mutating func begin(now: Double) -> Bool {
        guard !isRunning else {
            return false
        }
        if let lastStart, now - lastStart < Self.minimumGap {
            return false
        }
        isRunning = true
        lastStart = now
        return true
    }

    /// The scan ended, so the next one may start once the gap has passed.
    mutating func finish() {
        isRunning = false
    }

    /// Forgets the running scan and the last start, so the next scan may start at once.
    mutating func reset() {
        isRunning = false
        lastStart = nil
    }
}
