//
//  ItemHitTest27.swift
//  holzBar
//
//  Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
//
//  SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CoreGraphics
import Darwin

/// Decides whether the pointer rests on a menu bar item on macOS 27.
///
/// There are no item windows on macOS 27, so the test uses the Accessibility
/// frames holzBar cached for the drawn items, plus the system items and the overflow
/// button. Accessibility reports the apps' frames only for the active menu bar; on the
/// other display the frames MenuBarAgent draws there (`drawnFramesOnDisplay`) stand in,
/// so an item there counts as an item and its menu opens instead of holzBar revealing
/// hidden items (Thaw #1159, #1138, #1137).
nonisolated enum ItemHitTest27 {
    nonisolated struct Item: Equatable {
        let frame: CGRect
        let ownerPID: pid_t
        let isOnScreen: Bool
    }

    /// Whether the pointer rests in the part of the bar that holds items, gaps included.
    ///
    /// The gaps between items are not empty bar: hovering them must not reveal a section,
    /// because the whole right-hand run of icons belongs to the items. The area starts where
    /// that run starts (`itemsAreaLeftEdge`) and reaches the display's right edge.
    static func isInsideItemsArea(
        point: CGPoint,
        displayBounds: CGRect,
        items: [Item],
        concealedPIDs: Set<pid_t>,
        systemFrames: [CGRect],
        rememberedLeftEdge: CGFloat?,
        drawnFramesOnDisplay: [CGRect] = []
    ) -> Bool {
        guard displayBounds.minX...displayBounds.maxX ~= point.x else {
            return false
        }
        guard let leftEdge = itemsAreaLeftEdge(
            displayBounds: displayBounds,
            items: items,
            concealedPIDs: concealedPIDs,
            systemFrames: systemFrames,
            rememberedLeftEdge: rememberedLeftEdge,
            drawnFramesOnDisplay: drawnFramesOnDisplay
        ) else {
            return false
        }
        return point.x >= leftEdge
    }

    /// Where the run of items on a display starts, or `nil` when nothing is known there.
    ///
    /// The run starts at the leftmost thing drawn on this display. Frames left behind on
    /// the other display are ignored. The edge remembered from the last read counts
    /// alongside the frames holzBar has cached, because that cache holds only the items holzBar
    /// manages: the run of the bar can start further left than anything in it. Only items
    /// that are drawn feed that edge, so the space a concealed section frees is not swallowed.
    /// The split menu bar shape sizes its trailing half from the same edge.
    static func itemsAreaLeftEdge(
        displayBounds: CGRect,
        items: [Item],
        concealedPIDs: Set<pid_t>,
        systemFrames: [CGRect],
        rememberedLeftEdge: CGFloat?,
        drawnFramesOnDisplay: [CGRect] = []
    ) -> CGFloat? {
        func isOnThisDisplay(_ frame: CGRect) -> Bool {
            frame.minX >= displayBounds.minX && frame.minX <= displayBounds.maxX
        }
        var edges = items
            .filter { $0.isOnScreen && !concealedPIDs.contains($0.ownerPID) && isOnThisDisplay($0.frame) }
            .map(\.frame.minX)
        edges += systemFrames.filter(isOnThisDisplay).map(\.minX)
        // On the display whose bar is not active, what MenuBarAgent draws there.
        edges += drawnFramesOnDisplay.filter(isOnThisDisplay).map(\.minX)
        if let remembered = rememberedLeftEdge, displayBounds.minX...displayBounds.maxX ~= remembered {
            edges.append(remembered)
        }
        return edges.min()
    }

    /// Whether the pointer rests on an item: a drawn cached item, a system item, or (on
    /// the display whose bar is not active) a frame MenuBarAgent draws there.
    static func isInsideItem(
        point: CGPoint,
        items: [Item],
        concealedPIDs: Set<pid_t>,
        systemFrames: [CGRect],
        drawnFramesOnDisplay: [CGRect] = []
    ) -> Bool {
        let isInsideDrawnItem = items.contains { item in
            item.isOnScreen && !concealedPIDs.contains(item.ownerPID) && item.frame.contains(point)
        }
        return isInsideDrawnItem ||
            systemFrames.contains { $0.contains(point) } ||
            drawnFramesOnDisplay.contains { $0.contains(point) }
    }
}
