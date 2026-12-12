//
//  ItemImagePass27.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics
import Foundation

/// Tells whether a capture of the menu bar on macOS 27 would only repeat the last one.
///
/// The pictures of the items are cut from one capture of the bar. When the capture, and what
/// decides how it is cut, equal those of the last clean pass, the pass would produce the
/// pictures that are stored already, so it can end right after the capture.
///
/// A pass is clean when no item was left out of it: none had moved, was drawn over another or
/// was refused as another application's glyph. Such an item needs another pass, even of a bar
/// that looks the same. A tile in which no glyph is found does not count: the same capture gives
/// the same tile, so another pass would find none either.
nonisolated struct ItemImagePass27: Equatable, Sendable {
    /// Everything a pass makes its pictures from.
    nonisolated struct Fingerprint: Equatable, Sendable {
        /// ``ItemImagePass27/pixelHash(pixels:width:height:)`` of the captured strip.
        var stripHash: UInt64
        /// The captured strip in global points.
        var stripFrame: CGRect
        /// The captured pixels per point.
        var scale: CGFloat
        /// The display the strip was captured from.
        var displayID: UInt32
        /// Changes when the stored pictures are discarded, for an appearance switch.
        var generation: Int
        /// The frames of the items on screen that are not concealed, by tag.
        var frames: [String: CGRect]
        /// The processes whose items are concealed.
        var concealedPIDs: Set<Int32>
    }

    /// The fingerprint of the last pass, when it was clean.
    private var reference: Fingerprint?

    /// Whether a pass with the given fingerprint would repeat the last clean one.
    func isUnchanged(_ fingerprint: Fingerprint) -> Bool {
        reference == fingerprint
    }

    /// Records a pass that ran to its end; only a clean one can be repeated.
    mutating func finished(_ fingerprint: Fingerprint, clean: Bool) {
        reference = clean ? fingerprint : nil
    }

    /// Makes the next pass run in full, because a stored picture was dropped.
    mutating func forget() {
        reference = nil
    }

    /// Whether a freshly cut picture differs from the one held for its item, by the hash of
    /// its pixels or by its scale, so it has to be stored. With no held picture both held
    /// values are `nil`, and it does.
    static func needsStore(newHash: UInt64, newScale: CGFloat, heldHash: UInt64?, heldScale: CGFloat?) -> Bool {
        heldHash != newHash || heldScale != newScale
    }

    /// A hash of an image's size and pixels: FNV-1a over both.
    ///
    /// Unlike a seeded hash, it is the same on every launch, so it can be stored and
    /// compared with the hash of a picture captured later.
    static func pixelHash(pixels: [UInt8], width: Int, height: Int) -> UInt64 {
        let prime: UInt64 = 0x0000_0100_0000_01b3
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for value in [width, height] {
            withUnsafeBytes(of: UInt64(value).littleEndian) { bytes in
                for byte in bytes {
                    hash = (hash ^ UInt64(byte)) &* prime
                }
            }
        }
        for byte in pixels {
            hash = (hash ^ UInt64(byte)) &* prime
        }
        return hash
    }
}
