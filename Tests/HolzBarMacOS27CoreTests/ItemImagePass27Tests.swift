// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Testing
@testable import HolzBarMacOS27Core

@Suite("Item image passes")
struct ItemImagePass27Tests {
    private static let fingerprint = ItemImagePass27.Fingerprint(
        stripHash: 1,
        stripFrame: CGRect(x: 0, y: 0, width: 1512, height: 33),
        scale: 2,
        displayID: 1,
        generation: 0,
        frames: ["a:Item": CGRect(x: 1200, y: 4, width: 34, height: 24)],
        concealedPIDs: [42]
    )

    /// The pass after a clean one that saw ``fingerprint``.
    private static func afterCleanPass() -> ItemImagePass27 {
        var passes = ItemImagePass27()
        passes.finished(fingerprint, clean: true)
        return passes
    }

    @Test("Equal size and pixels give the same hash")
    func sameHash() {
        let pixels: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let first = ItemImagePass27.pixelHash(pixels: pixels, width: 2, height: 1)
        #expect(ItemImagePass27.pixelHash(pixels: Array(pixels), width: 2, height: 1) == first)
    }

    @Test("A changed byte, width or height changes the hash")
    func changedHash() {
        let pixels: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let first = ItemImagePass27.pixelHash(pixels: pixels, width: 2, height: 1)
        var changed = pixels
        changed[7] = 9
        #expect(ItemImagePass27.pixelHash(pixels: changed, width: 2, height: 1) != first)
        #expect(ItemImagePass27.pixelHash(pixels: pixels, width: 1, height: 1) != first)
        #expect(ItemImagePass27.pixelHash(pixels: pixels, width: 2, height: 2) != first)
        #expect(ItemImagePass27.pixelHash(pixels: pixels, width: 1, height: 2) != first)
    }

    @Test("The hash is the same on every launch")
    func fixedHash() {
        #expect(ItemImagePass27.pixelHash(pixels: [], width: 0, height: 0) == 0x8820_1fb9_60ff_6465)
    }

    @Test("A picture that is not held yet is stored")
    func newPicture() {
        #expect(ItemImagePass27.needsStore(newHash: 1, newScale: 2, heldHash: nil, heldScale: nil))
    }

    @Test("A picture with other pixels or another scale is stored")
    func changedPicture() {
        #expect(ItemImagePass27.needsStore(newHash: 2, newScale: 2, heldHash: 1, heldScale: 2))
        #expect(ItemImagePass27.needsStore(newHash: 1, newScale: 1, heldHash: 1, heldScale: 2))
    }

    @Test("A picture equal to the held one is not stored again")
    func samePicture() {
        #expect(!ItemImagePass27.needsStore(newHash: 1, newScale: 2, heldHash: 1, heldScale: 2))
    }

    @Test("The first pass has no reference")
    func firstPass() {
        #expect(!ItemImagePass27().isUnchanged(Self.fingerprint))
    }

    @Test("A clean pass is the reference for the next one")
    func cleanPass() {
        #expect(Self.afterCleanPass().isUnchanged(Self.fingerprint))
    }

    @Test("A pass that left an item out is no reference")
    func uncleanPass() {
        var passes = Self.afterCleanPass()
        passes.finished(Self.fingerprint, clean: false)
        #expect(!passes.isUnchanged(Self.fingerprint))
    }

    @Test("Any difference makes the bar changed")
    func differences() {
        let passes = Self.afterCleanPass()
        func isUnchanged(_ change: (inout ItemImagePass27.Fingerprint) -> Void) -> Bool {
            var fingerprint = Self.fingerprint
            change(&fingerprint)
            return passes.isUnchanged(fingerprint)
        }
        #expect(isUnchanged { _ in })
        #expect(!isUnchanged { $0.stripHash = 2 })
        #expect(!isUnchanged { $0.stripFrame.size.height = 37 })
        #expect(!isUnchanged { $0.scale = 1 })
        #expect(!isUnchanged { $0.displayID = 2 })
        #expect(!isUnchanged { $0.generation = 1 })
        #expect(!isUnchanged { $0.frames["a:Item"]?.origin.x += 1 })
        #expect(!isUnchanged { $0.frames["b:Item"] = .zero })
        #expect(!isUnchanged { $0.frames = [:] })
        #expect(!isUnchanged { $0.concealedPIDs = [43] })
    }

    @Test("Forgetting drops the reference")
    func forgetting() {
        var passes = Self.afterCleanPass()
        passes.forget()
        #expect(!passes.isUnchanged(Self.fingerprint))
    }

    @Test("A bar with no items compares like any other")
    func emptyBar() {
        var fingerprint = Self.fingerprint
        fingerprint.frames = [:]
        var passes = ItemImagePass27()
        #expect(!passes.isUnchanged(fingerprint))
        passes.finished(fingerprint, clean: true)
        #expect(passes.isUnchanged(fingerprint))
    }
}
