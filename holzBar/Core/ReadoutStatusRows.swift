//
//  ReadoutStatusRows.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// A source of the status rows under the tiles of the System readouts tab. A source holds a
/// system listener or monitor, so it runs only while it is asked for.
nonisolated enum ReadoutStatusSource: CaseIterable, Sendable {
    /// The sound input device: the list of devices and the default.
    case input
    /// The kind of the network path.
    case networkType
}

/// The kind of network the Mac is on, as the status row names it.
nonisolated enum NetworkType: Equatable, Sendable {
    case wifi
    case ethernet
    /// A network that is neither: a tunnel, a cellular link through a phone, anything else.
    case other
    /// No network path.
    case offline
}

/// How the facts of a network path become the kind the row shows.
nonisolated enum NetworkTypeRule {
    /// Offline when the path is not satisfied; otherwise Ethernet when the path uses wired
    /// Ethernet, else Wi-Fi when it uses Wi-Fi, else other. The physical network wins: a VPN over
    /// Wi-Fi uses Wi-Fi and the other type, and is Wi-Fi. A satisfied path that names no interface
    /// is other.
    static func resolve(isSatisfied: Bool, usesEthernet: Bool, usesWiFi: Bool, usesOther: Bool) -> NetworkType {
        guard isSatisfied else {
            return .offline
        }
        if usesEthernet {
            return .ethernet
        }
        if usesWiFi {
            return .wifi
        }
        return .other
    }
}

/// Which status sources run.
nonisolated enum ReadoutStatusPlan {
    /// The sources that run: none while the hub is not visible (closed, or the Mac resting),
    /// whatever the choices are; while visible exactly the ones the choices ask for.
    static func sources(isVisible: Bool, showsInput: Bool, showsNetworkType: Bool) -> Set<ReadoutStatusSource> {
        guard isVisible else {
            return []
        }
        var sources = Set<ReadoutStatusSource>()
        if showsInput {
            sources.insert(.input)
        }
        if showsNetworkType {
            sources.insert(.networkType)
        }
        return sources
    }
}
