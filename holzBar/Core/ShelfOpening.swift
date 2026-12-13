//
//  ShelfOpening.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// What an opening of the holzBar Shelf has to do before the panel is shown, before macOS 27.
nonisolated enum ShelfOpening {
    /// What the opening does for the colour of the menu bar.
    enum ColorCapture: Equatable, Sendable {
        /// Capture before the panel is shown, so the colour does not flash.
        case captureNow
        /// Draw the held colour and capture again off the main thread.
        case reuseThenRefresh
        /// Draw the held colour; it is recent enough.
        case reuse
    }

    /// How long a capture counts as recent.
    static let colorReuseAge: Duration = .seconds(1)

    /// Whether the Shelf waits for the items and their pictures before it opens.
    ///
    /// - Parameters:
    ///   - listed: The tags of the items the Shelf will list.
    ///   - held: The tags that have a picture.
    static func waitsForPictures<Tag: Hashable>(listed: [Tag], held: Set<Tag>) -> Bool {
        // Nothing listed means the first read of the items has not finished.
        listed.isEmpty || !listed.allSatisfy(held.contains)
    }

    /// What to do for the colour.
    ///
    /// - Parameters:
    ///   - holdsCaptureOfDisplay: Whether a capture of the display the Shelf opens on is held.
    ///   - age: How old that capture is.
    static func colorCapture(holdsCaptureOfDisplay: Bool, age: Duration?) -> ColorCapture {
        guard holdsCaptureOfDisplay else {
            return .captureNow
        }
        guard let age, age < colorReuseAge else {
            return .reuseThenRefresh
        }
        return .reuse
    }
}
