// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("NotchHubGeometry")
struct NotchHubGeometryTests {
    typealias Geometry = NotchHubGeometry

    // The fixtures are representative values chosen to differ from one another, not
    // measurements of real Macs: the layout never hard-codes a notch.
    private let notchedA = Geometry.Display(
        width: 1512, height: 982, menuBarHeight: 32,
        notch: Geometry.Notch(minX: 663, maxX: 849, height: 32)
    )
    private let notchedB = Geometry.Display(
        width: 1728, height: 1117, menuBarHeight: 32,
        notch: Geometry.Notch(minX: 770, maxX: 958, height: 32)
    )
    private let notchedC = Geometry.Display(
        width: 1470, height: 956, menuBarHeight: 37,
        notch: Geometry.Notch(minX: 642, maxX: 828, height: 37)
    )
    private let notchless = Geometry.Display(width: 2560, height: 1440, menuBarHeight: 24, notch: nil)
    @Test("A menu bar height that makes no sense falls back to a usable top row")
    func menuBarHeightFallback() throws {
        let display = Geometry.Display(width: 1512, height: 982, menuBarHeight: .nan, notch: nil)
        #expect(try island(display).topRowHeight == Geometry.fallbackMenuBarHeight)
        let negative = Geometry.Display(width: 1512, height: 982, menuBarHeight: -3, notch: nil)
        #expect(try island(negative).topRowHeight == Geometry.fallbackMenuBarHeight)
    }

    @Test("The notch comes from the widths of the areas beside it, and only when both are known")
    func notchFromAreaWidths() {
        let notch = Geometry.notch(displayWidth: 1512, leftAreaWidth: 663, rightAreaWidth: 663, height: 32)
        #expect(notch == Geometry.Notch(minX: 663, maxX: 849, height: 32))
        #expect(Geometry.notch(displayWidth: 1512, leftAreaWidth: nil, rightAreaWidth: 663, height: 32) == nil)
        #expect(Geometry.notch(displayWidth: 1512, leftAreaWidth: 663, rightAreaWidth: nil, height: 32) == nil)
        #expect(Geometry.notch(displayWidth: 1512, leftAreaWidth: 900, rightAreaWidth: 900, height: 32) == nil)
        #expect(Geometry.notch(displayWidth: 1512, leftAreaWidth: 663, rightAreaWidth: 663, height: 0) == nil)
    }

    @Test("The flip to AppKit coordinates maps y to the display height minus y minus height")
    func flipToAppKit() {
        let rect = Geometry.Rect(x: 436, y: 10, width: 640, height: 180)
        let flipped = Geometry.flipped(rect, displayHeight: 982)
        #expect(flipped == Geometry.Rect(x: 436, y: 792, width: 640, height: 180))
        #expect(Geometry.flipped(flipped, displayHeight: 982) == rect)
    }

    @Test("A rectangle contains its edges, and touching rectangles do not intersect")
    func rectangleRules() {
        let rect = Geometry.Rect(x: 10, y: 0, width: 20, height: 5)
        #expect(rect.contains(x: 10, y: 0))
        #expect(rect.contains(x: 30, y: 5))
        #expect(!rect.contains(x: 9.9, y: 0))
        #expect(!rect.contains(x: 20, y: 5.1))
        let touching = Geometry.Rect(x: 30, y: 0, width: 5, height: 5)
        #expect(!rect.intersects(touching))
        #expect(rect.intersects(Geometry.Rect(x: 29, y: 4, width: 5, height: 5)))
    }

    @Test("The constants equal the design's numbers")
    func constants() {
        #expect(Geometry.clearance == 8)
        #expect(Geometry.screenMargin == 12)
        #expect(Geometry.hoverZoneWidth == 200)
        #expect(Geometry.hoverZoneHeight == 3)
        #expect(Geometry.fallbackMenuBarHeight == 24)
    }

    // MARK: Island

