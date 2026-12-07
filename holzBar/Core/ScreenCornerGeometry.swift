//
//  ScreenCornerGeometry.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

// On macOS the geometry members of CGRect and CGPoint live in CoreGraphics, which the app's
// member import visibility requires; on Linux Foundation provides them.
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the rounded screen corners go and what each of them paints.
///
/// Each display gets one square per corner, as wide as the radius, sitting in the corner of the
/// display's full frame. Inside a square, the part outside a quarter circle is painted black; the
/// circle's centre is the square's corner that points into the display, and its radius is the
/// square's side, so the arc touches both display edges and looks like a rounded display corner.
///
/// All frames are in AppKit's screen coordinates, with the origin at the bottom left.
nonisolated enum ScreenCornerGeometry {
    /// A corner of a display.
    enum Corner: CaseIterable, Sendable {
        case bottomLeft
        case bottomRight
        case topLeft
        case topRight
    }

    /// One corner square of a display.
    struct Square: Equatable, Sendable {
        /// The corner of the display the square sits in.
        let corner: Corner

        /// The square's frame in screen coordinates.
        let frame: CGRect

        /// The length of the square's side, which is also the radius of the corner.
        var side: CGFloat {
            frame.width
        }

        /// The square's corner that coincides with the display's corner, in the square's own
        /// coordinates (origin at its bottom left).
        var outerCorner: CGPoint {
            switch corner {
            case .bottomLeft: CGPoint(x: 0, y: 0)
            case .bottomRight: CGPoint(x: side, y: 0)
            case .topLeft: CGPoint(x: 0, y: side)
            case .topRight: CGPoint(x: side, y: side)
            }
        }

        /// The centre of the quarter circle: the square's corner opposite the outer corner, in
        /// the square's own coordinates.
        var arcCentre: CGPoint {
            CGPoint(x: side - outerCorner.x, y: side - outerCorner.y)
        }

        /// The angle, in degrees, at which the quarter circle starts; it runs 90 degrees
        /// counter-clockwise from there, from one display edge to the other.
        var arcStartAngle: CGFloat {
            switch corner {
            case .bottomLeft: 180
            case .bottomRight: 270
            case .topRight: 0
            case .topLeft: 90
            }
        }

        /// Whether the point, in the square's own coordinates, lies in the painted part: inside
        /// the square and farther from the arc's centre than the radius.
        func isPainted(_ point: CGPoint) -> Bool {
            guard point.x >= 0, point.y >= 0, point.x <= side, point.y <= side else {
                return false
            }
            let dx = point.x - arcCentre.x
            let dy = point.y - arcCentre.y
            return dx * dx + dy * dy > side * side
        }
    }

    /// The radius to use on a display: the requested one, but never more than half the
    /// display's shorter side, so two corners never overlap.
    ///
    /// - Returns: `nil` for a radius or frame that is not a positive, finite size.
    static func usableRadius(_ radius: Double, for screenFrame: CGRect) -> CGFloat? {
        let limit = min(screenFrame.width, screenFrame.height) / 2
        guard radius.isFinite, radius > 0, limit.isFinite, limit > 0 else {
            return nil
        }
        return min(CGFloat(radius), limit)
    }

    /// The four corner squares of a display.
    ///
    /// - Parameters:
    ///   - screenFrame: The display's full frame (not the visible frame) in screen coordinates.
    ///   - radius: The corner radius in points.
    /// - Returns: One square per corner, in the order of ``Corner/allCases``, or none when
    ///   ``usableRadius(_:for:)`` finds no usable radius.
    static func squares(for screenFrame: CGRect, radius: Double) -> [Square] {
        guard let side = usableRadius(radius, for: screenFrame) else {
            return []
        }
        return Corner.allCases.map { corner in
            let x = switch corner {
            case .bottomLeft, .topLeft: screenFrame.minX
            case .bottomRight, .topRight: screenFrame.maxX - side
            }
            let y = switch corner {
            case .bottomLeft, .bottomRight: screenFrame.minY
            case .topLeft, .topRight: screenFrame.maxY - side
            }
            return Square(corner: corner, frame: CGRect(x: x, y: y, width: side, height: side))
        }
    }
}
