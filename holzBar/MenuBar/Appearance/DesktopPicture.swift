//
//  DesktopPicture.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import ImageIO
import OSLog

/// The desktop picture under a display's menu bar, read from its file.
///
/// A menu bar shape draws the wallpaper beside the shape. holzBar used to capture the
/// wallpaper window for it, which needs Screen Recording and, on macOS 27, lights the
/// screen-recording indicator on every update. The picture is read from the file macOS
/// shows instead (`NSWorkspace.desktopImageURL(for:)`), laid out as the desktop lays it
/// out, and the strip under the menu bar is cut from it. A moving (aerial) wallpaper has no
/// such file; then there is no strip.
@MainActor
enum DesktopPicture {
    /// How the desktop lays a picture out on a screen.
    private nonisolated struct Layout: Sendable, Equatable {
        /// The picture's file.
        let url: URL
        /// When the file was last changed, so a rewritten file is read again.
        let modificationDate: Date?
        /// The screen's size, in points.
        let screenSize: CGSize
        /// The screen's scale factor.
        let scale: CGFloat
        /// The height of the strip under the menu bar, in points.
        let stripHeight: CGFloat
        /// `NSImageScaling` raw value.
        let scaling: UInt
        /// Whether a proportionally scaled picture fills the screen and is clipped.
        let allowsClipping: Bool
        /// The colour around a picture that does not fill the screen: sRGB red, green, blue
        /// and alpha.
        let fillComponents: [CGFloat]?
        /// Whether the system appearance is dark, which picks the dark image of a dynamic picture.
        let isDark: Bool
    }

    /// A strip handed from the decoding queue to the main actor. Nothing else holds the
    /// image, so it crosses the boundary once.
    private nonisolated struct DecodedStrip: @unchecked Sendable {
        let image: CGImage?
    }

    /// The decoding queue: a large picture takes a moment to decode, off the main thread.
    private nonisolated static let queue = DispatchQueue(label: "com.holzcloud.holzBar.DesktopPicture", qos: .utility)

    /// The last strip of each display, with the layout it was made for.
    private static var cache = [CGDirectDisplayID: (layout: Layout, strip: CGImage)]()

    /// The decode under way for each display, with the layout it is made for.
    private static var decodes = [CGDirectDisplayID: (layout: Layout, task: Task<DecodedStrip, Never>)]()

    /// The displays whose strip the clock cover keeps, on macOS 27.
    private static var clockCoverDisplays = Set<CGDirectDisplayID>()

    private static let logger = Logger(category: "DesktopPicture")

    /// Returns the strip of the desktop picture under the menu bar of the given screen, or
    /// `nil` when the picture cannot be read from a file (a moving wallpaper).
    ///
    /// Callers that ask for one display and layout while its decode runs share that decode.
    /// A decode overtaken by a change hands its result to its callers, but leaves the cache
    /// alone.
    ///
    /// - Parameters:
    ///   - screen: The screen.
    ///   - height: The height of the menu bar, in points.
    ///   - keptForClockCover: Whether the display's strip stays when no overlay panel uses the
    ///     wallpaper, until the display goes.
    static func strip(for screen: NSScreen, height: CGFloat, keptForClockCover: Bool = false) async -> CGImage? {
        guard let layout = layout(for: screen, height: height) else {
            return nil
        }
        let displayID = screen.displayID
        if keptForClockCover {
            clockCoverDisplays.insert(displayID)
        }
        if let cached = cache[displayID], cached.layout == layout {
            return cached.strip
        }
        if let decode = decodes[displayID], decode.layout == layout {
            return await decode.task.value.image
        }
        let task = Task {
            await withCheckedContinuation { (continuation: CheckedContinuation<DecodedStrip, Never>) in
                queue.async {
                    continuation.resume(returning: DecodedStrip(image: makeStrip(layout: layout)))
                }
            }
        }
        decodes[displayID] = (layout, task)
        let strip = await task.value.image
        // A change during the decode removed the entry, or a newer decode took its place.
        if decodes[displayID]?.task == task {
            decodes[displayID] = nil
            if let strip {
                cache[displayID] = (layout, strip)
            } else {
                cache[displayID] = nil
                logger.debug("The desktop picture could not be read from its file")
            }
        }
        return strip
    }

    /// The dominant colors of the desktop picture under the menu bar of the given screen,
    /// for the "Follow Wallpaper" tint, or `nil` when the picture cannot be read from a
    /// file. Read from the same strip, with no capture.
    static func dominantColors(for screen: NSScreen, height: CGFloat) async -> WallpaperColors? {
        guard let strip = await strip(for: screen, height: height) else {
            return nil
        }
        let decoded = DecodedStrip(image: strip)
        return await withCheckedContinuation { (continuation: CheckedContinuation<WallpaperColors?, Never>) in
            queue.async {
                continuation.resume(returning: decoded.image.map(sampleColors))
            }
        }
    }

