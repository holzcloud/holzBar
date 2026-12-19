//
//  ReadoutsSettings.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation
import Observation

/// Model for the System readouts module's own settings: how the network speed counts, which tiles
/// show, whether the CPU tile carries the thermal state line, which status rows show under the
/// tiles, how often the tiles read, whether the GPU load is read, which uses a private macOS
/// interface, and whether the tab offers the Wi-Fi scan. The unit and the GPU switch also serve
/// the widgets, so they work while the module is off. It saves itself in its `didSet`.
@MainActor
@Observable
final class ReadoutsSettings {
    /// The identifier of the System readouts module in ``ModuleCatalog``.
    static let moduleID = "system-readouts"

    /// Posted when ``rateUnit`` changes, so the menu bar widgets measure and draw the network
    /// speed again. Observed only while the Widgets module is on.
    static let rateUnitDidChange = Notification.Name("holzBar.ReadoutsRateUnitDidChange")

    /// How the network speed counts: bytes or bits per second. Bytes by default.
    var rateUnit = ReadoutRateUnit.bytes {
        didSet {
            guard rateUnit != oldValue else {
                return
            }
            Defaults.set(rateUnit.rawValue, forKey: .readoutsRateUnit)
            NotificationCenter.default.post(name: Self.rateUnitDidChange, object: nil)
        }
    }

    /// The ids of the tiles that are on, "thermal" for the thermal state line, "input" for the sound
    /// input row and "networkType" for the network type row; `nil` means everything is on, as long
    /// as the user has not chosen. Use ``isOn(_:)``, ``setTile(_:on:)``, ``setThermalLine(_:)``,
    /// ``setInput(_:)`` and ``setNetworkType(_:)``.
    private(set) var enabledTiles: [String]? {
        didSet {
            if let enabledTiles {
                Defaults.set(enabledTiles, forKey: .readoutTiles)
            } else {
                Defaults.removeObject(forKey: .readoutTiles)
            }
        }
    }

    /// How often the tiles read CPU, GPU, memory and network while the hub is open: 2, 5, 10 or
    /// 30 seconds, 2 by default.
    var tileRefreshSeconds = ReadoutTileRefresh.defaultSeconds {
        didSet {
            guard tileRefreshSeconds != oldValue else {
                return
            }
            Defaults.set(tileRefreshSeconds, forKey: .readoutsTileRefresh)
        }
    }

    /// Whether the load of the graphics processor is read: the Read GPU load switch. It uses a
    /// private macOS interface, so it is off by default and stored on this Mac only. A
    /// change makes the monitor start its GPU part afresh.
    var readsGPU = false {
        didSet {
            guard readsGPU != oldValue else {
                return
            }
            Defaults.set(readsGPU, forKey: .readoutsReadsGPU)
            appState?.systemMonitor.gpuSwitchDidChange()
        }
    }

    /// Whether the tab offers the Wi-Fi scan: the Wi-Fi scan switch. It needs Location Services,
    /// so it is off by default and stored on this Mac only. holzBar asks for the permission only
    /// when the user turns it on, after saying why.
    var scansWiFi = false {
        didSet {
            guard scansWiFi != oldValue else {
                return
            }
            Defaults.set(scansWiFi, forKey: .readoutsScansWiFi)
        }
    }

    @ObservationIgnored private weak var appState: AppState?

    /// Whether a tile is on.
    func isOn(_ kind: ReadoutTileKind) -> Bool {
        ReadoutTileChoice.isOn(kind.rawValue, stored: enabledTiles)
    }

    /// Whether the CPU tile carries the thermal state line.
    var showsThermalLine: Bool {
        ReadoutTileChoice.isOn(ReadoutTileChoice.thermalID, stored: enabledTiles)
    }

    /// Switches a tile on or off. The first switch-off stores every other tile as on.
    func setTile(_ kind: ReadoutTileKind, on: Bool) {
        enabledTiles = ReadoutTileChoice.setting(kind.rawValue, on: on, stored: enabledTiles)
    }

    /// Switches the thermal state line under the CPU tile on or off.
    func setThermalLine(_ on: Bool) {
        enabledTiles = ReadoutTileChoice.setting(ReadoutTileChoice.thermalID, on: on, stored: enabledTiles)
    }

    /// Whether the tab shows the row of the sound input under the tiles.
    var showsInput: Bool {
        ReadoutTileChoice.isOn(ReadoutTileChoice.inputID, stored: enabledTiles)
    }

    /// Switches the row of the sound input on or off.
    func setInput(_ on: Bool) {
        enabledTiles = ReadoutTileChoice.setting(ReadoutTileChoice.inputID, on: on, stored: enabledTiles)
    }

    /// Whether the tab shows the row of the network type under the tiles.
    var showsNetworkType: Bool {
        ReadoutTileChoice.isOn(ReadoutTileChoice.networkTypeID, stored: enabledTiles)
    }

    /// Switches the row of the network type on or off.
    func setNetworkType(_ on: Bool) {
        enabledTiles = ReadoutTileChoice.setting(ReadoutTileChoice.networkTypeID, on: on, stored: enabledTiles)
    }

    /// Loads the stored settings. A stored value that is not a unit is ignored, a tile list keeps
    /// only known ids and a refresh snaps to the nearest choice.
    func performSetup(with appState: AppState) {
        self.appState = appState
        Defaults.ifPresent(key: .readoutsReadsGPU, assign: &readsGPU)
        Defaults.ifPresent(key: .readoutsScansWiFi, assign: &scansWiFi)
        Defaults.ifPresent(key: .readoutsRateUnit) { (rawValue: Int) in
            if let unit = ReadoutRateUnit(rawValue: rawValue) {
                rateUnit = unit
            }
        }
        Defaults.ifPresent(key: .readoutTiles) { (stored: [String]) in
            enabledTiles = ReadoutTileChoice.sanitized(stored)
        }
        Defaults.ifPresent(key: .readoutsTileRefresh) { (seconds: Int) in
            tileRefreshSeconds = ReadoutTileRefresh.snapped(seconds)
        }
    }
}
