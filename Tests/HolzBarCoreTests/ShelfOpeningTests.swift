//
//  ShelfOpeningTests.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Testing

@testable import HolzBarCore

@Suite("Shelf opening")
struct ShelfOpeningTests {
    @Test("With no item listed yet the Shelf waits")
    func nothingListed() {
        let waits = ShelfOpening.waitsForPictures(listed: [String](), held: ["a"])
        #expect(waits)
    }

    @Test("One listed item without a picture makes the Shelf wait")
    func oneMissing() {
        let waits = ShelfOpening.waitsForPictures(listed: ["a", "b", "c"], held: ["a", "c"])
        #expect(waits)
    }

    @Test("With every listed item held the Shelf does not wait")
    func allHeld() {
        let waits = ShelfOpening.waitsForPictures(listed: ["a", "b"], held: ["a", "b", "other"])
        #expect(!waits)
    }

    @Test("Without a capture of this display the colour is captured now")
    func nothingCaptured() {
        let withoutAge = ShelfOpening.colorCapture(holdsCaptureOfDisplay: false, age: nil)
        let withAge = ShelfOpening.colorCapture(holdsCaptureOfDisplay: false, age: .zero)
        #expect(withoutAge == .captureNow)
        #expect(withAge == .captureNow)
    }

    @Test("A capture younger than the reuse age is reused")
    func young() {
        let decision = ShelfOpening.colorCapture(holdsCaptureOfDisplay: true, age: .milliseconds(200))
        #expect(decision == .reuse)
    }

    @Test("An older capture is reused and refreshed")
    func old() {
        let decision = ShelfOpening.colorCapture(holdsCaptureOfDisplay: true, age: .seconds(30))
        #expect(decision == .reuseThenRefresh)
    }

    @Test("At exactly the reuse age the capture is refreshed")
    func atTheReuseAge() {
        let decision = ShelfOpening.colorCapture(holdsCaptureOfDisplay: true, age: ShelfOpening.colorReuseAge)
        #expect(decision == .reuseThenRefresh)
    }
}