    /// Samples the strip on a small grid and derives its palette. Runs on ``queue``.
    private nonisolated static func sampleColors(_ image: CGImage) -> WallpaperColors {
        let width = 64
        let height = 4
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let samples = pixels.withUnsafeMutableBytes { buffer -> [WallpaperColors.Pixel] in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return []
            }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            var result: [WallpaperColors.Pixel] = []
            result.reserveCapacity(width * height)
            for index in stride(from: 0, to: buffer.count, by: 4) {
                let red = Double(buffer[index]) / 255
                let green = Double(buffer[index + 1]) / 255
                let blue = Double(buffer[index + 2]) / 255
                result.append(WallpaperColors.Pixel(red: red, green: green, blue: blue))
            }
            return result
        }
        return WallpaperColors.extracting(from: samples)
    }

    /// The strip for the given screen from the last read, when the picture has not changed
    /// since; it never decodes, so it can be used where no wait is allowed.
    static func cachedStrip(for screen: NSScreen, height: CGFloat) -> CGImage? {
        guard
            let layout = layout(for: screen, height: height),
            let cached = cache[screen.displayID],
            cached.layout == layout
        else {
            return nil
        }
        return cached.strip
    }

    /// Whether the desktop picture of the given screen can be read from its file.
    ///
    /// Reads only the file's header.
    static func isReadable(on screen: NSScreen) -> Bool {
        guard
            let url = NSWorkspace.shared.desktopImageURL(for: screen),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else {
            return false
        }
        return CGImageSourceGetCount(source) > 0
    }

    /// Forgets the strips, so the next request reads the pictures again.
    static func invalidate() {
        cache.removeAll()
        decodes.removeAll()
    }

    /// Drops the strips, and the decodes under way, of every display not in the given set, so
    /// a display that is gone leaves nothing behind. The strips of the given displays stay.
    static func prune(keepingDisplays displays: Set<CGDirectDisplayID>) {
        cache = cache.filter { displays.contains($0.key) }
        decodes = decodes.filter { displays.contains($0.key) }
        clockCoverDisplays.formIntersection(displays)
    }

    /// Releases the strips of the overlay panels, when none draws or follows the wallpaper.
    ///
    /// The clock cover's strips stay, because it draws only a strip already decoded at the
    /// moment of a click. A decode under way for a dropped display hands its result to its
    /// callers and writes nothing.
    static func releaseOverlayStrips() {
        prune(keepingDisplays: clockCoverDisplays)
    }

    // MARK: Private

    /// How the desktop shows its picture on the given screen.
    private static func layout(for screen: NSScreen, height: CGFloat) -> Layout? {
        let workspace = NSWorkspace.shared
        guard let url = workspace.desktopImageURL(for: screen), url.isFileURL else {
            return nil
        }
        let options = workspace.desktopImageOptions(for: screen) ?? [:]
        let scaling = (options[.imageScaling] as? NSNumber)?.uintValue ?? NSImageScaling.scaleProportionallyUpOrDown.rawValue
        let allowsClipping = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        let fillComponents = (options[.fillColor] as? NSColor)?.usingColorSpace(.sRGB).map { color in
            [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
        }
        let modificationDate = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return Layout(
            url: url,
            modificationDate: modificationDate,
            screenSize: screen.frame.size,
            scale: screen.backingScaleFactor,
            stripHeight: height,
            scaling: scaling,
            allowsClipping: allowsClipping,
            fillComponents: fillComponents,
            isDark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        )
    }

    /// The index of the image of a dynamic (light and dark) picture to show, from the picture's
    /// own metadata; the first image when it has none or the appearance is light.
    private nonisolated static func imageIndex(in source: CGImageSource, isDark: Bool) -> Int {
        guard
            isDark,
            let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
            let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "apple_desktop:apr" as CFString),
            let encoded = CGImageMetadataTagCopyValue(tag) as? String,
            let data = Data(base64Encoded: encoded),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let index = plist["d"] as? Int,
            index >= 0,
            index < CGImageSourceGetCount(source)
        else {
            return 0
        }
        return index
    }

    /// Decodes the picture and cuts the strip under the menu bar. Runs on ``queue``.
    ///
    /// The decoded picture is released when the strip is made: only the strip stays.
    private nonisolated static func makeStrip(layout: Layout) -> CGImage? {
        autoreleasepool { () -> CGImage? in
            let pixelWidth = Int((layout.screenSize.width * layout.scale).rounded())
            let pixelHeight = Int((layout.stripHeight * layout.scale).rounded())
            guard
                pixelWidth > 0,
                pixelHeight > 0,
                let source = CGImageSourceCreateWithURL(layout.url as CFURL, nil),
                CGImageSourceGetCount(source) > 0
            else {
                return nil
            }
            // A thumbnail no larger than the picture is drawn: a huge picture is never decoded
            // in full. A dynamic HEIC wallpaper gives the image of the current appearance.
            let index = imageIndex(in: source, isDark: layout.isDark)
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: decodePixelSize(pictureSize: pictureSize(of: source, at: index), layout: layout),
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary) else {
                return nil
            }
            let imageRect = pictureRect(imageSize: CGSize(width: image.width, height: image.height), layout: layout)

            guard let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else {
                return nil
            }
            context.interpolationQuality = .medium
            if let fill = layout.fillComponents, fill.count == 4 {
                context.setFillColor(CGColor(srgbRed: fill[0], green: fill[1], blue: fill[2], alpha: fill[3]))
                context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            }
            // The context covers the top of the screen; its origin is at the bottom left.
            let scale = layout.scale
            let drawRect = CGRect(
                x: imageRect.minX * scale,
                y: CGFloat(pixelHeight) - imageRect.maxY * scale,
                width: imageRect.width * scale,
                height: imageRect.height * scale
            )
            context.draw(image, in: drawRect)
            return context.makeImage()
        }
    }

    /// The picture's size in pixels from its header, turned as the thumbnail's transform turns
    /// it, or `nil` when the header names none.
    private nonisolated static func pictureSize(of source: CGImageSource, at index: Int) -> CGSize? {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0,
            height > 0
        else {
            return nil
        }
        // The orientations 5 to 8 turn the picture by a quarter.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation)
            ? CGSize(width: height, height: width)
            : CGSize(width: width, height: height)
    }

    /// The longest side, in pixels, the picture is decoded with: no larger than the desktop
    /// draws it, and never larger than the screen's longest side.
    ///
    /// An unscaled picture gets the size of a thumbnail no larger than the screen, a picture
    /// scaled down in proportion the size it fits the screen in. The scaling modes depend on
    /// its aspect ratio only, so it is drawn where it was. It is not decoded any smaller: the
    /// strip is cut from the picture as drawn and would look blurrier than the desktop.
    private nonisolated static func decodePixelSize(pictureSize: CGSize?, layout: Layout) -> Int {
        let screenMaximum = (max(layout.screenSize.width, layout.screenSize.height) * layout.scale).rounded()
        guard let pictureSize else {
            return Int(screenMaximum)
        }
        // The layout is taken from a thumbnail no larger than the screen, never enlarged.
        let reduction = min(1, screenMaximum / max(pictureSize.width, pictureSize.height))
        let thumbnailSize = CGSize(width: pictureSize.width * reduction, height: pictureSize.height * reduction)
        let drawn = pictureRect(imageSize: thumbnailSize, layout: layout)
        return Int(min(screenMaximum, (max(drawn.width, drawn.height) * layout.scale).rounded(.up)))
    }

    /// Where the desktop puts a picture of the given size, in points from the screen's
    /// top-left corner.
    private nonisolated static func pictureRect(imageSize: CGSize, layout: Layout) -> CGRect {
        let screen = layout.screenSize
        // The decoded pixels stand for the picture at its natural size in points.
        let naturalSize = CGSize(width: imageSize.width / layout.scale, height: imageSize.height / layout.scale)
        guard naturalSize.width > 0, naturalSize.height > 0 else {
            return CGRect(origin: .zero, size: screen)
        }
        func centred(_ size: CGSize) -> CGRect {
            CGRect(x: (screen.width - size.width) / 2, y: (screen.height - size.height) / 2, width: size.width, height: size.height)
        }
        let widthRatio = screen.width / naturalSize.width
        let heightRatio = screen.height / naturalSize.height
        switch NSImageScaling(rawValue: layout.scaling) {
        case .scaleAxesIndependently:
            return CGRect(origin: .zero, size: screen)
        case .scaleNone:
            return centred(naturalSize)
        case .scaleProportionallyDown:
            let ratio = min(1, min(widthRatio, heightRatio))
            return centred(CGSize(width: naturalSize.width * ratio, height: naturalSize.height * ratio))
        default:
            // Fill the screen (clipping) or fit inside it.
            let ratio = layout.allowsClipping ? max(widthRatio, heightRatio) : min(widthRatio, heightRatio)
            return centred(CGSize(width: naturalSize.width * ratio, height: naturalSize.height * ratio))
        }
    }
}
