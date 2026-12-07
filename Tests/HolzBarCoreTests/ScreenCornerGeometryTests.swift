// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import HolzBarCore

@Suite("Screen corner geometry")
struct ScreenCornerGeometryTests {
    private typealias Geometry = ScreenCornerGeometry

    private func origins(_ squares: [Geometry.Square]) -> [Geometry.Corner: CGPoint] {
        Dictionary(uniqueKeysWithValues: squares.map { ($0.corner, $0.frame.origin) })
    }

    @Test("A display at the origin gets four squares in its corners")
    func displayAtOrigin() {
        let squares = Geometry.squares(for: CGRect(x: 0, y: 0, width: 1000, height: 800), radius: 10)
        #expect(squares.count == 4)
        #expect(squares.map(\.corner) == Geometry.Corner.allCases)
        let origins = origins(squares)
        #expect(origins[.bottomLeft] == CGPoint(x: 0, y: 0))
        #expect(origins[.bottomRight] == CGPoint(x: 990, y: 0))
        #expect(origins[.topLeft] == CGPoint(x: 0, y: 790))
        #expect(origins[.topRight] == CGPoint(x: 990, y: 790))
        for square in squares {
            #expect(square.frame.size == CGSize(width: 10, height: 10))
            #expect(square.side == 10)
        }
    }

    @Test("A second display's squares follow its own frame")
    func secondDisplay() {
        let squares = Geometry.squares(for: CGRect(x: 1000, y: -200, width: 1920, height: 1080), radius: 10)
        let origins = origins(squares)
        #expect(origins[.bottomLeft] == CGPoint(x: 1000, y: -200))
        #expect(origins[.bottomRight] == CGPoint(x: 2910, y: -200))
        #expect(origins[.topLeft] == CGPoint(x: 1000, y: 870))
        #expect(origins[.topRight] == CGPoint(x: 2910, y: 870))
    }

    @Test("The slider's ends give squares of that side")
    func sliderEnds() {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        for radius in [4.0, 24.0] {
            let squares = Geometry.squares(for: frame, radius: radius)
            #expect(squares.count == 4)
            #expect(squares.allSatisfy { $0.side == CGFloat(radius) })
        }
    }

    @Test("The arc's centre is the square's corner pointing into the display")
    func arcCentres() {
        let squares = Geometry.squares(for: CGRect(x: 0, y: 0, width: 1000, height: 800), radius: 10)
        let centres = Dictionary(uniqueKeysWithValues: squares.map { ($0.corner, $0.arcCentre) })
        #expect(centres[.bottomLeft] == CGPoint(x: 10, y: 10))
        #expect(centres[.bottomRight] == CGPoint(x: 0, y: 10))
        #expect(centres[.topLeft] == CGPoint(x: 10, y: 0))
        #expect(centres[.topRight] == CGPoint(x: 0, y: 0))
        let outers = Dictionary(uniqueKeysWithValues: squares.map { ($0.corner, $0.outerCorner) })
        #expect(outers[.bottomLeft] == CGPoint(x: 0, y: 0))
        #expect(outers[.bottomRight] == CGPoint(x: 10, y: 0))
        #expect(outers[.topLeft] == CGPoint(x: 0, y: 10))
        #expect(outers[.topRight] == CGPoint(x: 10, y: 10))
    }

    @Test("The arc runs from one display edge to the other")
    func arcTouchesBothEdges() {
        let squares = Geometry.squares(for: CGRect(x: 0, y: 0, width: 1000, height: 800), radius: 10)
        for square in squares {
            let side = square.side
            let centre = square.arcCentre
            let ends = [square.arcStartAngle, square.arcStartAngle + 90].map { degrees in
                let radians = degrees * .pi / 180
                return CGPoint(x: centre.x + side * cos(radians), y: centre.y + side * sin(radians))
            }
            // Each end lies on an edge of the square that is also a display edge: it shares the
            // outer corner's x or y, and is a side away from it along the other axis.
            for end in ends {
                let onVerticalEdge = abs(end.x - square.outerCorner.x) < 1e-9
                let onHorizontalEdge = abs(end.y - square.outerCorner.y) < 1e-9
                #expect(onVerticalEdge != onHorizontalEdge)
            }
        }
    }

    @Test("The outer corner is painted, the inner corner and the arc's inside are not")
    func paintedArea() {
        for square in Geometry.squares(for: CGRect(x: 0, y: 0, width: 1000, height: 800), radius: 10) {
            #expect(square.isPainted(square.outerCorner))
            #expect(!square.isPainted(square.arcCentre))
            // Halfway along the diagonal is inside the circle (distance about 7.07 < 10).
            let middle = CGPoint(x: 5, y: 5)
            #expect(!square.isPainted(middle))
            // Points outside the square are never painted.
            #expect(!square.isPainted(CGPoint(x: -1, y: -1)))
            #expect(!square.isPainted(CGPoint(x: 11, y: 11)))
        }
        let bottomLeft = Geometry.squares(for: CGRect(x: 0, y: 0, width: 1000, height: 800), radius: 10)[0]
        // Near the outer corner, outside the circle: painted.
        #expect(bottomLeft.isPainted(CGPoint(x: 1, y: 1)))
        // On the display edge the arc touches, at the tangent point: not painted.
        #expect(!bottomLeft.isPainted(CGPoint(x: 0, y: 10)))
        #expect(!bottomLeft.isPainted(CGPoint(x: 10, y: 0)))
    }

    @Test("The radius never exceeds half the shorter side; no usable radius gives no squares")
    func radiusLimits() {
        let small = CGRect(x: 0, y: 0, width: 30, height: 20)
        #expect(Geometry.usableRadius(24, for: small) == 10)
        #expect(Geometry.squares(for: small, radius: 24).allSatisfy { $0.side == 10 })
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        #expect(Geometry.squares(for: frame, radius: 0).isEmpty)
        #expect(Geometry.squares(for: frame, radius: -4).isEmpty)
        #expect(Geometry.squares(for: frame, radius: .nan).isEmpty)
        #expect(Geometry.squares(for: frame, radius: .infinity).isEmpty)
        #expect(Geometry.squares(for: .zero, radius: 10).isEmpty)
    }
}
