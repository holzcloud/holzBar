//
//  Extensions.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

// MARK: - Bundle

nonisolated extension Bundle {
    /// The bundle's copyright string.
    ///
    /// This accessor checks the bundle's `Info.plist` for a string value associated
    /// with the "NSHumanReadableCopyright" key. If a valid value cannot be found for
    /// the key, this accessor returns `nil`.
    var copyrightString: String? {
        object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
    }

    /// The bundle's display name.
    ///
    /// This accessor checks the bundle's `Info.plist` for a string value associated
    /// with the "CFBundleDisplayName" key. If a valid value cannot be found for the
    /// key, the same check is performed for the "CFBundleName" key. If a valid value
    /// cannot be found for either key, this accessor returns `nil`.
    var displayName: String? {
        object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ??
        object(forInfoDictionaryKey: "CFBundleName") as? String
    }

    /// The bundle's version string.
    ///
    /// This accessor checks the bundle's `Info.plist` for a string value associated
    /// with the "CFBundleShortVersionString" key. If a valid value cannot be found
    /// for the key, this accessor returns `nil`.
    var versionString: String? {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// The bundle's build string.
    ///
    /// This accessor checks the bundle's `Info.plist` for a string value associated
    /// with the "CFBundleVersion" key. If a valid value cannot be found for the key,
    /// this accessor returns `nil`.
    var buildString: String? {
        object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }
}

// MARK: - CGColor

nonisolated extension CGColor {
    /// The brightness of the color.
    var brightness: CGFloat? {
        guard
            let rgb = converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil),
            let components = rgb.components
        else {
            return nil
        }
        // Algorithm from http://www.w3.org/WAI/ER/WD-AERT/#color-contrast
        return ((components[0] * 299) + (components[1] * 587) + (components[2] * 114)) / 1000
    }
}

// MARK: - CGImage

