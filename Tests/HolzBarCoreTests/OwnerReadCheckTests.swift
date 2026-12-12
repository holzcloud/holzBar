// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("OwnerReadCheck")
struct OwnerReadCheckTests {
    private static func item(
        _ element: Int = 1,
        identifier: String = "status",
        index: Int = 0,
        minX: Double = 100,
        minY: Double = 0,
        width: Double = 30,
        height: Double = 24
    ) -> OwnerReadCheck.Item<Int> {
        OwnerReadCheck.Item(
            element: element,
            identifier: identifier,
            index: index,
            minX: minX,
            minY: minY,
            width: width,
            height: height
        )
    }

    private static func hasChanged(
        _ previous: [OwnerReadCheck.Item<Int>]?,
        _ answer: OwnerReadCheck.Answer<Int>,
        isConcealed: Bool = false
    ) -> Bool {
        OwnerReadCheck.hasChanged(previous: previous, answer: answer, isConcealed: isConcealed, sameElement: ==)
    }

    @Test("A timed-out answer is a change")
    func timeoutIsAChange() {
        #expect(Self.hasChanged([Self.item()], .failed(timedOut: true)))
        #expect(Self.hasChanged([Self.item()], .failed(timedOut: true), isConcealed: true))
        #expect(Self.hasChanged(nil, .failed(timedOut: true)))
    }

    @Test("A failed answer without previous items is no change")
    func failureWithoutItemsIsNoChange() {
        #expect(!Self.hasChanged(nil, .failed(timedOut: false)))
        #expect(!Self.hasChanged([], .failed(timedOut: false)))
    }

    @Test("A failed answer changes what an app had, unless its items are concealed")
    func failureWithItems() {
        #expect(Self.hasChanged([Self.item()], .failed(timedOut: false)))
        #expect(!Self.hasChanged([Self.item()], .failed(timedOut: false), isConcealed: true))
    }

    @Test("An empty answer of a concealed app keeps its items")
    func emptyAnswerOfAConcealedApp() {
        #expect(!Self.hasChanged([Self.item()], .items([]), isConcealed: true))
        // Shown, the same answer means the items are gone.
        #expect(Self.hasChanged([Self.item()], .items([])))
    }

    @Test("Without previous items, any item is a change and none is no change")
    func answersWithoutPreviousItems() {
        for isConcealed in [false, true] {
            #expect(Self.hasChanged(nil, .items([Self.item()]), isConcealed: isConcealed))
            #expect(Self.hasChanged([], .items([Self.item()]), isConcealed: isConcealed))
            #expect(!Self.hasChanged(nil, .items([]), isConcealed: isConcealed))
            #expect(!Self.hasChanged([], .items([]), isConcealed: isConcealed))
        }
    }

    @Test("Equal lists are no change")
    func equalLists() {
        let items = [Self.item(1), Self.item(2, identifier: "other", index: 1, minX: 130)]
        #expect(!Self.hasChanged(items, .items(items)))
        #expect(!Self.hasChanged(items, .items(items), isConcealed: true))
    }

    @Test("Another count of items is a change")
    func otherCount() {
        let one = [Self.item(1)]
        let two = [Self.item(1), Self.item(2, index: 1, minX: 130)]
        #expect(Self.hasChanged(one, .items(two)))
        #expect(Self.hasChanged(two, .items(one)))
        #expect(Self.hasChanged(two, .items(one), isConcealed: true))
    }

    @Test("Another identifier, index or element is a change")
    func otherIdentity() {
        let previous = [Self.item()]
        #expect(Self.hasChanged(previous, .items([Self.item(identifier: "renamed")])))
        #expect(Self.hasChanged(previous, .items([Self.item(index: 1)])))
        // An item destroyed and created again at the same place.
        #expect(Self.hasChanged(previous, .items([Self.item(2)])))
    }

    @Test("A frame that differs in whole points is a change")
    func movedFrame() {
        let previous = [Self.item()]
        #expect(Self.hasChanged(previous, .items([Self.item(minX: 101)])))
        #expect(Self.hasChanged(previous, .items([Self.item(minY: 1)])))
        #expect(Self.hasChanged(previous, .items([Self.item(width: 31)])))
        #expect(Self.hasChanged(previous, .items([Self.item(height: 22)])))
    }

    @Test("A frame that differs by less than half a point is no change")
    func jitteringFrame() {
        let previous = [Self.item()]
        let jittered = Self.item(minX: 100.4, minY: -0.4, width: 29.6, height: 24.4)
        #expect(!Self.hasChanged(previous, .items([jittered])))
    }
}
