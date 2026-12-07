//
//  OverflowDetection27.swift
//  holzBar
//
//  Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
//
//  SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics

/// Recognises items folded into the system overflow on macOS 27.
nonisolated enum OverflowDetection27 {
    /// Measured on macOS 27.0: while the overflow is collapsed, every folded item
    /// reports a frame stacked against the overflow button, overlapping it. While it
    /// is expanded, folded items are drawn and report their real frames.
    static func isInOverflow(itemFrame: CGRect, chevronFrame: CGRect?) -> Bool {
        guard let chevronFrame else {
            return false
        }
        return itemFrame.maxX > chevronFrame.minX && itemFrame.minX < chevronFrame.maxX
    }
}
