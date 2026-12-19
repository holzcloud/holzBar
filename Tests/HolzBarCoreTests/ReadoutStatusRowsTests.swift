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
    }
}