nonisolated extension CGImage {

    // MARK: Color Averaging

    /// Options that effect how colors are processed when computing
    /// an average color.
    struct ColorAveragingOption: OptionSet {
        let rawValue: Int

        /// Includes the alpha component in the resulting average.
        static let ignoreAlpha = ColorAveragingOption(rawValue: 1 << 0)
    }

    /// Computes and returns the average color of the image.
    ///
    /// - Parameters:
    ///   - colorSpace: The color space used to process the colors in the image.
    ///     The returned color also uses this color space. Must be an RGB color
    ///     space, or this parameter is ignored.
    ///   - alphaThreshold: An alpha value below which pixels should be ignored.
    ///     Pixels with an alpha component greater than or equal to this value
    ///     contribute to the average.
    ///   - option: Options for computing the color.
    func averageColor(using colorSpace: CGColorSpace? = nil, alphaThreshold: CGFloat = 0.5, option: ColorAveragingOption = []) -> CGColor? {
        func createPixelData(width: Int, height: Int, colorSpace: CGColorSpace) -> [UInt32]? {
            guard width > 0 && height > 0 else {
                return nil
            }
            var data = [UInt32](repeating: 0, count: width * height)
            guard let context = CGContext(
                data: &data,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(alpha: .premultipliedFirst, byteOrder: .order32Little)
            ) else {
                return nil
            }
            context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
            return data
        }

        func computeComponent(pixel: UInt32, shift: UInt32) -> UInt64 {
            UInt64((pixel >> shift) & 255)
        }

        let colorSpace: CGColorSpace = {
            if let colorSpace, colorSpace.model == .rgb {
                return colorSpace
            }
            if let colorSpace = self.colorSpace, colorSpace.model == .rgb {
                return colorSpace
            }
            if let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) {
                return colorSpace
            }
            return CGColorSpaceCreateDeviceRGB()
        }()

        // Resize the image for better performance.
        let width = min(width, 10)
        let height = min(height, 10)

        guard let pixelData = createPixelData(width: width, height: height, colorSpace: colorSpace) else {
            return nil
        }

        // Convert the alpha threshold to a valid component for comparison.
        let alphaThreshold = UInt64((alphaThreshold.clamped(to: 0...1) * 255).rounded(.toNearestOrAwayFromZero))

        var count = UInt64(width * height)
        var totals: (r: UInt64, g: UInt64, b: UInt64, a: UInt64) = (0, 0, 0, 0)

        for column in 0..<width {
            for row in 0..<height {
                let pixel = pixelData[(row * width) + column]

                // Check alpha before computing other components.
                let alpha = computeComponent(pixel: pixel, shift: 24)

                guard alpha >= alphaThreshold else {
                    count -= 1 // Don't include this pixel.
                    continue
                }

                totals.r += computeComponent(pixel: pixel, shift: 16)
                totals.g += computeComponent(pixel: pixel, shift: 8)
                totals.b += computeComponent(pixel: pixel, shift: 0)
                totals.a += alpha
            }
        }

        // Components are currently in integer format (0 to 255), but need
        // to be converted to floating point (0 to 1). Makes more sense to
        // scale the count up to match the components, rather than scale
        // the components down to match the count.
        let scaledCount = CGFloat(count * 255)

        var components: [CGFloat] = [
            CGFloat(totals.r) / scaledCount,
            CGFloat(totals.g) / scaledCount,
            CGFloat(totals.b) / scaledCount,
            option.contains(.ignoreAlpha) ? 1 : CGFloat(totals.a) / scaledCount,
        ]

        return CGColor(colorSpace: colorSpace, components: &components)
    }

    // MARK: Transparency Trimming

    /// A context for handling transparency data in an image.
    private struct TransparencyContext: ~Copyable {
        private let image: CGImage
        private let alphaThreshold: CGFloat
        private let cgContext: CGContext
        private let data: UnsafeMutableRawPointer
        private let zeroByteBlock: UnsafeMutableRawPointer
        private let rowRange: Range<Int>
        private let columnRange: Range<Int>

        /// Creates a context with the given image and alpha threshold.
        ///
        /// - Parameters:
        ///   - image: The image to form a context around.
        ///   - alphaThreshold: The maximum alpha value to consider transparent.
        init?(image: CGImage, alphaThreshold: CGFloat) {
            guard
                image.width > 0,
                image.height > 0,
                alphaThreshold < 1,
                let cgContext = CGContext(
                    data: nil,
                    width: image.width,
                    height: image.height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGBitmapInfo(alpha: .alphaOnly)
                ),
                let data = cgContext.data,
                let zeroByteBlock = calloc(image.width, MemoryLayout<UInt8>.size)
            else {
                return nil
            }

            let size = CGSize(width: image.width, height: image.height)
            cgContext.draw(image, in: CGRect(origin: .zero, size: size))

            self.image = image
            self.alphaThreshold = alphaThreshold
            self.cgContext = cgContext
            self.data = data
            self.zeroByteBlock = zeroByteBlock
            self.rowRange = 0..<image.height
            self.columnRange = 0..<image.width
        }

        deinit {
            free(zeroByteBlock)
        }

        /// Returns an image derived from the context's image that has been
        /// trimmed of transparency around the given edges.
        func trim(around edges: Set<CGRectEdge>) -> CGImage? {
            guard !edges.isEmpty else {
                return image // Nothing to trim.
            }

            guard
                let minXInset = inset(for: .minXEdge, in: edges),
                let minYInset = inset(for: .minYEdge, in: edges),
                let maxXInset = inset(for: .maxXEdge, in: edges),
                let maxYInset = inset(for: .maxYEdge, in: edges)
            else {
                return nil
            }

            guard (minXInset, minYInset, maxXInset, maxYInset) != (0, 0, 0, 0) else {
                return image // Already trimmed.
            }

            let insetRect = CGRect(
                x: minXInset,
                y: minYInset,
                width: max(image.width - (minXInset + maxXInset), 0),
                height: max(image.height - (minYInset + maxYInset), 0)
            )

            return image.cropping(to: insetRect)
        }

        /// Returns a Boolean value that indicates whether the context's
        /// image is transparent.
        func isTransparent() -> Bool {
            rowRange.allSatisfy { row in
                isRowTransparent(row: row)
            }
        }

        private func inset(for edge: CGRectEdge, in edges: Set<CGRectEdge>) -> Int? {
            guard edges.contains(edge) else {
                return 0
            }
            return switch edge {
            case .minXEdge:
                firstOpaqueColumn(in: columnRange)
            case .minYEdge:
                firstOpaqueRow(in: rowRange)
            case .maxXEdge:
                firstOpaqueColumn(in: columnRange.reversed()).map { (image.width - 1) - $0 }
            case .maxYEdge:
                firstOpaqueRow(in: rowRange.reversed()).map { (image.height - 1) - $0 }
            }
        }

        private func isPixelOpaque(row: Int, column: Int) -> Bool {
            let rawAlpha = data.load(
                fromByteOffset: (row * cgContext.bytesPerRow) + column,
                as: UInt8.self
            )
            let convertedAlpha = CGFloat(rawAlpha) / 255
            return convertedAlpha > alphaThreshold
        }

        private func isRowTransparent(row: Int) -> Bool {
            // Use memcmp to efficiently check the entire row for zeroed out alpha.
            if memcmp(data + (row * cgContext.bytesPerRow), zeroByteBlock, image.width) == 0 {
                return true
            }
            // Avoid checking individual pixels if we can.
            if alphaThreshold == 0 {
                return false
            }
            // Check each pixel in the row until we find one that is opaque.
            return !columnRange.contains { column in
                isPixelOpaque(row: row, column: column)
            }
        }

        private func firstOpaqueRow(in rowRange: some Sequence<Int>) -> Int? {
            rowRange.first { row in
                !isRowTransparent(row: row)
            }
        }

        private func firstOpaqueColumn(in columnRange: some Sequence<Int>) -> Int? {
            columnRange.first { column in
                rowRange.contains { row in
                    isPixelOpaque(row: row, column: column)
                }
            }
        }
    }

    /// Returns an image that has been trimmed of transparency around the
    /// given edges.
    ///
    /// Each edge is trimmed up to the first row or column containing pixels
    /// with an alpha component above the specified threshold.
    ///
    /// - Parameters:
    ///   - edges: A set of edges to trim from around the image.
    ///   - alphaThreshold: The maximum alpha value to consider transparent.
    func trimmingTransparency(
        around edges: Set<CGRectEdge> = [.minXEdge, .minYEdge, .maxXEdge, .maxYEdge],
        alphaThreshold: CGFloat = 0
    ) -> CGImage? {
        guard let context = TransparencyContext(image: self, alphaThreshold: alphaThreshold) else {
            return self
        }
        return context.trim(around: edges)
    }

    /// Returns a Boolean value that indicates whether the image is transparent.
    ///
    /// - Parameter alphaThreshold: The maximum alpha value to consider transparent.
    func isTransparent(alphaThreshold: CGFloat = 0) -> Bool {
        guard let context = TransparencyContext(image: self, alphaThreshold: alphaThreshold) else {
            return false
        }
        return context.isTransparent()
    }
}

