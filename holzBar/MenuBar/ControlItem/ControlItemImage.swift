//
//  ControlItemImage.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import ImageIO
import UniformTypeIdentifiers

/// A Codable image for a control item.
enum ControlItemImage: Codable, Hashable {
    /// An image created from drawing code built into the app.
    case builtin(_ name: ImageBuiltinName)
    /// A system symbol image.
    case symbol(_ name: String)
    /// An image in an asset catalog.
    case catalog(_ name: String)
    /// An image stored as data.
    case data(_ data: Data)

    /// A Cocoa representation of this image.
    @MainActor
    func nsImage(for appState: AppState) -> NSImage? {
        switch self {
        case .builtin(let name):
            return switch name {
            case .chevronLarge: StaticBuiltins.Chevron.large
            case .chevronSmall: StaticBuiltins.Chevron.small
            }
        case .symbol(let name):
            let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            image?.isTemplate = true
            return image
        case .catalog(let name):
            guard let originalImage = NSImage(named: name) else {
                return nil
            }
            let originalWidth = originalImage.size.width
            let originalHeight = originalImage.size.height
            let ratio = max(originalWidth / 25, originalHeight / 17)
            let newSize = CGSize(width: originalWidth / ratio, height: originalHeight / ratio)
            return originalImage.resized(to: newSize)
        case .data(let data):
            let decoded: CGImage
            if let last = Self.lastCustomIcon, last.data == data {
                decoded = last.image
            } else if let icon = Self.bitmapCGImage(from: data) {
                Self.lastCustomIcon = (data, icon)
                decoded = icon
            } else {
                return nil
            }
            // A new image for every call, so the template setting applies each time.
            let image = NSImage(cgImage: decoded, size: .zero)
            image.isTemplate = appState.settings.general.customHolzBarIconIsTemplate
            return image
        }
    }
}

// MARK: - Custom Icon Data

extension ControlItemImage {
    /// The last custom icon decoded, with its data, so an icon update does not decode it again.
    @MainActor private static var lastCustomIcon: (data: Data, image: CGImage)?

    /// The image of a custom icon's data (``bitmapCGImage(from:)``).
    nonisolated static func bitmapImage(from data: Data) -> NSImage? {
        // A zero size takes the image's pixel size; the control item scales it to fit.
        bitmapCGImage(from: data).map { NSImage(cgImage: $0, size: .zero) }
    }

    /// Decodes the data of a custom icon, only as a bitmap (`CustomIconData`), at no more
    /// than `CustomIconData.storedPixelSize` pixels in either direction. ImageIO never
    /// scales up, so a smaller icon keeps its size.
    ///
    /// The data comes from the settings, which an imported file can
    /// set. Unlike `NSImage(data:)`, which tries every parser AppKit has (PDF, EPS, SVG,
    /// …), this decodes the first image with ImageIO, and only when its format is one of
    /// the allowed bitmap formats and its byte and pixel sizes are within the limits.
    nonisolated static func bitmapCGImage(from data: Data) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithData(data as CFData, options),
            CustomIconData.accepts(typeIdentifier: CGImageSourceGetType(source) as String?, byteCount: data.count),
            CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            CustomIconData.accepts(pixelWidth: width, pixelHeight: height)
        else {
            return nil
        }
        // Without the orientation transform, so the icon is oriented as it is stored.
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: CustomIconData.storedPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }

    /// The image the user chose for a custom icon, scaled to at most
    /// `CustomIconData.storedPixelSize` pixels and encoded as PNG, the form it is stored in.
    ///
    /// The user chose the file, so any format ImageIO reads is accepted here; what is stored
    /// is always a PNG, the format ``bitmapCGImage(from:)`` decodes at launch. `@concurrent`
    /// runs it on the concurrent pool, off the main actor.
    @concurrent
    nonisolated static func customIconPNG(from data: Data) async -> Data? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithData(data as CFData, options),
            CGImageSourceGetCount(source) > 0
        else {
            return nil
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: CustomIconData.storedPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return output as Data
    }
}

extension ControlItemImage {
    /// A name for an image that is created from drawing code in the app.
    enum ImageBuiltinName: Codable, Hashable {
        /// A large chevron.
        case chevronLarge
        /// A small chevron.
        case chevronSmall
    }
}

extension ControlItemImage {
    /// A namespace for static builtin images.
    ///
    /// - Note: We use the static properties `large` and `small` to avoid repeatedly
    ///   executing code every time ``nsImage(for:)`` is called.
    private enum StaticBuiltins {
        /// A namespace for static builtin chevron images.
        enum Chevron {
            /// Creates a chevron image with the given size and line width.
            private static func chevron(size: CGSize, lineWidth: CGFloat) -> NSImage {
                let image = NSImage(size: size, flipped: false) { bounds in
                    let insetBounds = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
                    let path = NSBezierPath()
                    path.move(to: CGPoint(x: (insetBounds.midX + insetBounds.maxX) / 2, y: insetBounds.maxY))
                    path.line(to: CGPoint(x: (insetBounds.minX + insetBounds.midX) / 2, y: insetBounds.midY))
                    path.line(to: CGPoint(x: (insetBounds.midX + insetBounds.maxX) / 2, y: insetBounds.minY))
                    path.lineWidth = lineWidth
                    path.lineCapStyle = .butt
                    NSColor.black.setStroke()
                    path.stroke()
                    return true
                }
                image.isTemplate = true
                return image
            }

            /// A large chevron.
            static let large = chevron(size: CGSize(width: 12, height: 12), lineWidth: 2)

            /// A small chevron.
            static let small = chevron(size: CGSize(width: 9, height: 9), lineWidth: 2)
        }
    }
}
