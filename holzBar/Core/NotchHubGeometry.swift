//
//  NotchHubGeometry.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The pure layout of the Notch hub, in plain `Double` points inside one display.
///
/// The origin is the top-left corner of the display and y grows downward; the panel converts
/// the result to AppKit's bottom-left origin with ``flipped(_:displayHeight:)``. The numbers
/// are the design's (``DesignTokens/Island``). It holds:
///
/// - the open island (``island(display:contentHeight:width:buttonSize:)``): one black shape up to
///   640 points wide with concave top corners and rounded bottom corners, never narrower than the
///   notch, a context line below the notch, one module's content and a row of module buttons,
///   and the height of that content (``contentHeight(measured:overviewTileCount:limit:)``): a page
///   is as tall as its content, down to the bottom of the screen's usable area
///   (``contentLimit(display:buttonSize:)``);
/// - the seed (``seed(display:)``), the shape every opening starts from;
/// - the panel's frame while the island moves (``transitionFrame(from:to:displayWidth:)``);
/// - the live state (``live(display:room:)``): while the hub is closed and something is live, the
///   same shape is the notch widened at menu bar height, only over the free menu bar
///   (``liveRoom(display:leftContentEnd:rightContentStart:)``).
///
/// The notch itself is never hard-coded: it comes from the system's safe-area values
/// (``notch(displayWidth:leftAreaWidth:rightAreaWidth:height:)``), and a value that makes no
/// sense counts as no notch, so the hub hangs from the top centre.
nonisolated enum NotchHubGeometry {
    // MARK: Constants

    /// The space kept to the notch's left and right edges.
    static let clearance: Double = 8
    /// The space kept to the display's left and right edges, and between the open island and the
    /// top of a Dock at the bottom of the screen.
    static let screenMargin: Double = 12
    /// The space kept between the open island and the bottom edge of the display where no Dock
    /// takes room there (hidden, on a side, or none). A Dock that hides slides in over the bottom
    /// edge when the pointer reaches it; the margin leaves the pointer room to go there without
    /// crossing the island. How tall that Dock would be is not known, so the island may still be
    /// covered while the Dock is shown.
    static let bottomEdgeMargin: Double = 24
    /// The width of the hover zone on a display without a notch.
    static let hoverZoneWidth: Double = 200
    /// The height of the hover zone on a display without a notch: the top edge of the screen.
    static let hoverZoneHeight: Double = 3
    /// The height of the top row where the display reports no usable menu bar height.
    static let fallbackMenuBarHeight: Double = 24
    /// The width of the span the hub hangs below on a display without a notch in the mode below
    /// the notch: the width of a typical notch, so that the hub's width rules, which take the
    /// notch's width into account, give the same shape on every Mac.
    static let belowMenuBarSpanWidth: Double = 186

    // MARK: Values

    /// Where the hub opens on a display. The raw values are stored, so a new case goes at the end.
    nonisolated enum Placement: Int, CaseIterable, Sendable {
        /// The Notch hub: it grows from the notch, or from the top edge on a display without one.
        case atNotch = 0
        /// The hub hangs below the notch, or centred below the menu bar on a display without one.
        case belowNotch = 1
    }

    /// A rectangle in the display's coordinates, origin at the top-left.
    nonisolated struct Rect: Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double

        var minX: Double { x }
        var maxX: Double { x + width }
        var minY: Double { y }
        var maxY: Double { y + height }

        /// Whether the interiors overlap: rectangles that only touch do not intersect.
        func intersects(_ other: Rect) -> Bool {
            minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
        }

        /// Whether the point is inside, edges included on all four sides: the pointer can sit
        /// on the top edge of the display.
        func contains(x pointX: Double, y pointY: Double) -> Bool {
            pointX >= minX && pointX <= maxX && pointY >= minY && pointY <= maxY
        }
    }

    /// The span the notch covers and its height.
    nonisolated struct Notch: Equatable, Sendable {
        var minX: Double
        var maxX: Double
        var height: Double
    }

    /// What the layout needs to know about a display.
    nonisolated struct Display: Equatable, Sendable {
        var width: Double
        var height: Double
        /// The height of the menu bar; the top row is at least as tall as the notch.
        var menuBarHeight: Double
        var notch: Notch?
        /// Apple's Dynamic Island on this display, drawn above everything holzBar can draw. When it
        /// is set and valid, ``notch`` is not used: the hub lies below the island.
        var island: Notch?
        /// Whether the hover zone of a detached layout is the strip at the top edge instead of the
        /// obstacle's rectangle. Set only for the obstacle holzBar places itself where the display
        /// has no notch, whose rectangle lies over the menu bar's items.
        var hoverIsStrip = false
        /// How much of the display's bottom edge a Dock takes, in points (the usable area's
        /// distance from the bottom). The open island ends ``screenMargin`` above it; with none,
        /// ``bottomEdgeMargin`` above the edge. A value that is not a finite non-negative number
        /// counts as 0.
        var bottomInset: Double = 0
    }

    /// The rectangles of the open island, relative to the display.
    nonisolated struct IslandLayout: Equatable, Sendable {
        /// The whole shape, flares included, which is also the panel's frame at rest.
        var shape: Rect
        /// The notch's rectangle, if the display has one. Nothing is placed in it.
        var notch: Rect?
        var topRowHeight: Double
        var contextRow: Rect
        var content: Rect
        var moduleRow: Rect
        /// Where the pointer rests to open the hub.
        var hoverZone: Rect
        /// Whether the shape is detached from the top edge: it lies below Apple's Dynamic Island
        /// instead of growing from the notch, so its top corners are convex.
        var isDetached = false
    }

    /// The live state: the notch widened at menu bar height.
    nonisolated struct LiveLayout: Equatable, Sendable {
        /// The whole shape, flares included, which is also the panel's frame.
        var shape: Rect
        /// The area left of the notch where the live symbol goes; it ends ``clearance`` before the
        /// notch (half of it from the centre without a notch).
        var leading: Rect
        /// The area right of the notch where the live value goes.
        var trailing: Rect
        /// Where the pointer rests to open the hub from the live state: the shape itself.
        var hoverZone: Rect
        /// Whether the shape lies below Apple's Dynamic Island instead of at the top edge.
        var isDetached = false
    }

    /// How much of the menu bar beside the notch is free, in points, measured from the notch's
    /// edge (the display's centre without a notch) outward on each side: the space the live
    /// state may widen into without covering anything.
    nonisolated struct LiveRoom: Equatable, Sendable {
        var left: Double
        var right: Double

        /// Nothing limits either side but the maximum width and the display's margins: the
        /// answer where holzBar does not know what the menu bar holds.
        static let unlimited = LiveRoom(left: .infinity, right: .infinity)
    }

    // MARK: Layout

    /// The free room beside the notch from where the menu bar's content is, or `nil` for a side
    /// that holds nothing.
    ///
    /// `leftContentEnd` is where the application menu ends and `rightContentStart` where the run
    /// of status items starts, both in x from the display's left edge. Each side's room runs from
    /// the notch's edge (the display's centre without a notch) to that content, less
    /// ``DesignTokens/Island/liveContentGap``; a content that reaches the notch, or lies beyond
    /// it, leaves none. A position that is not a number counts as covering its side (no room),
    /// and a display that makes no sense has no room at all. On a display with Apple's Dynamic
    /// Island the live state lies below the menu bar, where nothing is drawn, so the room is
    /// unlimited.
    static func liveRoom(display: Display, leftContentEnd: Double?, rightContentStart: Double?) -> LiveRoom {
        guard display.width.isFinite, display.width > 0 else {
            return LiveRoom(left: 0, right: 0)
        }
        guard detachedIsland(of: display) == nil else {
            return .unlimited
        }
        let notch = validated(display.notch, in: display.width)
        let axisLeft = notch?.minX ?? display.width / 2
        let axisRight = notch?.maxX ?? display.width / 2
        let gap = DesignTokens.Island.liveContentGap
        let left: Double
        if let leftContentEnd {
            left = leftContentEnd.isFinite ? max(axisLeft - (leftContentEnd + gap), 0) : 0
        } else {
            left = .infinity
        }
        let right: Double
        if let rightContentStart {
            right = rightContentStart.isFinite ? max((rightContentStart - gap) - axisRight, 0) : 0
        } else {
            right = .infinity
        }
        return LiveRoom(left: left, right: right)
    }

    /// The live state on a display, or `nil` when the display has no usable size or no side has
    /// room for it.
    ///
    /// The shape starts at the top edge and is exactly the top row high, so it never grows
    /// downward and never covers more of the menu bar than the notch's own row. It grows only
    /// over the free menu bar: on each side its black part
    /// reaches at most ``DesignTokens/Island/liveSideWidth`` beyond the notch (the display's
    /// centre without a notch) and at most as far as `room` allows, and the bounds add
    /// ``DesignTokens/Island/liveTopRadius`` for the concave flare, which must lie inside the room
    /// as well. A side is also kept ``screenMargin`` from the display's edge. A side whose black
    /// part would be narrower than ``DesignTokens/Island/liveMinimumSideWidth`` does not widen at
    /// all: its edge is the notch's edge, it has no flare and its area is empty. The sides are
    /// decided separately, so the shape need not be symmetric; when neither widens there is no
    /// live state and the result is `nil`. The leading area ends ``clearance`` before the notch and
    /// the trailing area starts ``clearance`` after it (half of it from the centre without a
    /// notch). The notch is judged as the island's layout judges it.
    ///
    /// On a display with Apple's Dynamic Island the shape is the one of a display
    /// without a notch, centred on the island's axis, ``DesignTokens/Island/islandGap`` below the
    /// island, and `room` is ignored: nothing of the menu bar lies below the island. Its
    /// ``LiveLayout/isDetached`` is `true`.
    ///
    /// - Parameter room: The free menu bar on each side. A room that is not a number counts as
    ///   none; the default is no limit but the maximum and the margins.
    static func live(display: Display, room: LiveRoom = .unlimited) -> LiveLayout? {
        guard
            display.width.isFinite, display.width > 0,
            display.height.isFinite, display.height > 0
        else {
            return nil
        }
        let capped = display.width - 2 * screenMargin
        guard capped >= 1 else {
            return nil
        }
        let detached = detachedIsland(of: display)
        let notch = detached == nil ? validated(display.notch, in: display.width) : nil
        let topRowHeight = resolvedTopRowHeight(of: display, notch: notch)
        let offset = detached?.offset ?? 0
        let usableRoom = detached == nil ? room : .unlimited

        let radius = DesignTokens.Island.liveTopRadius
        let axisLeft = notch?.minX ?? detached?.axis ?? display.width / 2
        let axisRight = notch?.maxX ?? detached?.axis ?? display.width / 2
        let leftBlack = blackWidth(room: usableRoom.left, limit: axisLeft - screenMargin)
        let rightBlack = blackWidth(room: usableRoom.right, limit: display.width - screenMargin - axisRight)
        guard leftBlack > 0 || rightBlack > 0 else {
            return nil
        }
        let shapeMinX = axisLeft - (leftBlack > 0 ? leftBlack + radius : 0)
        let shapeMaxX = axisRight + (rightBlack > 0 ? rightBlack + radius : 0)
        let shape = Rect(x: shapeMinX, y: offset, width: shapeMaxX - shapeMinX, height: topRowHeight)

        let blackMinX = shape.minX + radius
        let blackMaxX = shape.maxX - radius
        let leadingEnd = notch.map { $0.minX - clearance } ?? axisLeft - clearance / 2
        let trailingStart = notch.map { $0.maxX + clearance } ?? axisRight + clearance / 2
        let leadingX = min(blackMinX, leadingEnd)
        let trailingEnd = max(blackMaxX, trailingStart)
        return LiveLayout(
            shape: shape,
            leading: Rect(x: leadingX, y: offset, width: max(leadingEnd - leadingX, 0), height: topRowHeight),
            trailing: Rect(x: trailingStart, y: offset, width: max(trailingEnd - trailingStart, 0), height: topRowHeight),
            hoverZone: shape,
            isDetached: detached != nil
        )
    }

    /// The pill an alert is drawn in when the menu bar beside the notch has no free span on either
    /// side, so ``live(display:room:)`` has no shape, or `nil` when the display has no
    /// usable size, the value's width is not finite or is negative, or the display is too
    /// narrow for it.
    ///
    /// The pill hangs detached below the top row, its top edge ``DesignTokens/Island/islandGap``
    /// below the notch (below the menu bar without a notch), so it covers no menu bar item; its top
    /// corners are convex (``LiveLayout/isDetached``). It is centred on the notch's axis (the
    /// display's centre without a notch) and kept ``screenMargin`` from the display's edges. It is
    /// as high as the top row. Its width is the symbol's area
    /// (``DesignTokens/Island/liveMinimumSideWidth``), ``DesignTokens/Alert/detachedValueGap``, the
    /// value's width and an end inset of ``DesignTokens/Island/liveBottomRadius``, held between
    /// ``DesignTokens/Alert/detachedMinimumWidth`` and ``DesignTokens/Alert/detachedMaximumWidth``.
    /// The symbol's area is `leading` and the value's `trailing`; the hover zone is the shape.
    ///
    /// Only an alert uses it: an alert must not vanish silently, and the live state of any other
    /// activity never covers a menu bar item and so is not drawn on a crowded bar. A display with
    /// Apple's Dynamic Island returns what ``live(display:room:)`` returns there, which is already
    /// detached and never crowded.
    ///
    /// - Parameter valueWidth: The measured width of the short value, in points.
    static func detachedAlert(display: Display, valueWidth: Double) -> LiveLayout? {
        guard
            display.width.isFinite, display.width > 0,
            display.height.isFinite, display.height > 0,
            valueWidth.isFinite, valueWidth >= 0
        else {
            return nil
        }
        if detachedIsland(of: display) != nil {
            return live(display: display)
        }
        let capped = display.width - 2 * screenMargin
        guard capped >= 1 else {
            return nil
        }
        let notch = validated(display.notch, in: display.width)
        let topRowHeight = resolvedTopRowHeight(of: display, notch: notch)
        let symbolWidth = DesignTokens.Island.liveMinimumSideWidth
        let gap = DesignTokens.Alert.detachedValueGap
        let endInset = DesignTokens.Island.liveBottomRadius
        let wanted = symbolWidth + gap + valueWidth + endInset
        let width = min(
            max(wanted, DesignTokens.Alert.detachedMinimumWidth),
            DesignTokens.Alert.detachedMaximumWidth,
            capped
        )
        let axis = notch.map { ($0.minX + $0.maxX) / 2 } ?? display.width / 2
        let minX = min(max(axis - width / 2, screenMargin), display.width - screenMargin - width)
        let top = topRowHeight + DesignTokens.Island.islandGap
        let shape = Rect(x: minX, y: top, width: width, height: topRowHeight)
        let leading = Rect(x: shape.x, y: top, width: min(symbolWidth, width), height: topRowHeight)
        let trailingStart = leading.maxX + gap
        let trailingEnd = shape.maxX - endInset
        return LiveLayout(
            shape: shape,
            leading: leading,
            trailing: Rect(x: trailingStart, y: top, width: max(trailingEnd - trailingStart, 0), height: topRowHeight),
            hoverZone: shape,
            isDetached: true
        )
    }

    /// The open island on a display, or `nil` when the display has no usable size or the content
    /// height is not a number or negative.
    ///
    /// The shape is centred on the notch (on the display without one) and starts at the top. Its
    /// width is `width`, grown to the notch plus the two concave flares and capped at
    /// ``DesignTokens/Island/maximumWidth`` and the display's margins; a width that is not a number
    /// counts as ``DesignTokens/Island/baseWidth``. From the top: the top row (the notch's height,
    /// or the menu bar's where that is taller), the gap, the context line's row, the content, the
    /// gap, the module row of `buttonSize` and the space to the bottom edge. The rows lie inside
    /// the black body, which keeps the flare and the inner padding from the shape's sides. The
    /// notch is judged as the layout of the glass hub judged it: one that is not finite, not
    /// inside the display or without a height counts as none.
    ///
    /// On a display with Apple's Dynamic Island the hub never covers the island,
    /// which macOS draws above every level a window of holzBar can use. The layout is then the one
    /// of a display without a notch, centred on the island's axis and moved down so that the
    /// shape's top edge lies ``DesignTokens/Island/islandGap`` below the island; `notch` is `nil`,
    /// the hover zone is the island's own rectangle and ``IslandLayout/isDetached`` is `true`. An
    /// island that is not finite, not inside the display or without a height counts as none.
    static func island(
        display: Display,
        contentHeight: Double,
        width: Double,
        buttonSize: Double = DesignTokens.Island.buttonSizes[0]
    ) -> IslandLayout? {
        guard
            display.width.isFinite, display.width > 0,
            display.height.isFinite, display.height > 0,
            contentHeight.isFinite, contentHeight >= 0,
            buttonSize.isFinite, buttonSize >= 0
        else {
            return nil
        }
        let capped = min(DesignTokens.Island.maximumWidth, display.width - 2 * screenMargin)
        guard capped >= 1 else {
            return nil
        }
        let detached = detachedIsland(of: display)
        let notch = detached == nil ? validated(display.notch, in: display.width) : nil
        let topRowHeight = resolvedTopRowHeight(of: display, notch: notch)
        let offset = detached?.offset ?? 0

        let requested = width.isNaN ? DesignTokens.Island.baseWidth : width
        let narrowest = (notch.map { $0.maxX - $0.minX } ?? 0) + 2 * DesignTokens.Island.openTopRadius
        let shapeWidth = min(max(requested, narrowest), capped)

        let centre = notch.map { ($0.minX + $0.maxX) / 2 } ?? detached?.axis ?? display.width / 2
        let upperBound = display.width - screenMargin - shapeWidth
        let shapeX = min(max(centre - shapeWidth / 2, screenMargin), max(upperBound, screenMargin))

        let inset = DesignTokens.Island.openTopRadius + DesignTokens.Island.sidePadding
        let bodyX = shapeX + inset
        let bodyWidth = max(shapeWidth - 2 * inset, 0)
        let contextRow = Rect(
            x: bodyX,
            y: offset + topRowHeight + DesignTokens.Island.contextGap,
            width: bodyWidth,
            height: DesignTokens.Island.contextRowHeight
        )
        let content = Rect(x: bodyX, y: contextRow.maxY, width: bodyWidth, height: contentHeight)
        let moduleRow = Rect(
            x: bodyX,
            y: content.maxY + DesignTokens.Island.rowGap,
            width: bodyWidth,
            height: buttonSize
        )
        let shape = Rect(
            x: shapeX,
            y: offset,
            width: shapeWidth,
            height: moduleRow.maxY + DesignTokens.Island.rowBottom - offset
        )
        let notchRect = notch.map { Rect(x: $0.minX, y: 0, width: $0.maxX - $0.minX, height: $0.height) }
        let strip = Rect(
            x: centre - hoverZoneWidth / 2,
            y: 0,
            width: hoverZoneWidth,
            height: hoverZoneHeight
        )
        let hoverZone = detached.map { display.hoverIsStrip ? strip : $0.rect } ?? notchRect ?? strip
        return IslandLayout(
            shape: shape,
            notch: notchRect,
            topRowHeight: topRowHeight,
            contextRow: contextRow,
            content: content,
            moduleRow: moduleRow,
            hoverZone: hoverZone,
            isDetached: detached != nil
        )
    }

    /// The largest content height whose open island still ends above the usable bottom of the
    /// display: ``screenMargin`` above the top of a visible Dock at the bottom, or
    /// ``bottomEdgeMargin`` above the bottom edge where no Dock takes room there. It is never
    /// below ``DesignTokens/Island/contentHeight``: on a display so short that the margin cannot
    /// be kept, the standard height wins over the margin. The chrome around the content comes from
    /// ``island(display:contentHeight:width:buttonSize:)`` itself, so the notch, the menu bar and
    /// Apple's Dynamic Island keep their rules in one place. A display without a usable size
    /// gives the standard height.
    static func contentLimit(
        display: Display,
        buttonSize: Double = DesignTokens.Island.buttonSizes[0]
    ) -> Double {
        let standard = DesignTokens.Island.contentHeight
        guard let bare = island(
            display: display,
            contentHeight: 0,
            width: DesignTokens.Island.baseWidth,
            buttonSize: buttonSize
        ) else {
            return standard
        }
        let inset = display.bottomInset.isFinite ? max(display.bottomInset, 0) : 0
        let usableBottom = display.height - inset - (inset > 0 ? screenMargin : bottomEdgeMargin)
        return max(usableBottom - bare.shape.maxY, standard)
    }

    /// The most height the pinned footer of a page may take: half of the content limit, so that a
    /// long footer never pushes the page out of its own island. A limit that is not a number
    /// gives 0.
    static func pinnedFooterLimit(contentLimit: Double) -> Double {
        contentLimit.isFinite ? max(contentLimit, 0) / 2 : 0
    }

    /// The least height of a page's scrolling part: the standard height less what the pinned
    /// footer takes, so that page and footer together are never shorter than the standard height.
    /// A footer height that is not a number counts as none.
    static func pageContentFloor(footerHeight: Double) -> Double {
        let footer = footerHeight.isFinite ? max(footerHeight, 0) : 0
        return max(DesignTokens.Island.contentHeight - footer, 0)
    }

    /// Whether a page of the given height (scrolling part and footer) is taller than the content
    /// limit, so that it has to scroll. A height or a limit that is not a number never scrolls.
    static func pageOverflows(_ height: Double, limit: Double) -> Bool {
        guard height.isFinite, limit.isFinite else {
            return false
        }
        return height > limit
    }

    /// The height to record for a tab's page, or `nil` when the record stays as it is: the
    /// measurement is not a usable height (``measuredHeight(_:)``) or rounds to the height held.
    static func recordedPageHeight(current: Double?, measured: Double) -> Double? {
        guard let rounded = measuredHeight(measured), rounded != current else {
            return nil
        }
        return rounded
    }

    /// How many columns of `itemWidth` fit in `width` with `spacing` between them: at least one,
    /// also where the width is too small or makes no sense.
    static func adaptiveColumnCount(width: Double, itemWidth: Double, spacing: Double) -> Int {
        guard width.isFinite, itemWidth.isFinite, itemWidth > 0 else {
            return 1
        }
        let gap = spacing.isFinite ? max(spacing, 0) : 0
        let count = ((width + gap) / (itemWidth + gap)).rounded(.down)
        return count.isFinite ? max(Int(min(count, 10_000)), 1) : 1
    }

    /// A measured page height rounded up to whole points, so that the content area is never a
    /// fraction shorter than the page; `nil` when it is not finite or negative.
    static func measuredHeight(_ raw: Double) -> Double? {
        guard raw.isFinite, raw >= 0 else {
            return nil
        }
        return raw.rounded(.up)
    }

    /// The height of the island's content area. A usable `measured` page height (see
    /// ``measuredHeight(_:)``) wins. Without one, the estimate used before a page has been
    /// measured: a module (`overviewTileCount` is `nil`) and an Overview without cards take the
    /// standard height, and an Overview with cards is as high as its rows of cards
    /// (``DesignTokens/Hub/columns`` to a row). The result is at least the standard height and at
    /// most `limit`; a limit that is not a number or below the standard height counts as the
    /// standard height, and `.infinity` means no cap.
    static func contentHeight(measured: Double?, overviewTileCount: Int?, limit: Double) -> Double {
        let smallest = DesignTokens.Island.contentHeight
        let largest = limit.isNaN ? smallest : max(limit, smallest)
        if let measured, let height = measuredHeight(measured) {
            return min(max(height, smallest), largest)
        }
        guard let overviewTileCount, overviewTileCount > 0 else {
            return smallest
        }
        let columns = max(DesignTokens.Hub.columns, 1)
        let rows = Double((overviewTileCount + columns - 1) / columns)
        let needed = rows * DesignTokens.Island.overviewRowHeight + (rows - 1) * DesignTokens.Island.overviewRowGap
        return min(max(needed, smallest), largest)
    }

    /// The shape every opening starts from: the notch's rectangle, or, on a display without a
    /// notch, a flat strip as wide as the hover zone at the top centre. `nil` when the display has
    /// no usable size. On a display with Apple's Dynamic Island it is that strip,
    /// centred on the island's axis, ``DesignTokens/Island/islandGap`` below the island.
    static func seed(display: Display) -> Rect? {
        guard
            display.width.isFinite, display.width > 0,
            display.height.isFinite, display.height > 0
        else {
            return nil
        }
        if let detached = detachedIsland(of: display) {
            return Rect(x: detached.axis - hoverZoneWidth / 2, y: detached.offset, width: hoverZoneWidth, height: 0)
        }
        if let notch = validated(display.notch, in: display.width) {
            return Rect(x: notch.minX, y: 0, width: notch.maxX - notch.minX, height: notch.height)
        }
        return Rect(x: (display.width - hoverZoneWidth) / 2, y: 0, width: hoverZoneWidth, height: 0)
    }

    /// The notch from the widths of the unobscured areas beside it, as
    /// `NSScreen.auxiliaryTopLeftArea` and `auxiliaryTopRightArea` report them, or `nil` for a
    /// display without one.
    static func notch(
        displayWidth: Double,
        leftAreaWidth: Double?,
        rightAreaWidth: Double?,
        height: Double
    ) -> Notch? {
        guard let leftAreaWidth, let rightAreaWidth else {
            return nil
        }
        return validated(Notch(minX: leftAreaWidth, maxX: displayWidth - rightAreaWidth, height: height), in: displayWidth)
    }

    /// The panel's frame while the island animates from one shape to another: both shapes and
    /// ``DesignTokens/Island/transitionMargin`` more on the left, the right and the bottom, so
    /// that a spring's overshoot is never clipped. It never reaches above the top of the display
    /// or beyond its sides. At rest the panel is exactly the shape and this is not used.
    static func transitionFrame(from: Rect, to: Rect, displayWidth: Double) -> Rect {
        let margin = DesignTokens.Island.transitionMargin
        var minX = min(from.minX, to.minX) - margin
        var maxX = max(from.maxX, to.maxX) + margin
        if displayWidth.isFinite {
            minX = max(minX, 0)
            maxX = min(maxX, displayWidth)
        }
        let minY = max(min(from.minY, to.minY), 0)
        let maxY = max(from.maxY, to.maxY) + margin
        return Rect(x: minX, y: minY, width: max(maxX - minX, 0), height: max(maxY - minY, 0))
    }

    /// The same rectangle in AppKit's coordinates, whose origin is the bottom-left corner of the
    /// display. Only y changes.
    static func flipped(_ rect: Rect, displayHeight: Double) -> Rect {
        Rect(x: rect.x, y: displayHeight - rect.y - rect.height, width: rect.width, height: rect.height)
    }

    // MARK: Helpers

    /// How far the live state's black part reaches beyond the notch on one side: at most
    /// ``DesignTokens/Island/liveSideWidth``, within the free `room` and the `limit` that keeps the
    /// display's margin (the flare lies inside both), or 0 when that is narrower than
    /// ``DesignTokens/Island/liveMinimumSideWidth``.
    private static func blackWidth(room: Double, limit: Double) -> Double {
        let free = room.isNaN ? 0 : room
        let available = min(free, limit) - DesignTokens.Island.liveTopRadius
        let width = min(DesignTokens.Island.liveSideWidth, available)
        return width >= DesignTokens.Island.liveMinimumSideWidth ? width : 0
    }

    /// The notch if it is finite, has a height and lies inside the display; otherwise `nil`.
    private static func validated(_ notch: Notch?, in displayWidth: Double) -> Notch? {
        guard
            let notch,
            notch.minX.isFinite, notch.maxX.isFinite, notch.height.isFinite,
            notch.minX >= 0, notch.minX < notch.maxX, notch.maxX <= displayWidth,
            notch.height > 0
        else {
            return nil
        }
        return notch
    }

    /// The display as the hub is laid out on it in the given placement. At the notch it is `base`.
    /// Below the notch a display with a notch has the notch handed over as the obstacle the hub
    /// hangs below, the way it hangs below Apple's Dynamic Island, and a display without a cutout
    /// gets an obstacle of ``belowMenuBarSpanWidth`` as high as the menu bar, centred, whose hover
    /// zone is the strip at the top edge (``Display/hoverIsStrip``). A display with Apple's Dynamic
    /// Island, and one whose width makes no sense, stay as they are. One display and one placement
    /// give one layout, so the Notch hub and the hub below the notch never show together.
    static func display(for placement: Placement, base: Display) -> Display {
        guard placement == .belowNotch, base.width.isFinite, base.width > 0 else {
            return base
        }
        guard detachedIsland(of: base) == nil else {
            return base
        }
        var result = base
        if let notch = validated(base.notch, in: base.width) {
            result.notch = nil
            result.island = notch
            result.hoverIsStrip = false
            return result
        }
        let span = min(belowMenuBarSpanWidth, base.width)
        result.island = Notch(
            minX: (base.width - span) / 2,
            maxX: (base.width + span) / 2,
            height: resolvedTopRowHeight(of: base, notch: nil)
        )
        result.hoverIsStrip = true
        return result
    }

    /// Whether the display's layouts are detached: it has a Dynamic Island that is valid, the
    /// judgement every layout makes (``IslandLayout/isDetached``, ``LiveLayout/isDetached``), so a
    /// caller that has no layout at hand draws the same top as the layouts do.
    static func hasDetachedIsland(display: Display) -> Bool {
        detachedIsland(of: display) != nil
    }

    /// Apple's Dynamic Island on the display, if it is valid (as ``validated(_:in:)`` judges a
    /// notch): its rectangle, its axis, and how far below the top edge a detached layout starts,
    /// the island's height plus ``DesignTokens/Island/islandGap``.
    private static func detachedIsland(of display: Display) -> (rect: Rect, axis: Double, offset: Double)? {
        guard let island = validated(display.island, in: display.width) else {
            return nil
        }
        return (
            rect: Rect(x: island.minX, y: 0, width: island.maxX - island.minX, height: island.height),
            axis: (island.minX + island.maxX) / 2,
            offset: island.height + DesignTokens.Island.islandGap
        )
    }

    /// The height of the top row: the menu bar, or the notch if that is taller. A menu bar height
    /// that makes no sense falls back to ``fallbackMenuBarHeight``.
    private static func resolvedTopRowHeight(of display: Display, notch: Notch?) -> Double {
        let menuBarHeight = display.menuBarHeight.isFinite && display.menuBarHeight > 0
            ? display.menuBarHeight
            : fallbackMenuBarHeight
        return max(menuBarHeight, notch?.height ?? 0)
    }
}