// MARK: - Collection where Element == MenuBarItem

nonisolated extension Collection where Element == MenuBarItem {
    /// Returns the first index where the menu bar item matching the specified
    /// tag appears in the collection.
    func firstIndex(matching tag: MenuBarItemTag) -> Index? {
        firstIndex { $0.tag == tag }
    }
}

// MARK: - Comparable

nonisolated extension Comparable {
    /// Returns a copy of this value, clamped to the given minimum
    /// and maximum limiting values.
    ///
    /// - Parameters:
    ///   - min: The minimum limiting value.
    ///   - max: The maximum limiting value.
    ///
    /// - Precondition: `min <= max`
    ///
    /// - Returns: The value nearest this value that is both greater
    ///   than or equal to `min` and less than or equal to `max`.
    func clamped(min: Self, max: Self) -> Self {
        precondition(min <= max, "Clamp requires min <= max")
        return Swift.min(Swift.max(self, min), max)
    }

    /// Returns a copy of this value, clamped to the given limiting
    /// range.
    ///
    /// - Parameter range: A range of values of this type, whose
    ///   lower and upper bounds represent the minimum and maximum
    ///   limiting values.
    ///
    /// - Returns: The value nearest this value that is both greater
    ///   than or equal to `range.lowerBound` and less than or equal
    ///   to `range.upperBound`.
    func clamped(to range: ClosedRange<Self>) -> Self {
        clamped(min: range.lowerBound, max: range.upperBound)
    }
}

// MARK: - DistributedNotificationCenter

