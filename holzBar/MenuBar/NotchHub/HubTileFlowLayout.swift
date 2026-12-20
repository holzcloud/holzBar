//
//  HubTileFlowLayout.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// Lays tiles out in rows of equal columns, every tile at once.
///
/// A page of the Notch hub is measured at its natural height and the island grows to it, so the
/// grid must report the height of all its rows on the first pass. A lazy grid reports what it has
/// built plus an estimate for the rest, which makes the measured height only as good as the
/// estimate. This layout asks every tile for its height up front; the tiles are few (the Overview's
/// cards, a stash of at most 50 files), so nothing is gained by building them lazily.
///
/// A row is as tall as its tallest tile; a tile keeps its own height and sits at the top of its
/// row, at the left of its column.
struct HubTileFlowLayout: Layout {
    /// How the columns are chosen.
    enum Columns {
        /// This many columns of equal width that share the width.
        case fixed(Int)
        /// As many columns of this width as fit.
        case adaptive(itemWidth: Double)
    }

    var columns: Columns
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else {
            return .zero
        }
        let width = Self.usable(proposal.width) ?? idealWidth(of: subviews)
        let grid = metrics(width: width)
        let heights = rowHeights(of: subviews, grid: grid)
        let gaps = spacing * CGFloat(max(heights.count - 1, 0))
        return CGSize(width: width, height: heights.reduce(0, +) + gaps)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else {
            return
        }
        let grid = metrics(width: bounds.width)
        let heights = rowHeights(of: subviews, grid: grid)
        var y = bounds.minY
        for (row, rowHeight) in heights.enumerated() {
            for column in 0..<grid.count {
                let index = row * grid.count + column
                guard index < subviews.count else {
                    break
                }
                let tile = subviews[index]
                let height = tile.sizeThatFits(ProposedViewSize(width: grid.cell, height: nil)).height
                tile.place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (grid.cell + spacing), y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: grid.cell, height: height)
                )
            }
            y += rowHeight + spacing
        }
    }

    // MARK: Measuring

    /// The number of columns and the width of one.
    private func metrics(width: CGFloat) -> (count: Int, cell: CGFloat) {
        switch columns {
        case .fixed(let count):
            let count = max(count, 1)
            let gaps = spacing * CGFloat(count - 1)
            return (count, max((width - gaps) / CGFloat(count), 0))
        case .adaptive(let itemWidth):
            let count = NotchHubGeometry.adaptiveColumnCount(
                width: Double(width),
                itemWidth: itemWidth,
                spacing: Double(spacing)
            )
            return (count, CGFloat(itemWidth))
        }
    }

    /// The width that holds every tile in one row (adaptive), or the columns at the tiles' widest
    /// ideal width (fixed), for a parent that proposes no width.
    private func idealWidth(of subviews: Subviews) -> CGFloat {
        switch columns {
        case .fixed(let count):
            let count = max(count, 1)
            let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            return widest * CGFloat(count) + spacing * CGFloat(count - 1)
        case .adaptive(let itemWidth):
            return CGFloat(itemWidth) * CGFloat(subviews.count) + spacing * CGFloat(max(subviews.count - 1, 0))
        }
    }

    private func rowHeights(of subviews: Subviews, grid: (count: Int, cell: CGFloat)) -> [CGFloat] {
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: grid.cell, height: nil)).height }
        return stride(from: 0, to: heights.count, by: grid.count).map { start in
            heights[start..<min(start + grid.count, heights.count)].max() ?? 0
        }
    }

    /// A proposed width that is a finite number, else `nil`.
    private static func usable(_ width: CGFloat?) -> CGFloat? {
        guard let width, width.isFinite else {
            return nil
        }
        return max(width, 0)
    }
}
