// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("ActivatedApps")
struct ActivatedAppsTests {
    /// Notes each activation and returns what is taken after them, and what is taken next.
    private static func taken(_ activations: [Int32?]) -> [Set<Int32>?] {
        var apps = ActivatedApps()
        for pid in activations {
            apps.note(pid)
        }
        return [apps.take(), apps.take()]
    }

    @Test("Every process activated since the last read is asked, once")
    func everyActivatedProcess() {
        #expect(Self.taken([7, 8, 7]) == [[7, 8], nil])
    }

    @Test("Without an activation, or with an unknown one among them, the whole bar is read")
    func unknownActivation() {
        #expect(Self.taken([]) == [nil, nil])
        #expect(Self.taken([7, nil, 8]) == [nil, nil])
    }
}

@Suite("ActivationReadCheck")
struct ActivationReadCheckTests {
    private static func lastRead(
        displayID: UInt32? = 1,
        showedOverflowControl: Bool = false,
        foldedCount: Int = 0,
        itemsLeftEdge: Double? = 1000
    ) -> ActivationReadCheck.LastRead {
        ActivationReadCheck.LastRead(
            displayID: displayID,
            showedOverflowControl: showedOverflowControl,
            foldedCount: foldedCount,
            itemsLeftEdge: itemsLeftEdge
        )
    }

    private static func needsRead(
        _ lastRead: ActivationReadCheck.LastRead?,
        activeDisplayID: UInt32? = 1,
        menuMaxX: Double? = 300
    ) -> Bool {
        ActivationReadCheck.needsRead(
            lastRead: lastRead,
            activeDisplayID: activeDisplayID,
            applicationMenuMaxX: menuMaxX
        )
    }

    @Test("The same display with room to spare reads nothing")
    func quietSwitch() {
        #expect(!Self.needsRead(Self.lastRead()))
    }

    @Test("Before the first read of the whole bar, the bar is read")
    func noLastRead() {
        #expect(Self.needsRead(nil))
    }

    @Test("An unknown or another active display reads the bar")
    func anotherDisplay() {
        #expect(Self.needsRead(Self.lastRead(), activeDisplayID: nil))
        #expect(Self.needsRead(Self.lastRead(), activeDisplayID: 2))
        #expect(Self.needsRead(Self.lastRead(displayID: nil)))
        #expect(Self.needsRead(Self.lastRead(displayID: nil), activeDisplayID: nil))
    }

    @Test("A shown overflow control reads the bar")
    func overflowControl() {
        #expect(Self.needsRead(Self.lastRead(showedOverflowControl: true)))
    }

    @Test("Folded items read the bar")
    func foldedItems() {
        #expect(Self.needsRead(Self.lastRead(foldedCount: 1)))
    }

    @Test("An unknown left edge or menu end reads the bar")
    func unknownGeometry() {
        #expect(Self.needsRead(Self.lastRead(itemsLeftEdge: nil)))
        #expect(Self.needsRead(Self.lastRead(), menuMaxX: nil))
    }

    @Test("A menu that ends within the margin of the items reads the bar")
    func menuMargin() {
        let margin = ActivationReadCheck.menuMargin
        #expect(margin == 40)
        #expect(Self.needsRead(Self.lastRead(), menuMaxX: 1000 - margin))
        #expect(Self.needsRead(Self.lastRead(), menuMaxX: 1000 - margin + 1))
        #expect(!Self.needsRead(Self.lastRead(), menuMaxX: 1000 - margin - 1))
        #expect(Self.needsRead(Self.lastRead(), menuMaxX: 1200))
    }

    @Test("A display left of the main one is measured in its own negative coordinates")
    func negativeCoordinates() {
        #expect(!Self.needsRead(Self.lastRead(itemsLeftEdge: -400), menuMaxX: -900))
        #expect(Self.needsRead(Self.lastRead(itemsLeftEdge: -400), menuMaxX: -420))
    }
}
