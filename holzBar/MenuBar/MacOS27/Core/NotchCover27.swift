//
//  NotchCover27.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics

/// Keeps holzBar's icon out from under the notch on macOS 27.
///
/// On a crowded notched bar, macOS 27 can lay holzBar's own icon out under the notch, where
/// nobody can click it (Thaw #1195, #1153). Concealing visible apps to the right of the icon
/// moves it right by their width; holzBar conceals the nearest ones until the icon clears the
/// notch, for as long as the bar stays as it is. That concealment is transient and never
/// written to the saved layout.
nonisolated enum NotchCover27 {
    /// An app with an item drawn on the bar.
    typealias App = (bundleID: String, frame: CGRect)

    /// The visible apps to conceal, nearest to the icon first, so the icon clears the notch.
    ///
    /// The icon has to move right until its left edge passes the notch's right edge. The apps
    /// right of the icon are taken from the icon outwards (an app with several items counts
    /// once, with all their widths) until their widths add up to that; when they cannot, all
    /// of them are returned.
    ///
    /// - Parameters:
    ///   - iconFrame: The frame of holzBar's icon.
    ///   - visibleApps: The items drawn on the bar, with their apps.
    ///   - notchSpan: The horizontal span the notch covers.
    ///   - concealed: The apps already concealed.
    ///   - ownBundleID: holzBar's bundle identifier.
    /// - Returns: The apps to conceal, or none when the icon is clear of the notch.
    static func appsToConceal(
        iconFrame: CGRect,
        visibleApps: [App],
        notchSpan: ClosedRange<CGFloat>,
        concealed: Set<String>,
        ownBundleID: String
    ) -> [String] {
        guard iconFrame.maxX > notchSpan.lowerBound, iconFrame.minX < notchSpan.upperBound else {
            return []
        }
        let needed = notchSpan.upperBound - iconFrame.minX
        var order = [String]()
        var widths = [String: CGFloat]()
        for app in visibleApps.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            guard
                app.frame.minX >= iconFrame.midX,
                app.bundleID != ownBundleID,
                !concealed.contains(app.bundleID)
            else {
                continue
            }
            if widths[app.bundleID] == nil {
                order.append(app.bundleID)
            }
            widths[app.bundleID, default: 0] += app.frame.width
        }
        var freed: CGFloat = 0
        var answer = [String]()
        for bundleID in order {
            answer.append(bundleID)
            freed += widths[bundleID, default: 0]
            if freed >= needed {
                break
            }
        }
        return answer
    }

    /// The concealed sets of the assertions with the given apps concealed as well.
    ///
    /// The apps concealed together are the intersection of the sets, so the extra apps join
    /// every set; with no assertion they make one of their own.
    static func adding(_ apps: Set<String>, to sets: [Set<String>]) -> [Set<String>] {
        guard !apps.isEmpty else {
            return sets
        }
        guard !sets.isEmpty else {
            return [apps]
        }
        return sets.map { $0.union(apps) }
    }

    /// Whether the apps concealed for the notch are worth working out again after the
    /// sections' concealment changed from `before` to `after`.
    ///
    /// Only a change that conceals an app the sections did not conceal before can free room
    /// on the bar. One that conceals less leaves it at least as crowded: clearing then would
    /// show the apps concealed for the notch with the released ones, only to conceal them
    /// again a settled read later.
    static func sectionsMayFreeRoom(before: Set<String>, after: Set<String>) -> Bool {
        !after.isSubset(of: before)
    }

    /// What a move of the active menu bar to another display asks for.
    enum DisplayChange: Equatable {
        /// Nothing: the bar did not move, or nothing depends on the display it moved to.
        case none
        /// The apps concealed for the old display's notch are worked out again.
        case recompute
        /// The concealment is released and applied again once, so macOS lays the roomier bar
        /// out anew and the folded items come back (Thaw #1106).
        case relayout
    }

    /// Whether the bar of a display shows items folded behind the overflow button.
    ///
    /// The button has to sit on that display, as for the folded-item memory: the frames are
    /// global, and on displays stacked above each other an item of one bar could otherwise
    /// overlap the button of the other in its horizontal span.
    static func showsFoldedItems(itemFrames: [CGRect], chevronFrame: CGRect?, displayBounds: CGRect) -> Bool {
        guard let chevronFrame, displayBounds.intersects(chevronFrame) else {
            return false
        }
        return itemFrames.contains { frame in
            displayBounds.intersects(frame) && OverflowDetection27.isInOverflow(itemFrame: frame, chevronFrame: chevronFrame)
        }
    }

    /// What the active menu bar moving from one display to another asks for.
    ///
    /// The apps concealed for a notch belong to that display's bar, so on another display
    /// they are worked out again. Otherwise, when the bar moved to a roomier display (one
    /// without a notch, or a wider one) while the last read showed items folded behind the
    /// overflow button, the read of the new display still shows items folded, and holzBar
    /// conceals, the bar is laid out again. The relayout releases the concealment for a moment,
    /// so the hidden items are drawn: a roomier bar that already shows everything is left
    /// alone, so an ordinary switch between apps on two displays never flashes them.
    ///
    /// - Parameters:
    ///   - previousID: The display of the active bar at the last read, if any.
    ///   - currentID: The display of the active bar now.
    ///   - previousWidth: The width of the previous display.
    ///   - currentWidth: The width of the current display.
    ///   - hasNotch: Whether the current display has a notch.
    ///   - notchConcealedEmpty: Whether no app is concealed for the notch.
    ///   - hadFoldedItems: Whether the last read showed items folded behind the overflow button.
    ///   - hasFoldedItemsNow: Whether the read of the current display shows items folded there.
    ///   - isConcealing: Whether holzBar conceals any app.
    static func displayChange(
        previousID: CGDirectDisplayID?,
        currentID: CGDirectDisplayID,
        previousWidth: CGFloat,
        currentWidth: CGFloat,
        hasNotch: Bool,
        notchConcealedEmpty: Bool,
        hadFoldedItems: Bool,
        hasFoldedItemsNow: Bool,
        isConcealing: Bool
    ) -> DisplayChange {
        guard let previousID, previousID != currentID else {
            return .none
        }
        if !notchConcealedEmpty {
            return .recompute
        }
        let isRoomier = !hasNotch || currentWidth > previousWidth
        if hadFoldedItems, hasFoldedItemsNow, isRoomier, isConcealing {
            return .relayout
        }
        return .none
    }
}