    private func island(
        _ display: Geometry.Display,
        contentHeight: Double = DesignTokens.Island.contentHeight,
        width: Double = DesignTokens.Island.baseWidth,
        buttonSize: Double = 30
    ) throws -> Geometry.IslandLayout {
        try #require(
            Geometry.island(display: display, contentHeight: contentHeight, width: width, buttonSize: buttonSize)
        )
    }

    @Test("Island, notched fixture A: 560 by 226 at the top, centred on the notch, the hover zone is the notch")
    func islandNotchedFixtureA() throws {
        let result = try island(notchedA)
        #expect(result.shape == Geometry.Rect(x: 476, y: 0, width: 560, height: 226))
        #expect(result.shape.x + result.shape.width / 2 == 756)
        #expect(result.topRowHeight == 32)
        #expect(result.notch == Geometry.Rect(x: 663, y: 0, width: 186, height: 32))
        #expect(result.hoverZone == result.notch)
    }

    @Test("Island: the width grows to the notch plus the two flares, is capped at 640 and the margins, and NaN is 560")
    func islandWidthRules() throws {
        let tiny = try island(notchedA, width: 100)
        #expect(tiny.shape.width == 186 + 2 * 14)
        #expect(tiny.shape.x == 649)
        #expect(try island(notchedA, width: -5).shape.width == 214)
        #expect(try island(notchedA, width: 900).shape.width == 640)
        #expect(try island(notchedA, width: .infinity).shape.width == 640)
        #expect(try island(notchedA, width: .nan).shape.width == 560)
        // A narrow display keeps 12 points to both edges.
        let narrow = Geometry.Display(
            width: 440, height: 800, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 127, maxX: 313, height: 32)
        )
        let clamped = try island(narrow, width: 640)
        #expect(clamped.shape.width == 416)
        #expect(clamped.shape.x == 12)
        // A notch near an edge moves the island into the display.
        let edge = Geometry.Display(
            width: 900, height: 600, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 20, maxX: 120, height: 32)
        )
        let moved = try island(edge)
        #expect(moved.shape.x == 12)
        #expect(moved.shape.maxX <= 900 - 12)
    }

    @Test("Island: the context row, the content and the module row stack inside the black body")
    func islandRowsInsideTheBody() throws {
        for display in [notchedA, notchedB, notchedC, notchless] {
            let result = try island(display)
            let inset = DesignTokens.Island.openTopRadius + DesignTokens.Island.sidePadding
            let bodyX = result.shape.x + inset
            let bodyWidth = result.shape.width - 2 * inset
            #expect(result.contextRow.y == result.topRowHeight + 8)
            #expect(result.contextRow.height == 22)
            #expect(result.content.y == result.contextRow.maxY)
            #expect(result.content.height == 110)
            #expect(result.moduleRow.height == 30)
            #expect(result.moduleRow.maxY == result.shape.maxY - 12)
            #expect(result.moduleRow.minY == result.content.maxY + 12)
            for row in [result.contextRow, result.content, result.moduleRow] {
                #expect(row.x == bodyX)
                #expect(row.width == bodyWidth)
            }
            if let notch = result.notch {
                #expect(!result.contextRow.intersects(notch))
            }
        }
    }

    @Test("Island, a display without a notch: centred on the display, the top row is the menu bar, a thin hover zone")
    func islandNotchless() throws {
        let result = try island(notchless)
        #expect(result.shape == Geometry.Rect(x: 1000, y: 0, width: 560, height: 24 + 8 + 22 + 110 + 12 + 30 + 12))
        #expect(result.notch == nil)
        #expect(result.topRowHeight == 24)
        #expect(result.hoverZone == Geometry.Rect(x: 1180, y: 0, width: 200, height: 3))
    }

    @Test("Island: the height follows the content's height and the module row's button size")
    func islandHeightFollowsTheContent() throws {
        #expect(try island(notchedA, contentHeight: 190).shape.height == 306)
        #expect(try island(notchedA, buttonSize: 26).shape.height == 222)
        let tall = Geometry.Display(
            width: 1512, height: 982, menuBarHeight: 30,
            notch: Geometry.Notch(minX: 663, maxX: 849, height: 38)
        )
        #expect(try island(tall).topRowHeight == 38)
        #expect(try island(tall).shape.height == 232)
    }

    @Test("Island: a malformed notch counts as none, and a display or a content height that makes no sense has no island")
    func islandMalformed() throws {
        let reference = try island(Geometry.Display(width: 1512, height: 982, menuBarHeight: 32, notch: nil))
        let malformed = [
            Geometry.Notch(minX: 300, maxX: 300, height: 32),
            Geometry.Notch(minX: 663, maxX: 2000, height: 32),
            Geometry.Notch(minX: 663, maxX: 849, height: 0),
            Geometry.Notch(minX: .nan, maxX: 849, height: 32),
        ]
        for notch in malformed {
            let display = Geometry.Display(width: 1512, height: 982, menuBarHeight: 32, notch: notch)
            #expect(try island(display) == reference)
        }
        let unusable = [
            Geometry.Display(width: 0, height: 982, menuBarHeight: 32, notch: nil),
            Geometry.Display(width: .nan, height: 982, menuBarHeight: 32, notch: nil),
            Geometry.Display(width: 1512, height: 0, menuBarHeight: 32, notch: nil),
            Geometry.Display(width: 1512, height: .infinity, menuBarHeight: 32, notch: nil),
            Geometry.Display(width: 20, height: 982, menuBarHeight: 32, notch: nil),
        ]
        for display in unusable {
            #expect(Geometry.island(display: display, contentHeight: 110, width: 560) == nil)
        }
        #expect(Geometry.island(display: notchedA, contentHeight: .nan, width: 560) == nil)
        #expect(Geometry.island(display: notchedA, contentHeight: -1, width: 560) == nil)
    }

    private func withInset(_ display: Geometry.Display, _ inset: Double) -> Geometry.Display {
        var result = display
        result.bottomInset = inset
        return result
    }

    @Test("The content limit is the room between the island's chrome and the usable bottom of the screen")
    func contentLimitValues() {
        #expect(Geometry.contentLimit(display: notchedA, buttonSize: 30) == 842)
        #expect(Geometry.contentLimit(display: withInset(notchedA, 70), buttonSize: 30) == 784)
        #expect(Geometry.contentLimit(display: notchedA, buttonSize: 26) == 846)
    }

    @Test("Without a Dock at the bottom the island keeps the larger margin to the bottom edge")
    func contentLimitMargins() {
        #expect(Geometry.bottomEdgeMargin > Geometry.screenMargin)
        let withDock = Geometry.contentLimit(display: withInset(notchedA, 1), buttonSize: 30)
        let without = Geometry.contentLimit(display: notchedA, buttonSize: 30)
        #expect(withDock - without == Geometry.bottomEdgeMargin - Geometry.screenMargin - 1)
    }

    @Test("The open island at the content limit ends the margin above the usable bottom of the screen")
    func contentLimitFillsTheScreen() throws {
        let displays = [notchedA, notchedC, notchless, islandDisplay]
        for display in displays {
            for inset in [0.0, 64] {
                for buttonSize in [30.0, 26] {
                    let shown = withInset(display, inset)
                    let limit = Geometry.contentLimit(display: shown, buttonSize: buttonSize)
                    let layout = try island(shown, contentHeight: limit, buttonSize: buttonSize)
                    let margin = inset > 0 ? Geometry.screenMargin : Geometry.bottomEdgeMargin
                    #expect(layout.shape.maxY == shown.height - inset - margin)
                }
            }
        }
    }

    @Test("The content limit never goes below the standard height and ignores a bottom inset that makes no sense")
    func contentLimitFloor() {
        let short = Geometry.Display(width: 1512, height: 200, menuBarHeight: 32, notch: nil)
        #expect(Geometry.contentLimit(display: short) == 110)
        let unusable = Geometry.Display(width: 0, height: .nan, menuBarHeight: 32, notch: nil)
        #expect(Geometry.contentLimit(display: unusable) == 110)
        let plain = Geometry.contentLimit(display: notchedA)
        #expect(Geometry.contentLimit(display: withInset(notchedA, .nan)) == plain)
        #expect(Geometry.contentLimit(display: withInset(notchedA, .infinity)) == plain)
        #expect(Geometry.contentLimit(display: withInset(notchedA, -40)) == plain)
    }

    @Test("The floor wins over the margin where the display is too short to keep it")
    func contentLimitFloorWinsOverMargin() throws {
        let short = Geometry.Display(width: 1512, height: 200, menuBarHeight: 32, notch: nil)
        let limit = Geometry.contentLimit(display: short)
        #expect(limit == DesignTokens.Island.contentHeight)
        let layout = try island(short, contentHeight: limit, buttonSize: DesignTokens.Island.buttonSizes[0])
        #expect(layout.shape.maxY > short.height - Geometry.bottomEdgeMargin)
    }

    @Test("A placement keeps the Dock's bottom inset of the display")
    func placementKeepsBottomInset() {
        for base in [notchedA, notchless, islandDisplay] {
            let shown = withInset(base, 64)
            for placement in [Geometry.Placement.atNotch, .belowNotch] {
                #expect(Geometry.display(for: placement, base: shown).bottomInset == 64)
            }
        }
    }

    @Test("The pinned footer takes at most half of the content limit")
    func pinnedFooterLimitRules() {
        #expect(Geometry.pinnedFooterLimit(contentLimit: 842) == 421)
        #expect(Geometry.pinnedFooterLimit(contentLimit: 110) == 55)
        #expect(Geometry.pinnedFooterLimit(contentLimit: -5) == 0)
        #expect(Geometry.pinnedFooterLimit(contentLimit: .nan) == 0)
        #expect(Geometry.pinnedFooterLimit(contentLimit: .infinity) == 0)
    }

    @Test("The scrolling part of a page is at least the standard height less its footer")
    func pageContentFloorRules() {
        #expect(Geometry.pageContentFloor(footerHeight: 0) == 110)
        #expect(Geometry.pageContentFloor(footerHeight: 30) == 80)
        #expect(Geometry.pageContentFloor(footerHeight: 400) == 0)
        #expect(Geometry.pageContentFloor(footerHeight: -30) == 110)
        #expect(Geometry.pageContentFloor(footerHeight: .nan) == 110)
    }

    @Test("A page scrolls only where it is taller than the limit")
    func pageOverflowRules() {
        #expect(!Geometry.pageOverflows(842, limit: 842))
        #expect(Geometry.pageOverflows(843, limit: 842))
        #expect(!Geometry.pageOverflows(.nan, limit: 842))
        #expect(!Geometry.pageOverflows(900, limit: .nan))
        #expect(!Geometry.pageOverflows(900, limit: .infinity))
    }

    @Test("A page height is recorded only when it is usable and differs from the one held")
    func recordedPageHeightRules() {
        #expect(Geometry.recordedPageHeight(current: nil, measured: 200.2) == 201)
        #expect(Geometry.recordedPageHeight(current: 201, measured: 200.2) == nil)
        #expect(Geometry.recordedPageHeight(current: 201, measured: 300) == 300)
        #expect(Geometry.recordedPageHeight(current: 201, measured: .nan) == nil)
        #expect(Geometry.recordedPageHeight(current: nil, measured: -1) == nil)
        #expect(Geometry.recordedPageHeight(current: nil, measured: 0) == 0)
    }

    @Test("An adaptive grid fits as many columns as the width allows, and at least one")
    func adaptiveColumnCountRules() {
        #expect(Geometry.adaptiveColumnCount(width: 500, itemWidth: 80, spacing: 10) == 5)
        #expect(Geometry.adaptiveColumnCount(width: 440, itemWidth: 80, spacing: 10) == 5)
        #expect(Geometry.adaptiveColumnCount(width: 439, itemWidth: 80, spacing: 10) == 4)
        #expect(Geometry.adaptiveColumnCount(width: 50, itemWidth: 80, spacing: 10) == 1)
        #expect(Geometry.adaptiveColumnCount(width: 0, itemWidth: 80, spacing: 10) == 1)
        #expect(Geometry.adaptiveColumnCount(width: .nan, itemWidth: 80, spacing: 10) == 1)
        #expect(Geometry.adaptiveColumnCount(width: .infinity, itemWidth: 80, spacing: 10) == 1)
        #expect(Geometry.adaptiveColumnCount(width: 500, itemWidth: 0, spacing: 10) == 1)
        #expect(Geometry.adaptiveColumnCount(width: 500, itemWidth: 80, spacing: .nan) == 6)
    }

    @Test("A measured page height is rounded up to whole points and rejected when it makes no sense")
    func measuredHeightRules() {
        #expect(Geometry.measuredHeight(200.2) == 201)
        #expect(Geometry.measuredHeight(200) == 200)
        #expect(Geometry.measuredHeight(0) == 0)
        #expect(Geometry.measuredHeight(.nan) == nil)
        #expect(Geometry.measuredHeight(.infinity) == nil)
        #expect(Geometry.measuredHeight(-1) == nil)
    }

    @Test("The content height follows the measured page between the standard height and the limit")
    func measuredContentHeight() {
        #expect(Geometry.contentHeight(measured: 300, overviewTileCount: nil, limit: 854) == 300)
        #expect(Geometry.contentHeight(measured: 50, overviewTileCount: nil, limit: 854) == 110)
        #expect(Geometry.contentHeight(measured: 1000, overviewTileCount: nil, limit: 854) == 854)
        #expect(Geometry.contentHeight(measured: 200.2, overviewTileCount: nil, limit: 854) == 201)
        #expect(Geometry.contentHeight(measured: .nan, overviewTileCount: nil, limit: 854) == 110)
        #expect(Geometry.contentHeight(measured: 150, overviewTileCount: 9, limit: 854) == 150)
    }

    @Test("Before a page is measured the content height is estimated from the Overview's cards")
    func estimatedContentHeight() {
        #expect(Geometry.contentHeight(measured: nil, overviewTileCount: nil, limit: 854) == 110)
        #expect(Geometry.contentHeight(measured: nil, overviewTileCount: 0, limit: 854) == 110)
        #expect(Geometry.contentHeight(measured: nil, overviewTileCount: -3, limit: 854) == 110)
        for count in 1...4 {
            #expect(Geometry.contentHeight(measured: nil, overviewTileCount: count, limit: 854) == 110)
        }
        for count in 5...8 {
            #expect(Geometry.contentHeight(measured: nil, overviewTileCount: count, limit: 854) == 190)
        }
        #expect(Geometry.contentHeight(measured: nil, overviewTileCount: 9, limit: 854) == 288)
        #expect(Geometry.contentHeight(measured: nil, overviewTileCount: 40, limit: 854) == 854)
        #expect(Geometry.contentHeight(measured: nil, overviewTileCount: 40, limit: .infinity) == 974)
    }

    @Test("A limit that is not a number or below the standard height counts as the standard height")
    func contentHeightLimitFloor() {
        #expect(Geometry.contentHeight(measured: 300, overviewTileCount: nil, limit: .nan) == 110)
        #expect(Geometry.contentHeight(measured: 300, overviewTileCount: nil, limit: 50) == 110)
        #expect(Geometry.contentHeight(measured: nil, overviewTileCount: 40, limit: .nan) == 110)
    }

    @Test("The seed is the notch's rectangle, or a flat strip at the top centre without a notch")
    func seedRules() {
        #expect(Geometry.seed(display: notchedA) == Geometry.Rect(x: 663, y: 0, width: 186, height: 32))
        #expect(Geometry.seed(display: notchedC) == Geometry.Rect(x: 642, y: 0, width: 186, height: 37))
        #expect(Geometry.seed(display: notchless) == Geometry.Rect(x: 1180, y: 0, width: 200, height: 0))
        #expect(Geometry.seed(display: Geometry.Display(width: 0, height: 982, menuBarHeight: 32, notch: nil)) == nil)
    }

    @Test("The transition frame is both shapes plus the margin on the sides and the bottom, kept inside the display")
    func transitionFrameRules() throws {
        let margin = DesignTokens.Island.transitionMargin
        #expect(margin == 12)
        // From the seed of display A to its open island.
        let seed = try #require(Geometry.seed(display: notchedA))
        let open = try island(notchedA).shape
        let frame = Geometry.transitionFrame(from: seed, to: open, displayWidth: notchedA.width)
        #expect(frame == Geometry.Rect(x: open.x - margin, y: 0, width: open.width + 2 * margin, height: open.height + margin))
        // Closing is the same union the other way round.
        #expect(Geometry.transitionFrame(from: open, to: seed, displayWidth: notchedA.width) == frame)
        // Equal rectangles give that rectangle plus the margin.
        let same = Geometry.Rect(x: 100, y: 0, width: 200, height: 50)
        #expect(
            Geometry.transitionFrame(from: same, to: same, displayWidth: 1000)
                == Geometry.Rect(x: 88, y: 0, width: 224, height: 62)
        )
        // Never beyond the display's sides.
        let atEdges = Geometry.Rect(x: 5, y: 0, width: 100, height: 40)
        #expect(
            Geometry.transitionFrame(from: atEdges, to: atEdges, displayWidth: 110)
                == Geometry.Rect(x: 0, y: 0, width: 110, height: 52)
        )
        // Never above the top of the display.
        let above = Geometry.Rect(x: 100, y: -3, width: 50, height: 20)
        #expect(Geometry.transitionFrame(from: above, to: above, displayWidth: 1000).y == 0)
    }

    // MARK: Live state

    @Test("Live, notched fixture A: at the top edge, the top row high, the notch plus 90 on each side, centred on the notch")
    func liveNotched() throws {
        let result = try #require(Geometry.live(display: notchedA))
        let side = DesignTokens.Island.liveSideWidth
        let radius = DesignTokens.Island.liveTopRadius
        #expect(side == 90)
        #expect(radius == 6)
        // The black part is 663 - 90 ... 849 + 90, the bounds add the 6 point flare on each side.
        #expect(result.shape == Geometry.Rect(x: 567, y: 0, width: 378, height: 32))
        #expect(result.shape.x + result.shape.width / 2 == 756)
        #expect(result.shape.minX + radius == 663 - side)
        #expect(result.shape.maxX - radius == 849 + side)
        #expect(result.hoverZone == result.shape)
        // The areas keep the clearance to the notch and never touch it.
        #expect(result.leading == Geometry.Rect(x: 573, y: 0, width: 82, height: 32))
        #expect(result.trailing == Geometry.Rect(x: 857, y: 0, width: 82, height: 32))
        #expect(result.leading.maxX == 663 - Geometry.clearance)
        #expect(result.trailing.minX == 849 + Geometry.clearance)
        let notch = Geometry.Rect(x: 663, y: 0, width: 186, height: 32)
        #expect(!result.leading.intersects(notch))
        #expect(!result.trailing.intersects(notch))
    }

    @Test("Live: never taller than the top row, on every notched fixture")
    func liveNeverGrowsDownward() throws {
        for display in [notchedA, notchedB, notchedC, notchless] {
            let result = try #require(Geometry.live(display: display))
            let full = try island(display)
            #expect(result.shape.minY == 0)
            #expect(result.shape.height == full.topRowHeight)
            #expect(result.leading.height == full.topRowHeight)
            #expect(result.trailing.height == full.topRowHeight)
            #expect(result.shape.minX >= Geometry.screenMargin)
            #expect(result.shape.maxX <= display.width - Geometry.screenMargin)
            if let notch = full.notch {
                #expect(!result.leading.intersects(notch))
                #expect(!result.trailing.intersects(notch))
                #expect(result.shape.width == notch.width + 2 * DesignTokens.Island.liveSideWidth + 2 * DesignTokens.Island.liveTopRadius)
            }
        }
        #expect(try #require(Geometry.live(display: notchedC)).shape.height == 37)
    }

    @Test("Live, a display without a notch: centred at menu bar height, the areas half the clearance from the centre")
    func liveNotchless() throws {
        let result = try #require(Geometry.live(display: notchless))
        // 90 on each side of the centre 1280, plus the flare.
        #expect(result.shape == Geometry.Rect(x: 1184, y: 0, width: 192, height: 24))
        #expect(result.leading == Geometry.Rect(x: 1190, y: 0, width: 86, height: 24))
        #expect(result.trailing == Geometry.Rect(x: 1284, y: 0, width: 86, height: 24))
        #expect(result.leading.maxX == 1280 - Geometry.clearance / 2)
        #expect(result.trailing.minX == 1280 + Geometry.clearance / 2)
        #expect(result.hoverZone == result.shape)
    }

    @Test("Live: a notch too near an edge has no room on that side, the other side keeps its full width")
    func liveEdgesAndMalformed() throws {
        let nearLeft = Geometry.Display(
            width: 1512, height: 982, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 20, maxX: 206, height: 32)
        )
        // 8 points are left between the margin and the notch: no side widens into the margin.
        let left = try #require(Geometry.live(display: nearLeft))
        #expect(left.shape.minX == 20)
        #expect(left.shape.maxX == 206 + 90 + 6)
        #expect(left.leading.width == 0)
        #expect(left.trailing.width > 0)
        #expect(!left.leading.intersects(Geometry.Rect(x: 20, y: 0, width: 186, height: 32)))
        let nearRight = Geometry.Display(
            width: 1512, height: 982, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 1306, maxX: 1492, height: 32)
        )
        let right = try #require(Geometry.live(display: nearRight))
        #expect(right.shape.maxX == 1492)
        #expect(right.shape.minX == 1306 - 90 - 6)
        #expect(right.trailing.width == 0)
        #expect(right.leading.width > 0)
        // Roomy enough for the minimum but not for the full 90: the margin caps the side.
        let tight = Geometry.Display(
            width: 1512, height: 982, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 80, maxX: 266, height: 32)
        )
        let capped = try #require(Geometry.live(display: tight))
        #expect(capped.shape.minX == Geometry.screenMargin)
        // A display so narrow that nothing fits has none.
        let unusable = [
            Geometry.Display(width: 0, height: 982, menuBarHeight: 32, notch: nil),
            Geometry.Display(width: .nan, height: 982, menuBarHeight: 32, notch: nil),
            Geometry.Display(width: 1512, height: 0, menuBarHeight: 32, notch: nil),
            Geometry.Display(width: 20, height: 982, menuBarHeight: 32, notch: nil),
        ]
        for display in unusable {
            #expect(Geometry.live(display: display) == nil)
        }
        let malformed = Geometry.Display(
            width: 1512, height: 982, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 663, maxX: 849, height: 0)
        )
        #expect(try #require(Geometry.live(display: malformed)).shape.width == 192)
    }

    // MARK: Live state: free span only

    private func fullLive(_ display: Geometry.Display) throws -> Geometry.LiveLayout {
        try #require(Geometry.live(display: display))
    }

    @Test("Live with full room on both sides is the full shape, as without a room")
    func liveFullRoom() throws {
        let room = Geometry.LiveRoom(left: 600, right: 600)
        #expect(Geometry.live(display: notchedA, room: room) == (try fullLive(notchedA)))
        #expect(Geometry.live(display: notchless, room: room) == (try fullLive(notchless)))
        #expect(Geometry.live(display: notchedA, room: .unlimited) == (try fullLive(notchedA)))
        // Exactly the black part and the flare is room enough for the full width.
        let exact = Geometry.LiveRoom(left: 96, right: 96)
        #expect(Geometry.live(display: notchedA, room: exact) == (try fullLive(notchedA)))
    }

    @Test("Live with partial room grows each side only as far as it is free, flare included")
    func livePartialRoom() throws {
        // Fixture A: notch 663 ... 849. 60 free on the left leaves 54 black and 6 flare; 70 on the
        // right leaves 64 black and 6 flare.
        let result = try #require(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: 60, right: 70)))
        #expect(result.shape == Geometry.Rect(x: 603, y: 0, width: 849 + 70 - 603, height: 32))
        #expect(result.shape.minX + DesignTokens.Island.liveTopRadius == 663 - 54)
        #expect(result.shape.maxX - DesignTokens.Island.liveTopRadius == 849 + 64)
        #expect(result.leading == Geometry.Rect(x: 609, y: 0, width: 663 - Geometry.clearance - 609, height: 32))
        #expect(result.trailing.minX == 849 + Geometry.clearance)
        #expect(result.trailing.maxX == 849 + 64)
        #expect(result.hoverZone == result.shape)
        // The shape stays inside the free span on both sides: nothing beyond the room is covered.
        #expect(result.shape.minX >= 663 - 60)
        #expect(result.shape.maxX <= 849 + 70)
    }

    @Test("Live: a side with no room does not widen and has no flare; the other side does")
    func liveNoRoomOnOneSide() throws {
        let rightOnly = try #require(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: 0, right: 600)))
        #expect(rightOnly.shape == Geometry.Rect(x: 663, y: 0, width: 186 + 96, height: 32))
        #expect(rightOnly.leading.width == 0)
        #expect(rightOnly.trailing.width > 0)
        let leftOnly = try #require(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: 600, right: 0)))
        #expect(leftOnly.shape == Geometry.Rect(x: 849 - 186 - 96, y: 0, width: 186 + 96, height: 32))
        #expect(leftOnly.trailing.width == 0)
        #expect(leftOnly.leading.width > 0)
        // Neither area reaches into the notch.
        let notch = Geometry.Rect(x: 663, y: 0, width: 186, height: 32)
        for layout in [rightOnly, leftOnly] {
            #expect(!layout.leading.intersects(notch))
            #expect(!layout.trailing.intersects(notch))
        }
    }

    @Test("Live: the minimum is 36 points of black part per side, flare excluded")
    func liveMinimumSide() throws {
        let minimum = DesignTokens.Island.liveMinimumSideWidth
        let flare = DesignTokens.Island.liveTopRadius
        #expect(minimum == 36)
        // Exactly the minimum plus the flare widens; a hair less does not.
        let enough = Geometry.LiveRoom(left: minimum + flare, right: 0)
        let widened = try #require(Geometry.live(display: notchedA, room: enough))
        #expect(widened.shape.minX == 663 - minimum - flare)
        #expect(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: minimum + flare - 0.1, right: 0)) == nil)
    }

    @Test("Live: no room on either side, or a room that is not a number, is no live state")
    func liveNoRoomAtAll() throws {
        #expect(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: 0, right: 0)) == nil)
        #expect(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: 30, right: 41)) == nil)
        #expect(Geometry.live(display: notchless, room: Geometry.LiveRoom(left: 0, right: 0)) == nil)
        #expect(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: .nan, right: .nan)) == nil)
        #expect(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: -50, right: -1)) == nil)
        // One side not a number counts as none, the other still widens.
        let one = try #require(Geometry.live(display: notchedA, room: Geometry.LiveRoom(left: .nan, right: 500)))
        #expect(one.leading.width == 0)
        #expect(one.trailing.width > 0)
    }

    @Test("Live without a notch follows the same rule, measured from the display's centre")
    func liveNotchlessRoom() throws {
        // Centre 1280. Partial room: 50 on the left leaves 44 black, 200 on the right the full 90.
        let result = try #require(Geometry.live(display: notchless, room: Geometry.LiveRoom(left: 50, right: 200)))
        #expect(result.shape == Geometry.Rect(x: 1280 - 50, y: 0, width: 50 + 96, height: 24))
        #expect(result.shape.minX + DesignTokens.Island.liveTopRadius == 1280 - 44)
        #expect(result.leading.maxX == 1280 - Geometry.clearance / 2)
        #expect(result.trailing.minX == 1280 + Geometry.clearance / 2)
        // No room on the left: the shape starts at the centre, with no flare on that side.
        let rightOnly = try #require(Geometry.live(display: notchless, room: Geometry.LiveRoom(left: 0, right: 500)))
        #expect(rightOnly.shape == Geometry.Rect(x: 1280, y: 0, width: 96, height: 24))
        #expect(rightOnly.leading.width == 0)
        // No room at all: none.
        #expect(Geometry.live(display: notchless, room: Geometry.LiveRoom(left: 10, right: 10)) == nil)
    }

    @Test("The room comes from where the content is: the notch's edge to the content, less the gap")
    func liveRoomFromContent() {
        let gap = DesignTokens.Island.liveContentGap
        #expect(gap == 4)
        // Fixture A: the application menu ends at 500, the status items start at 1000.
        let room = Geometry.liveRoom(display: notchedA, leftContentEnd: 500, rightContentStart: 1000)
        #expect(room == Geometry.LiveRoom(left: 663 - 500 - gap, right: 1000 - gap - 849))
        // Content that touches or reaches the notch leaves none; it never goes negative.
        let covered = Geometry.liveRoom(display: notchedA, leftContentEnd: 700, rightContentStart: 800)
        #expect(covered == Geometry.LiveRoom(left: 0, right: 0))
        // A side that holds nothing is unlimited.
        let empty = Geometry.liveRoom(display: notchedA, leftContentEnd: nil, rightContentStart: nil)
        #expect(empty == .unlimited)
        // Without a notch the measure starts at the display's centre.
        let centre = Geometry.liveRoom(display: notchless, leftContentEnd: 400, rightContentStart: 2000)
        #expect(centre == Geometry.LiveRoom(left: 1280 - 400 - gap, right: 2000 - gap - 1280))
        // A position that is not a number covers its side.
        let unknown = Geometry.liveRoom(display: notchedA, leftContentEnd: .nan, rightContentStart: .infinity)
        #expect(unknown == Geometry.LiveRoom(left: 0, right: 0))
        // A display that makes no sense has no room.
        let broken = Geometry.Display(width: .nan, height: 982, menuBarHeight: 32, notch: nil)
        #expect(Geometry.liveRoom(display: broken, leftContentEnd: nil, rightContentStart: nil) == Geometry.LiveRoom(left: 0, right: 0))
    }

    @Test("Live from real content: the shape never reaches the content on either side")
    func liveNeverCoversContent() throws {
        for (leftEnd, rightStart) in [(300.0, 1100.0), (600.0, 900.0), (500.0, 860.0), (655.0, 1000.0), (100.0, 1500.0)] {
            let room = Geometry.liveRoom(display: notchedA, leftContentEnd: leftEnd, rightContentStart: rightStart)
            let result = try #require(Geometry.live(display: notchedA, room: room))
            // 663 and 849 are the notch's edges, the shape's edge where a side does not widen.
            #expect(result.shape.minX >= leftEnd)
            #expect(result.shape.maxX <= rightStart)
        }
        // No side has the minimum: the content is too near the notch on both.
        let tight = Geometry.liveRoom(display: notchedA, leftContentEnd: 640, rightContentStart: 870)
        #expect(Geometry.live(display: notchedA, room: tight) == nil)
    }

    // MARK: Dynamic Island display

    /// A display with Apple's Dynamic Island: cited about 59 by 40 points (Vorssaint #3998), centred.
    private let islandDisplay = Geometry.Display(
        width: 1512, height: 982, menuBarHeight: 40, notch: nil,
        island: Geometry.Notch(minX: 726.5, maxX: 785.5, height: 40)
    )
    /// The same display without any cutout: what a detached layout is laid out like.
    private let islandDisplayWithoutCutout = Geometry.Display(width: 1512, height: 982, menuBarHeight: 40, notch: nil)
    private let islandGap = DesignTokens.Island.islandGap

    @Test("The island gap is 6 points")
    func islandGapToken() {
        #expect(islandGap == 6)
    }

    @Test("Island display: the open hub lies below the island, centred on it, and never overlaps it")
    func islandDisplayOpenHub() throws {
        let result = try island(islandDisplay)
        let cutout = Geometry.Rect(x: 726.5, y: 0, width: 59, height: 40)
        #expect(result.isDetached)
        #expect(result.notch == nil)
        #expect(result.shape.y == 46)
        #expect(result.shape.y >= 40)
        #expect(result.shape.x + result.shape.width / 2 == 756)
        #expect(result.hoverZone == cutout)
        for rect in [result.shape, result.contextRow, result.content, result.moduleRow] {
            #expect(!rect.intersects(cutout))
            #expect(rect.minY >= 46)
        }
    }

    @Test("Island display: the layout is the one of a display without a cutout, moved down by island and gap")
    func islandDisplayIsTheNotchlessLayoutMovedDown() throws {
        let result = try island(islandDisplay)
        let reference = try island(islandDisplayWithoutCutout)
        #expect(!reference.isDetached)
        #expect(result.topRowHeight == reference.topRowHeight)
        func moved(_ rect: Geometry.Rect) -> Geometry.Rect {
            Geometry.Rect(x: rect.x, y: rect.y + 46, width: rect.width, height: rect.height)
        }
        #expect(result.shape == moved(reference.shape))
        #expect(result.contextRow == moved(reference.contextRow))
        #expect(result.content == moved(reference.content))
        #expect(result.moduleRow == moved(reference.moduleRow))
    }

    @Test("Island display: with a notch also given, the island wins")
    func islandWinsOverNotch() throws {
        let both = Geometry.Display(
            width: 1512, height: 982, menuBarHeight: 40,
            notch: Geometry.Notch(minX: 663, maxX: 849, height: 32),
            island: Geometry.Notch(minX: 726.5, maxX: 785.5, height: 40)
        )
        #expect(try island(both) == island(islandDisplay))
        #expect(Geometry.live(display: both) == Geometry.live(display: islandDisplay))
        #expect(Geometry.seed(display: both) == Geometry.seed(display: islandDisplay))
    }

    @Test("Island display: an island that makes no sense counts as none, and the layout is the plain one at y 0")
    func islandMalformedCountsAsNone() throws {
        let outside = [
            Geometry.Notch(minX: -10, maxX: 49, height: 40),
            Geometry.Notch(minX: 726.5, maxX: 2000, height: 40),
            Geometry.Notch(minX: 726.5, maxX: 785.5, height: 0),
            Geometry.Notch(minX: .nan, maxX: 785.5, height: 40),
            Geometry.Notch(minX: 800, maxX: 700, height: 40),
        ]
        let reference = try island(islandDisplayWithoutCutout)
        for span in outside {
            let display = Geometry.Display(width: 1512, height: 982, menuBarHeight: 40, notch: nil, island: span)
            let result = try island(display)
            #expect(result == reference)
            #expect(!result.isDetached)
            #expect(result.shape.y == 0)
            #expect(Geometry.live(display: display) == Geometry.live(display: islandDisplayWithoutCutout))
            #expect(Geometry.seed(display: display) == Geometry.seed(display: islandDisplayWithoutCutout))
            #expect(!Geometry.hasDetachedIsland(display: display))
        }
    }

    @Test("Island display: a valid island is detached, a display without one is not")
    func hasDetachedIsland() {
        #expect(Geometry.hasDetachedIsland(display: islandDisplay))
        #expect(!Geometry.hasDetachedIsland(display: islandDisplayWithoutCutout))
        #expect(!Geometry.hasDetachedIsland(display: notchedA))
    }

    @Test("Display without an island is never detached")
    func notchedAndNotchlessAreNotDetached() throws {
        #expect(try !island(notchedA).isDetached)
        #expect(try !island(notchless).isDetached)
        #expect(try !#require(Geometry.live(display: notchedA)).isDetached)
        #expect(try !#require(Geometry.live(display: notchless)).isDetached)
    }

    @Test("Island display, live: below the island, centred on it, 90 points to each side, nothing above y 46")
    func islandDisplayLive() throws {
        let result = try #require(Geometry.live(display: islandDisplay))
        #expect(result.isDetached)
        // 90 on each side of the island's axis 756, plus the 6 point flare.
        #expect(result.shape == Geometry.Rect(x: 660, y: 46, width: 192, height: 40))
        #expect(result.shape.x + result.shape.width / 2 == 756)
        #expect(result.leading == Geometry.Rect(x: 666, y: 46, width: 86, height: 40))
        #expect(result.trailing == Geometry.Rect(x: 760, y: 46, width: 86, height: 40))
        #expect(result.hoverZone == result.shape)
        #expect(result.shape.minY >= 46)
    }

    @Test("Island display, live: the menu bar's room is not used below the island")
    func islandDisplayLiveIgnoresRoom() throws {
        let tight = Geometry.LiveRoom(left: 10, right: 10)
        let none = Geometry.LiveRoom(left: 0, right: .nan)
        let full = try #require(Geometry.live(display: islandDisplay))
        #expect(Geometry.live(display: islandDisplay, room: tight) == full)
        #expect(Geometry.live(display: islandDisplay, room: none) == full)
        #expect(Geometry.liveRoom(display: islandDisplay, leftContentEnd: 600, rightContentStart: 900) == .unlimited)
        #expect(Geometry.liveRoom(display: islandDisplay, leftContentEnd: nil, rightContentStart: .nan) == .unlimited)
        let broken = Geometry.Display(
            width: .nan, height: 982, menuBarHeight: 40, notch: nil,
            island: Geometry.Notch(minX: 726.5, maxX: 785.5, height: 40)
        )
        #expect(Geometry.liveRoom(display: broken, leftContentEnd: nil, rightContentStart: nil) == Geometry.LiveRoom(left: 0, right: 0))
    }

    @Test("Island display, seed: the flat strip centred on the island, below it")
    func islandDisplaySeed() {
        #expect(Geometry.seed(display: islandDisplay) == Geometry.Rect(x: 656, y: 46, width: 200, height: 0))
        let unusable = Geometry.Display(
            width: 0, height: 982, menuBarHeight: 40, notch: nil,
            island: Geometry.Notch(minX: 726.5, maxX: 785.5, height: 40)
        )
        #expect(Geometry.seed(display: unusable) == nil)
    }

    @Test("Island display: the transition from the seed to the open shape never reaches above the island's bottom")
    func islandDisplayTransition() throws {
        let seed = try #require(Geometry.seed(display: islandDisplay))
        let open = try island(islandDisplay)
        let frame = Geometry.transitionFrame(from: seed, to: open.shape, displayWidth: 1512)
        #expect(frame.minY == 46)
        #expect(frame.maxY >= open.shape.maxY)
    }

    // MARK: The alert's detached pill

    @Test("Detached alert, notched fixture A: below the top row, centred on the notch, 90 wide for a 30 point value")
    func detachedAlertNotched() throws {
        let alert = try #require(Geometry.detachedAlert(display: notchedA, valueWidth: 30))
        #expect(alert.isDetached)
        // The notch is 32 high, so the top edge is 32 + 6 below the top of the display.
        #expect(alert.shape == Geometry.Rect(x: 711, y: 38, width: 90, height: 32))
        #expect(alert.shape.x + alert.shape.width / 2 == (663 + 849) / 2)
        // 36 for the symbol, 8, the value, 16 at the end.
        #expect(alert.leading == Geometry.Rect(x: 711, y: 38, width: 36, height: 32))
        #expect(alert.trailing == Geometry.Rect(x: 755, y: 38, width: 30, height: 32))
        #expect(alert.hoverZone == alert.shape)
    }

    @Test("Detached alert: a long value caps the width at 180, a short one stays at least 44")
    func detachedAlertWidthLimits() throws {
        let long = try #require(Geometry.detachedAlert(display: notchedA, valueWidth: 500))
        #expect(long.shape.width == DesignTokens.Alert.detachedMaximumWidth)
        #expect(long.shape.width == 180)
        let none = try #require(Geometry.detachedAlert(display: notchedA, valueWidth: 0))
        #expect(none.shape.width >= DesignTokens.Alert.detachedMinimumWidth)
        #expect(none.shape.width >= 44)
        // The value's area never runs past the end inset.
        #expect(long.trailing.maxX <= long.shape.maxX - DesignTokens.Island.liveBottomRadius)
    }

    @Test("Detached alert, no notch: below the menu bar, centred on the display")
    func detachedAlertNotchless() throws {
        let alert = try #require(Geometry.detachedAlert(display: notchless, valueWidth: 30))
        #expect(alert.shape == Geometry.Rect(x: 1235, y: 24 + islandGap, width: 90, height: 24))
        #expect(alert.isDetached)
    }

    @Test("Detached alert: it never covers the top row, on every fixture")
    func detachedAlertStaysBelowTheMenuBar() throws {
        for display in [notchedA, notchedB, notchedC, notchless] {
            let alert = try #require(Geometry.detachedAlert(display: display, valueWidth: 40))
            let topRow = try island(display).topRowHeight
            #expect(alert.shape.minY == topRow + islandGap)
            #expect(alert.shape.height == topRow)
            #expect(alert.shape.minX >= Geometry.screenMargin)
            #expect(alert.shape.maxX <= display.width - Geometry.screenMargin)
        }
    }

    @Test("Detached alert: a shape that would cross the margin is moved inside it")
    func detachedAlertNearAnEdge() throws {
        let left = Geometry.Display(
            width: 400, height: 300, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 10, maxX: 60, height: 32)
        )
        let moved = try #require(Geometry.detachedAlert(display: left, valueWidth: 30))
        #expect(moved.shape.minX == Geometry.screenMargin)
        #expect(moved.shape.width == 90)
        let right = Geometry.Display(
            width: 400, height: 300, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 340, maxX: 390, height: 32)
        )
        let movedRight = try #require(Geometry.detachedAlert(display: right, valueWidth: 30))
        #expect(movedRight.shape.maxX == 400 - Geometry.screenMargin)
        #expect(movedRight.leading.minX == movedRight.shape.minX)
    }

    @Test("Detached alert: it exists where the live state has no room on either side")
    func detachedAlertWhereTheBarIsCrowded() throws {
        let crowded = Geometry.LiveRoom(left: 0, right: 0)
        #expect(Geometry.live(display: notchedA, room: crowded) == nil)
        #expect(Geometry.detachedAlert(display: notchedA, valueWidth: 30) != nil)
    }

    @Test("Detached alert, Dynamic Island display: the same layout as the live state, which is already detached")
    func detachedAlertOnAnIslandDisplay() throws {
        let alert = try #require(Geometry.detachedAlert(display: islandDisplay, valueWidth: 30))
        #expect(alert == Geometry.live(display: islandDisplay))
        #expect(alert.isDetached)
    }

    @Test("Detached alert: a display without a usable size or a value width that is no number gives none")
    func detachedAlertMalformed() {
        let unusable = Geometry.Display(width: 0, height: 982, menuBarHeight: 32, notch: nil)
        #expect(Geometry.detachedAlert(display: unusable, valueWidth: 30) == nil)
        let tall = Geometry.Display(width: 1512, height: .nan, menuBarHeight: 32, notch: nil)
        #expect(Geometry.detachedAlert(display: tall, valueWidth: 30) == nil)
        let narrow = Geometry.Display(width: 20, height: 100, menuBarHeight: 24, notch: nil)
        #expect(Geometry.detachedAlert(display: narrow, valueWidth: 30) == nil)
        #expect(Geometry.detachedAlert(display: notchedA, valueWidth: .nan) == nil)
        #expect(Geometry.detachedAlert(display: notchedA, valueWidth: -1) == nil)
        #expect(Geometry.detachedAlert(display: notchedA, valueWidth: .infinity) == nil)
    }

    // MARK: Hub position

    private let belowNotch = Geometry.Placement.belowNotch

    @Test("The placement has the stored raw values 0 and 1, and a value no case knows has no placement")
    func placementRawValues() {
        #expect(Geometry.Placement.atNotch.rawValue == 0)
        #expect(Geometry.Placement.belowNotch.rawValue == 1)
        #expect(Geometry.Placement.allCases == [.atNotch, .belowNotch])
        #expect(Geometry.Placement(rawValue: 2) == nil)
        #expect(Geometry.Placement(rawValue: -1) == nil)
        #expect((Geometry.Placement(rawValue: 7) ?? .atNotch) == .atNotch)
    }

    @Test("The span below the menu bar is 186 points wide, the width of a typical notch")
    func belowMenuBarSpan() {
        #expect(Geometry.belowMenuBarSpanWidth == 186)
    }

    @Test("At the notch the display is the base display, with a notch, an island or no cutout")
    func atNotchLeavesTheDisplayAlone() {
        for display in [notchedA, notchedB, notchedC, notchless, islandDisplay, islandDisplayWithoutCutout] {
            #expect(Geometry.display(for: .atNotch, base: display) == display)
        }
    }

    @Test("Below the notch on a notched display: the notch becomes the obstacle, the hub hangs below it")
    func belowNotchOnANotchedDisplay() throws {
        for display in [notchedA, notchedC] {
            let placed = Geometry.display(for: belowNotch, base: display)
            let notch = try #require(display.notch)
            #expect(placed.notch == nil)
            #expect(placed.island == notch)
            #expect(!placed.hoverIsStrip)
            let result = try island(placed)
            #expect(result.isDetached)
            #expect(result.notch == nil)
            #expect(result.shape.x + result.shape.width / 2 == (notch.minX + notch.maxX) / 2)
            #expect(result.shape.y == notch.height + islandGap)
            #expect(result.hoverZone == Geometry.Rect(x: notch.minX, y: 0, width: notch.maxX - notch.minX, height: notch.height))
            #expect(Geometry.hasDetachedIsland(display: placed))
            for rect in [result.shape, result.contextRow, result.content, result.moduleRow] {
                #expect(rect.minY >= notch.height + islandGap)
            }
        }
    }

    @Test("Below the notch on a notched display is the layout of a display without a notch, moved down")
    func belowNotchIsTheNotchlessLayoutMovedDown() throws {
        let placed = try island(Geometry.display(for: belowNotch, base: notchedA))
        let plain = try island(Geometry.Display(width: 1512, height: 982, menuBarHeight: 32, notch: nil))
        #expect(placed.shape.width == plain.shape.width)
        #expect(placed.shape.x == plain.shape.x)
        #expect(placed.shape.y == plain.shape.y + 32 + islandGap)
        #expect(placed.topRowHeight == plain.topRowHeight)
    }

    @Test("Below the notch without a notch: a span of 186 centred, as high as the menu bar, the strip as hover zone")
    func belowNotchWithoutANotch() throws {
        let placed = Geometry.display(for: belowNotch, base: notchless)
        #expect(placed.notch == nil)
        #expect(placed.island == Geometry.Notch(minX: 1187, maxX: 1373, height: 24))
        #expect(placed.hoverIsStrip)
        let result = try island(placed)
        #expect(result.isDetached)
        #expect(result.notch == nil)
        #expect(result.shape.y == 24 + islandGap)
        #expect(result.shape.x + result.shape.width / 2 == 1280)
        // The zone is the strip at the top edge, not the 186 wide obstacle over the menu bar.
        #expect(result.hoverZone == Geometry.Rect(x: 1180, y: 0, width: 200, height: 3))
        #expect(result.hoverZone.height < 24)
        #expect(Geometry.seed(display: placed) == Geometry.Rect(x: 1180, y: 24 + islandGap, width: 200, height: 0))
    }

    @Test("Below the notch without a notch: the span is as high as the menu bar, with a fallback, and fits the display")
    func belowNotchSpanFollowsTheDisplay() throws {
        let unknownBar = Geometry.Display(width: 1512, height: 982, menuBarHeight: .nan, notch: nil)
        #expect(Geometry.display(for: belowNotch, base: unknownBar).island?.height == Geometry.fallbackMenuBarHeight)
        let narrow = Geometry.Display(width: 150, height: 300, menuBarHeight: 24, notch: nil)
        let placed = Geometry.display(for: belowNotch, base: narrow)
        #expect(placed.island == Geometry.Notch(minX: 0, maxX: 150, height: 24))
    }

    @Test("Below the notch, a Dynamic Island display and a display whose width makes no sense stay as they are")
    func belowNotchLeavesOthersAlone() {
        #expect(Geometry.display(for: belowNotch, base: islandDisplay) == islandDisplay)
        let withBoth = Geometry.Display(
            width: 1512, height: 982, menuBarHeight: 40,
            notch: Geometry.Notch(minX: 663, maxX: 849, height: 32),
            island: Geometry.Notch(minX: 726.5, maxX: 785.5, height: 40)
        )
        #expect(Geometry.display(for: belowNotch, base: withBoth) == withBoth)
        for width in [0, -5, Double.nan, .infinity] {
            let broken = Geometry.Display(width: width, height: 982, menuBarHeight: 32, notch: nil)
            // A width that is not a number is never equal to itself, so the fields are compared.
            let placed = Geometry.display(for: belowNotch, base: broken)
            #expect(placed.notch == nil)
            #expect(placed.island == nil)
            #expect(!placed.hoverIsStrip)
            #expect(placed.height == 982 && placed.menuBarHeight == 32)
        }
    }

    @Test("Below the notch, a notch that makes no sense counts as none")
    func belowNotchWithAMalformedNotch() {
        let malformed = Geometry.Display(
            width: 1512, height: 982, menuBarHeight: 32,
            notch: Geometry.Notch(minX: 849, maxX: 663, height: 32)
        )
        let placed = Geometry.display(for: belowNotch, base: malformed)
        #expect(placed.hoverIsStrip)
        #expect(placed.island == Geometry.Notch(minX: 663, maxX: 849, height: 32))
    }

    @Test("Below the notch, the live state and the alert are detached like those of a Dynamic Island display")
    func belowNotchLiveAndAlert() throws {
        for display in [notchedA, notchedC, notchless] {
            let placed = Geometry.display(for: belowNotch, base: display)
            let top = try island(placed).topRowHeight
            let live = try #require(Geometry.live(display: placed))
            #expect(live.isDetached)
            #expect(live.shape.minY == top + islandGap)
            #expect(live.hoverZone == live.shape)
            let alert = try #require(Geometry.detachedAlert(display: placed, valueWidth: 30))
            #expect(alert.isDetached)
            #expect(alert.shape.minY == top + islandGap)
            // The menu bar's room is not used below the notch.
            let tight = Geometry.LiveRoom(left: 0, right: 0)
            #expect(Geometry.live(display: placed, room: tight) == live)
        }
    }

    @Test("One display and one placement give one layout: at the notch it is today's, below it is detached")
    func onePlacementOneLayout() throws {
        for display in [notchedA, notchedB, notchedC, notchless, islandDisplay] {
            let at = try island(Geometry.display(for: .atNotch, base: display))
            let below = try island(Geometry.display(for: belowNotch, base: display))
            #expect(at == (try island(display)))
            #expect(below.isDetached)
            #expect(below.notch == nil)
            if display.island == nil {
                #expect(at.isDetached == false)
                #expect(at.notch != nil || display.notch == nil)
                #expect(below.shape.y > at.shape.y)
            } else {
                #expect(below == at)
            }
        }
        #expect(try island(Geometry.display(for: .atNotch, base: notchedA)).notch != nil)
    }

    @Test("A strip as hover zone does not change a layout that is not detached")
    func hoverStripOnlyAffectsDetachedLayouts() throws {
        let strip = Geometry.Display(width: 2560, height: 1440, menuBarHeight: 24, notch: nil, hoverIsStrip: true)
        #expect(try island(strip) == island(notchless))
    }
}