nonisolated extension DistributedNotificationCenter {
    /// A notification posted whenever the system-wide interface theme changes.
    static let interfaceThemeChangedNotification = Notification.Name("AppleInterfaceThemeChangedNotification")
}

// MARK: - EdgeInsets

extension EdgeInsets {
    /// A copy of this instance with only the leading and trailing
    /// edges set.
    var horizontal: EdgeInsets {
        EdgeInsets(top: 0, leading: leading, bottom: 0, trailing: trailing)
    }

    /// A copy of this instance with only the top and bottom
    /// edges set.
    var vertical: EdgeInsets {
        EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0)
    }

    /// Creates an instance with all edges set to the given value.
    init(all: CGFloat) {
        self.init(top: all, leading: all, bottom: all, trailing: all)
    }
}

// MARK: - NSAlert

extension NSAlert {
    /// Shows the alert as a sheet on the given window, or as a dialog when there is no
    /// window to attach it to, and returns the button the user chose.
    ///
    /// Called from a task, `runModal()` would pause all other main-actor work until the
    /// alert closes, on macOS 27 even clicks on the clock, battery, Wi-Fi and Control
    /// Centre. A sheet starts no nested run loop, and the dialog starts from the main run
    /// loop through ``MainRunLoop``, where it lets main-actor work go on.
    ///
    /// - Parameter window: The window to attach the alert to. The alert is a sheet only
    ///   when the window is on screen and shows no other sheet.
    @discardableResult
    func present(attachedTo window: NSWindow? = nil) async -> NSApplication.ModalResponse {
        if let window, window.isVisible, !window.isMiniaturized, window.attachedSheet == nil {
            return await beginSheetModal(for: window)
        }
        return await MainRunLoop.run {
            self.runModal()
        }
    }
}

// MARK: - NSApplication

extension NSApplication {
    /// Returns the window with the given identifier.
    func window(withIdentifier identifier: String) -> NSWindow? {
        windows.first { $0.identifier?.rawValue == identifier }
    }
}

// MARK: - NSBezierPath

extension NSBezierPath {
    /// Draws a shadow in the shape of the path.
    ///
    /// - Parameters:
    ///   - color: The color of the drawn shadow.
    ///   - radius: The radius of the drawn shadow.
    func drawShadow(color: NSColor, radius: CGFloat) {
        guard let context = NSGraphicsContext.current else {
            return
        }

        let bounds = bounds.insetBy(dx: -radius, dy: -radius)

        let shadow = NSShadow()
        shadow.shadowBlurRadius = radius
        shadow.shadowColor = color

        // swiftlint:disable:next force_cast
        let path = copy() as! NSBezierPath

        context.saveGraphicsState()

        shadow.set()
        NSColor.black.set()
        bounds.clip()
        path.fill()

        context.restoreGraphicsState()
    }

    /// Returns a new path filled with regions in either this path or the
    /// given path.
    ///
    /// - Parameters:
    ///   - other: A path to union with this path.
    ///   - windingRule: The winding rule used to join the paths.
    func union(_ other: NSBezierPath, using windingRule: WindingRule = .evenOdd) -> NSBezierPath {
        let fillRule: CGPathFillRule = switch windingRule {
        case .nonZero: .winding
        case .evenOdd: .evenOdd
        @unknown default: fatalError("Unknown winding rule \(windingRule)")
        }
        return NSBezierPath(cgPath: cgPath.union(other.cgPath, using: fillRule))
    }
}

// MARK: - NSEvent

extension NSEvent {
    /// The modifier keys the user currently holds down.
    ///
    /// Unlike ``modifierFlags``, this leaves out flags that are set without
    /// a key being held, such as Caps Lock, Function and the numeric pad: it
    /// keeps only the four modifiers a hotkey can use (``Modifiers``).
    static var heldModifierFlags: ModifierFlags {
        Modifiers(nsEventFlags: modifierFlags).nsEventFlags
    }
}

// MARK: - NSImage

extension NSImage {
    /// Returns a new image that has been resized to the given size.
    ///
    /// - Note: This method retains the ``isTemplate`` property.
    ///
    /// - Parameter size: The size to resize the current image to.
    func resized(to size: CGSize) -> NSImage {
        let resizedImage = NSImage(size: size, flipped: false) { bounds in
            self.draw(in: bounds)
            return true
        }
        resizedImage.isTemplate = isTemplate
        return resizedImage
    }
}

