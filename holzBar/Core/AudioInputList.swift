//
//  AudioInputList.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// One sound device as the system reports it for the input list, before the list is built.
nonisolated struct AudioInputDevice: Equatable, Sendable {
    /// The device's UID, the key of the device: the object identifier changes when a device
    /// leaves and returns.
    let uid: String
    let name: String
    /// The number of input channels; a loudspeaker has none.
    let inputChannels: Int
    let isHidden: Bool
    let transport: AudioTransport
}

/// One row of the input picker.
nonisolated struct AudioInputRow: Equatable, Sendable, Identifiable {
    /// The device's UID.
    let id: String
    let name: String
    /// The SF Symbol of the device's transport.
    let symbol: String
    /// Whether the system's default input is this device.
    let isCurrent: Bool
}

/// The inputs the System readouts tab offers.
///
/// The rules are those of ``AudioOutputList``: devices are keyed by UID, the system decides which
/// input is the default, and a switch is read back with ``AudioOutputSwitch``. Aggregate, virtual
/// and hidden devices and devices without input channels are left out. Rows sort by name in the
/// Finder's order with the UID as tie-break, and the current input is never moved to the top, so
/// rows do not jump after a switch.
nonisolated enum AudioInputList {
    /// The rows for the devices the system reports. `currentUID` is the default input's UID, or
    /// `nil` when it is unknown, which marks no row.
    static func rows(_ devices: [AudioInputDevice], currentUID: String?) -> [AudioInputRow] {
        var seen = Set<String>()
        let visible = devices.filter { device in
            device.inputChannels > 0
                && !device.isHidden
                && device.transport != .aggregate
                && device.transport != .virtual
                && seen.insert(device.uid).inserted
        }
        let sorted = visible.sorted { lhs, rhs in
            switch lhs.name.localizedStandardCompare(rhs.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: lhs.uid < rhs.uid
            }
        }
        return sorted.map { device in
            AudioInputRow(
                id: device.uid,
                name: cut(device.name),
                symbol: symbol(for: device.transport),
                isCurrent: device.uid == currentUID
            )
        }
    }

    /// The name of the device whose UID is current, cut like a row's name, even when that device is
    /// not listed (a hidden or aggregate device can be the default). `nil` without a match.
    static func currentName(_ devices: [AudioInputDevice], currentUID: String?) -> String? {
        guard let currentUID else {
            return nil
        }
        return devices.first { $0.uid == currentUID }.map { cut($0.name) }
    }

    /// The SF Symbol of a transport: the output list's symbols, except that a device with no
    /// transport of its own to show is a microphone.
    static func symbol(for transport: AudioTransport) -> String {
        switch transport {
        case .usb, .aggregate, .virtual, .other: "mic"
        case .builtIn, .bluetooth, .hdmi, .displayPort, .airPlay: AudioOutputList.symbol(for: transport)
        }
    }

    /// Whether the name becomes a picker: there is something to choose from two inputs on.
    static func offersPicker(_ rows: [AudioInputRow]) -> Bool {
        rows.count >= 2
    }

    private static func cut(_ name: String) -> String {
        String(name.prefix(AudioOutputList.maximumNameLength))
    }
}
