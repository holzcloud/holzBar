//
//  ItemDrawing27.swift
//  holzBar
//
//  Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
//
//  SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics

/// Decides whether an item reported through Accessibility is drawn on the active menu bar.
///
/// Accessibility keeps a concealed application's items at the frames where they were last
/// drawn, which can be on the other display (measured on macOS 27.0). Such items still
/// belong in holzBar's sections, so they are kept but not treated as drawn.
nonisolated enum ItemDrawing27 {
    static func isDrawn(itemFrame: CGRect, activeDisplayBounds: CGRect?, chevronFrame: CGRect?) -> Bool {
        if let activeDisplayBounds, !activeDisplayBounds.intersects(itemFrame) {
            return false
        }
        return !OverflowDetection27.isInOverflow(itemFrame: itemFrame, chevronFrame: chevronFrame)
    }
}
