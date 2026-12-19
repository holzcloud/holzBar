// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("ReadoutStatusRows")
struct ReadoutStatusRowsTests {
    @Test("No source runs while the hub is not visible, whatever the choices are")
    func nothingWhileHidden() {
        for input in [false, true] {
            for network in [false, true] {
                #expect(ReadoutStatusPlan.sources(isVisible: false, showsInput: input, showsNetworkType: network).isEmpty)
            }
        }
    }

    @Test("While visible exactly the chosen sources run")
    func chosenSources() {
        #expect(ReadoutStatusPlan.sources(isVisible: true, showsInput: false, showsNetworkType: false).isEmpty)
        #expect(ReadoutStatusPlan.sources(isVisible: true, showsInput: true, showsNetworkType: false) == [.input])
        #expect(ReadoutStatusPlan.sources(isVisible: true, showsInput: false, showsNetworkType: true) == [.networkType])
        #expect(ReadoutStatusPlan.sources(isVisible: true, showsInput: true, showsNetworkType: true) == [.input, .networkType])
    }

    @Test("A path that is not satisfied is offline whatever interfaces it names")
    func offline() {
        for ethernet in [false, true] {
            for wifi in [false, true] {
                for other in [false, true] {
                    #expect(
                        NetworkTypeRule.resolve(
                            isSatisfied: false, usesEthernet: ethernet, usesWiFi: wifi, usesOther: other
                        ) == .offline
                    )
                }
            }
        }
    }

    @Test("A satisfied path is Ethernet before Wi-Fi before other, and a path with no interface is other")
    func satisfied() {
        func type(_ ethernet: Bool, _ wifi: Bool, _ other: Bool) -> NetworkType {
            NetworkTypeRule.resolve(isSatisfied: true, usesEthernet: ethernet, usesWiFi: wifi, usesOther: other)
        }
        #expect(type(true, false, false) == .ethernet)
        #expect(type(true, true, false) == .ethernet)
        #expect(type(true, true, true) == .ethernet)
        #expect(type(true, false, true) == .ethernet)
        #expect(type(false, true, false) == .wifi)
        #expect(type(false, false, true) == .other)
        #expect(type(false, false, false) == .other)
    }

    @Test("A VPN over Wi-Fi is Wi-Fi: the physical network wins")
    func tunnelOverWiFi() {
        #expect(
            NetworkTypeRule.resolve(isSatisfied: true, usesEthernet: false, usesWiFi: true, usesOther: true) == .wifi
        )
    }
}