// MARK: - NSScreen

extension NSScreen {
    /// The screen containing the mouse pointer.
    ///
    /// `NSMouseInRect`, not `CGRect.contains`: the pointer's location can be the top edge
    /// of the screen (`frame.maxY`), which `contains` excludes.
    static var screenWithMouse: NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
    }

    /// The screen with the active menu bar.
    static var screenWithActiveMenuBar: NSScreen? {
        guard let displayID = Bridging.getActiveMenuBarDisplayID() else {
            return nil
        }
        return screens.first { $0.displayID == displayID }
    }

    /// The display identifier of the screen.
    var displayID: CGDirectDisplayID {
        // Value and type are guaranteed here, so force casting is okay.
        // swiftlint:disable:next force_cast
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID
    }

    /// A Boolean value that indicates whether the screen has a notch.
    var hasNotch: Bool {
        safeAreaInsets.top != 0
    }

    /// The frame of the screen's notch, if it has one.
    var frameOfNotch: CGRect? {
        guard
            let auxiliaryTopLeftArea,
            let auxiliaryTopRightArea
        else {
            return nil
        }
        return CGRect(
            x: auxiliaryTopLeftArea.maxX,
            y: frame.maxY - safeAreaInsets.top,
            width: auxiliaryTopRightArea.minX - auxiliaryTopLeftArea.maxX,
            height: safeAreaInsets.top
        )
    }

    /// Returns the height of the menu bar on this screen.
    func getMenuBarHeight() -> CGFloat? {
        let menuBarWindow = WindowInfo.menuBarWindow(for: displayID)
        return menuBarWindow?.bounds.height
    }

    /// What reading the frame of the application menu on this screen needs to know, taken
    /// on the main actor so the read itself can run on another thread.
    var applicationMenuQuery: ApplicationMenuQuery {
        // The Accessibility API always returns the menu bar for the main screen. Long
        // application menus can reach past a notch, which makes the frame invalid for
        // every other screen, so on those the frame is dropped when it reaches the notch.
        var notchLimit: CGFloat?
        if
            let mainScreen = NSScreen.main,
            self != mainScreen,
            let notchedScreen = NSScreen.screens.first(where: { $0.hasNotch }),
            let leftArea = notchedScreen.auxiliaryTopLeftArea
        {
            notchLimit = leftArea.maxX
        }
        let menuBarWindow = WindowInfo.menuBarWindow(for: displayID)
        return ApplicationMenuQuery(
            displayID: displayID,
            menuBarOrigin: menuBarWindow?.bounds.origin,
            menuBarHeight: menuBarWindow?.bounds.height ?? NSStatusBar.system.thickness,
            notchLimit: notchLimit
        )
    }
}

// MARK: - ApplicationMenuQuery

