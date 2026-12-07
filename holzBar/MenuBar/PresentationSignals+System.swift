//
//  PresentationSignals+System.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit

/// What the system says about the signals ``PresentationSignals/isPresenting(mirroredDisplays:runningBundleIDs:)``
/// takes. Both are read when asked, without a permission.
@MainActor
extension PresentationSignals {
    /// The most displays read at once; a Mac drives far fewer.
    private static let maximumDisplays = 32

    /// The number of active displays that are part of a mirror set, as its source or as a
    /// mirror; 0 when nothing is mirrored, including with an extended desktop.
    ///
    /// `CGGetActiveDisplayList` lists the displays that can be drawn to, and
    /// `CGDisplayIsInMirrorSet` tells whether a display mirrors or is mirrored (in hardware
    /// mirroring only the set's primary display is active, so it alone counts). Both are public
    /// CoreGraphics calls, cheap enough to run on every notch hub opening and notification.
    static func mirroredDisplayCount() -> Int {
        var displays = [CGDirectDisplayID](repeating: 0, count: maximumDisplays)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(maximumDisplays), &displays, &count) == .success else {
            return 0
        }
        return displays.prefix(Int(count)).count { CGDisplayIsInMirrorSet($0) != 0 }
    }

    /// The bundle identifiers of the running applications.
    static func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }
}
