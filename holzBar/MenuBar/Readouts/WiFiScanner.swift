//
//  WiFiScanner.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreWLAN
import Foundation

/// What one scan brought back.
nonisolated enum WiFiScanOutcome: Equatable, Sendable {
    /// The networks the scan found, which can be none.
    case networks([WiFiScanEntry])
    /// There is no Wi-Fi interface, or the scan failed.
    case unavailable
}

/// Runs one scan for the networks around the Mac, through Apple's CoreWLAN.
///
/// The scan blocks for as long as it takes, so it never runs on the main actor. Only the name and
/// the signal of each network leave the function, as plain values: the system's network objects
/// do not. The file keeps nothing and logs nothing; a name lives in the caller's memory until the
/// hub closes.
nonisolated enum WiFiScanner {
    /// Scans once with the Mac's Wi-Fi interface, for every network, not for a named one.
    @concurrent
    static func scan() async -> WiFiScanOutcome {
        guard let interface = CWWiFiClient.shared().interface() else {
            return .unavailable
        }
        do {
            let found = try interface.scanForNetworks(withSSID: nil)
            return .networks(found.map { WiFiScanEntry(name: $0.ssid, signal: $0.rssiValue) })
        } catch {
            return .unavailable
        }
    }
}