/// A request for the frame of the application menu on one display.
nonisolated struct ApplicationMenuQuery: Sendable {
    /// The display to read the application menu of.
    let displayID: CGDirectDisplayID

    /// The origin of the display's menu bar window, or `nil` when it has none.
    let menuBarOrigin: CGPoint?

    /// The height of the display's menu bar.
    let menuBarHeight: CGFloat

    /// The width at which the frame reaches the notch of another screen (see
    /// `NSScreen.applicationMenuQuery`), or `nil` when that does not matter.
    let notchLimit: CGFloat?

    /// Returns whether the element at the origin of the display's menu bar window is a
    /// menu bar.
    ///
    /// - Important: This asks Accessibility and blocks; like ``readApplicationMenu()``
    ///   it must stay off the main thread.
    func hasValidMenuBar() -> Bool {
        guard let menuBarOrigin, let element = AXHelpers.element(at: menuBarOrigin) else {
            return false
        }
        AXHelpers.setMessagingTimeout(AXHelpers.applicationMenuTimeout, for: element)
        return AXHelpers.role(for: element) == kAXMenuBarRole
    }

    /// Reads the application menu on the display: its frame and the Apple menu's span.
    ///
    /// The Apple menu is the leftmost enabled menu among the children of the menu bar this
    /// read already asks for; it sits at the same distance from every display's left edge, so
    /// its span is relative to the left edge of the display that contains it. These are the
    /// Accessibility calls the read made before, there is no further request.
    ///
    /// - Important: This asks another application through Accessibility and blocks until it
    ///   answers or its messaging timeout (0.25 s) passes. It must stay off the main thread:
    ///   only `ApplicationMenuFrames` calls it, on its own queue, and everything else reads
    ///   that cache.
    func readApplicationMenu() -> ApplicationMenuRead {
        let displayBounds = CGDisplayBounds(displayID)

        guard let menuBar = AXHelpers.applicationMenuBar(in: displayBounds, menuBarHeight: menuBarHeight) else {
            return ApplicationMenuRead()
        }

        var applicationMenuFrame = CGRect.null
        var appleMenuFrame: CGRect?
        for child in AXHelpers.children(for: menuBar) {
            AXHelpers.setMessagingTimeout(AXHelpers.applicationMenuTimeout, for: child)
            if AXHelpers.isEnabled(child), let childFrame = AXHelpers.frame(for: child) {
                applicationMenuFrame = applicationMenuFrame.union(childFrame)
                if appleMenuFrame.map({ childFrame.minX < $0.minX }) ?? true {
                    appleMenuFrame = childFrame
                }
            }
        }

        var read = ApplicationMenuRead()
        if let appleMenuFrame, appleMenuFrame.width > 0 {
            read.appleMenuSpan = Self.span(of: appleMenuFrame, onDisplay: displayID)
        }

        if applicationMenuFrame.isNull || applicationMenuFrame.width <= 0 {
            return read
        }

        if let notchLimit, applicationMenuFrame.width >= notchLimit {
            return read
        }

        read.frame = applicationMenuFrame
        return read
    }

    /// The x span of the frame relative to the left edge of the display that contains its
    /// middle (the given display when none does).
    private static func span(of frame: CGRect, onDisplay displayID: CGDirectDisplayID) -> ClosedRange<Double> {
        var containing = CGDirectDisplayID()
        var count: UInt32 = 0
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        let status = CGGetDisplaysWithPoint(middle, 1, &containing, &count)
        let left = (status == .success && count > 0 ? CGDisplayBounds(containing) : CGDisplayBounds(displayID)).minX
        return Double(frame.minX - left)...Double(frame.maxX - left)
    }
}

/// What one read of the application menu found on a display.
nonisolated struct ApplicationMenuRead: Sendable {
    /// The frame of the application menu, or `nil` when there is none (or it reaches a notch).
    var frame: CGRect?

    /// The Apple menu's x span relative to the left edge of its display, or `nil` when the
    /// read found no Apple menu.
    var appleMenuSpan: ClosedRange<Double>?
}

// MARK: - NSStatusItem

extension NSStatusItem {
    /// Shows the given menu under the status item.
    func showMenu(_ menu: NSMenu) {
        let originalMenu = self.menu
        defer {
            self.menu = originalMenu
        }
        self.menu = menu
        button?.performClick(nil)
    }
}

// MARK: - RangeReplaceableCollection where Element: Hashable

nonisolated extension RangeReplaceableCollection where Element: Hashable {
    /// Returns a copy of the collection with duplicate values removed.
    func removingDuplicates() -> Self {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

// MARK: - RangeReplaceableCollection where Element == MenuBarItem

nonisolated extension RangeReplaceableCollection where Element == MenuBarItem {
    /// Removes and returns the first menu bar item that matches
    /// the specified tag.
    mutating func removeFirst(matching tag: MenuBarItemTag) -> MenuBarItem? {
        guard let index = firstIndex(matching: tag) else {
            return nil
        }
        return remove(at: index)
    }
}

// MARK: - Sequence where Element == MenuBarItem

nonisolated extension Sequence where Element == MenuBarItem {
    /// Returns the first menu bar item that matches the specified tag.
    func first(matching tag: MenuBarItemTag) -> MenuBarItem? {
        first { $0.tag == tag }
    }
}

// MARK: - String

nonisolated extension String {
    /// The translation of an English text that is a key of holzBar's String Catalog, for
    /// texts held as plain strings, such as those of `holzBar/Core`, which has no access to
    /// the app's resources.
    var localizedFromCatalog: String {
        Bundle.main.localizedString(forKey: self, value: nil, table: nil)
    }
}
