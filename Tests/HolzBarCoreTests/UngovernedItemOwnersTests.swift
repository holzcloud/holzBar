// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("UngovernedItemOwners")
struct UngovernedItemOwnersTests {
    @Test("Every listed name matches in any case")
    func listedNamesMatch() {
        #expect(!UngovernedItemOwners.processNames.isEmpty)
        for name in UngovernedItemOwners.processNames {
            #expect(name == name.lowercased())
            #expect(UngovernedItemOwners.contains(namespace: name))
            #expect(UngovernedItemOwners.contains(namespace: name.uppercased()))
            #expect(UngovernedItemOwners.contains(namespace: name.prefix(1).uppercased() + name.dropFirst()))
        }
    }

    @Test("Other namespaces do not match")
    func othersAreNot() {
        for name in UngovernedItemOwners.processNames {
            let bare = name.split(separator: ".").first.map(String.init) ?? name
            #expect(!UngovernedItemOwners.contains(namespace: bare))
            #expect(!UngovernedItemOwners.contains(namespace: " \(name)"))
            #expect(!UngovernedItemOwners.contains(namespace: "\(name).app"))
        }
        for namespace in ["", "com.apple.controlcenter", "sideloadly-daemon", "explorer", "wine", "wineserver", "com.codeweavers.CrossOver"] {
            #expect(!UngovernedItemOwners.contains(namespace: namespace))
        }
    }

    @Test("The list is Wine's Windows shell")
    func listIsVerified() {
        #expect(UngovernedItemOwners.processNames == ["explorer.exe"])
    }

    @Test("Only an automatic pass leaves an ungoverned item alone")
    func reconcilingRule() {
        #expect(!UngovernedItemOwners.allowsReconciling(isUngoverned: true, arrangedByUser: false))
        #expect(UngovernedItemOwners.allowsReconciling(isUngoverned: true, arrangedByUser: true))
        #expect(UngovernedItemOwners.allowsReconciling(isUngoverned: false, arrangedByUser: false))
        #expect(UngovernedItemOwners.allowsReconciling(isUngoverned: false, arrangedByUser: true))
    }
}
