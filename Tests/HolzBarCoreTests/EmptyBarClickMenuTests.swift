// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("EmptyBarClickMenu")
struct EmptyBarClickMenuTests {
    @Test("Before macOS 27.2 a right-click opens holzBar's menu", arguments: [(14, 7), (15, 6), (26, 4), (27, 0), (27, 1)])
    func beforeTheSystemMenu(version: (Int, Int)) {
        #expect(!EmptyBarClickMenu.systemOpensOwnMenu(major: version.0, minor: version.1))
        #expect(EmptyBarClickMenu.opensHolzBarMenu(optionHeld: false, major: version.0, minor: version.1))
        #expect(EmptyBarClickMenu.opensHolzBarMenu(optionHeld: true, major: version.0, minor: version.1))
    }

    @Test("From macOS 27.2 a plain right-click is macOS's", arguments: [(27, 2), (27, 3), (28, 0), (29, 1)])
    func fromTheSystemMenu(version: (Int, Int)) {
        #expect(EmptyBarClickMenu.systemOpensOwnMenu(major: version.0, minor: version.1))
        #expect(!EmptyBarClickMenu.opensHolzBarMenu(optionHeld: false, major: version.0, minor: version.1))
        #expect(EmptyBarClickMenu.opensHolzBarMenu(optionHeld: true, major: version.0, minor: version.1))
    }

    @Test("The boundary lies between 27.1 and 27.2")
    func boundary() {
        #expect(!EmptyBarClickMenu.systemOpensOwnMenu(major: 27, minor: 1))
        #expect(EmptyBarClickMenu.systemOpensOwnMenu(major: 27, minor: 2))
        #expect(EmptyBarClickMenu.systemOpensOwnMenu(major: 28, minor: 0))
        #expect(!EmptyBarClickMenu.systemOpensOwnMenu(major: 26, minor: 9))
    }

    @Test("The live rule is the pure rule on this Mac's version")
    func liveCheck() {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let major = version.majorVersion
        let minor = version.minorVersion
        #expect(EmptyBarClickMenu.systemOpensOwnMenu == EmptyBarClickMenu.systemOpensOwnMenu(major: major, minor: minor))
        for optionHeld in [false, true] {
            #expect(
                EmptyBarClickMenu.opensHolzBarMenu(optionHeld: optionHeld)
                    == EmptyBarClickMenu.opensHolzBarMenu(optionHeld: optionHeld, major: major, minor: minor)
            )
        }
        #expect(EmptyBarClickMenu.opensHolzBarMenu(optionHeld: true))
    }
}
