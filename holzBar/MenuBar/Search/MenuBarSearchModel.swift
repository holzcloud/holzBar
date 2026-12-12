//
//  MenuBarSearchModel.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import Observation

@MainActor
@Observable
final class MenuBarSearchModel {
    enum ItemID: Hashable {
        case header(MenuBarSection.Name)
        /// An item by its window: tags repeat (untitled items of one app), windows do not.
        case item(CGWindowID)
    }

    var searchText = ""
    var displayedItems = [SectionedListItem<ItemID>]()
    var selection: ItemID?

    /// The category the list is limited to; `nil` is All. It is not stored: it starts at All
    /// each time the panel opens.
    var selectedCategory: ItemCategory?

    /// The categories the items in the list fall into, in the order of the chips.
    var presentCategories = [ItemCategory]()

    /// Reads the facts the categories are worked out from. The panel makes a new one each time
    /// it opens, so what it learned about the applications is dropped with the panel.
    @ObservationIgnored var facts = ItemFactsReader()
    private(set) var averageColorInfo: MenuBarAverageColorInfo?

    /// The trimmed picture of each item, with the picture it was trimmed from. A picture that
    /// gave nothing to trim is remembered too, so it is not tried again in every body pass.
    @ObservationIgnored private var trimmedImages = [MenuBarItemTag: (source: CGImage, image: NSImage?)]()

    /// Observers of the panel's screen and visibility.
    @ObservationIgnored private var observations = [NSKeyValueObservation]()

    /// The panel whose colour is captured before macOS 27.
    @ObservationIgnored private weak var panel: MenuBarSearchPanel?

    /// The capture of the colour under way before macOS 27.
    @ObservationIgnored private var colorTask: Task<Void, Never>?

    func performSetup(with panel: MenuBarSearchPanel) {
        self.panel = panel
        // The colour follows the panel's screen while the panel is visible.
        let update: @Sendable (MenuBarSearchPanel) -> Void = { [weak self] panel in
            Task { @MainActor in
                guard panel.isVisible, let screen = panel.screen else {
                    return
                }
                self?.updateAverageColorInfo(for: screen)
            }
        }
        observations = [
            panel.observe(\.screen, options: [.initial, .new]) { panel, _ in
                update(panel)
            },
            panel.observe(\.isVisible, options: [.new]) { panel, _ in
                update(panel)
            },
        ]
    }

    /// The item's picture without its transparent sides, trimmed once per picture: the view
    /// asks for it in every body pass.
    func trimmedImage(for tag: MenuBarItemTag, captured: MenuBarItemImageCache.CapturedImage) -> NSImage? {
        if let held = trimmedImages[tag], held.source === captured.cgImage {
            return held.image
        }
        let image = captured.cgImage.trimmingTransparency(around: [.minXEdge, .maxXEdge]).map { trimmed in
            let size = CGSize(
                width: CGFloat(trimmed.width) / captured.scale,
                height: CGFloat(trimmed.height) / captured.scale
            )
            return NSImage(cgImage: trimmed, size: size)
        }
        trimmedImages[tag] = (captured.cgImage, image)
        return image
    }

    /// Lets go of the list, the categories, what was learned about the applications and the
    /// trimmed pictures: called when the panel closes. The typed text and the held colour
    /// stay.
    func releaseContent() {
        displayedItems = []
        presentCategories = []
        facts = ItemFactsReader()
        trimmedImages = [:]
        colorTask?.cancel()
    }

    private func updateAverageColorInfo(for screen: NSScreen) {
        // On macOS 27 a capture lights the recording indicator, so the search stands on the
        // flat colour of the bar, as the Shelf does.
        if #available(macOS 27.0, *) {
            setAverageColor(HolzBarShelfColorManager.flatColor27())
            return
        }

        // Nothing captures the screen before Screen Recording is granted.
        guard ScreenCapture.cachedCheckPermissions() else {
            return
        }

        // The capture runs off the main thread, so it does not hold up the first frame; the
        // colour held until now is drawn until it arrives. One capture runs at a time.
        guard colorTask == nil else {
            return
        }
        let displayID = screen.displayID
        colorTask = Task { [weak self] in
            let capture = await Self.captureColor(of: displayID)
            guard let self else {
                return
            }
            colorTask = nil
            // A panel closed meanwhile takes nothing from this capture.
            guard let panel, panel.isVisible, let screen = panel.screen else {
                return
            }
            // One that was closed and opened again, or moved to another display, asks anew.
            guard !Task.isCancelled, screen.displayID == displayID else {
                updateAverageColorInfo(for: screen)
                return
            }
            if let capture {
                setAverageColor(capture.color)
            }
        }
    }

    private func setAverageColor(_ color: CGColor) {
        let info = MenuBarAverageColorInfo(color: color, source: .menuBarWindow)
        if averageColorInfo != info {
            averageColorInfo = info
        }
    }

    /// A colour on its way to the main actor. Nothing else holds it, so it crosses the
    /// boundary once.
    nonisolated private struct CapturedColor: @unchecked Sendable {
        let color: CGColor
    }

    /// The average colour of the display's wallpaper and menu bar, captured off the main
    /// actor; `nil` when that fails.
    @concurrent
    private nonisolated static func captureColor(of displayID: CGDirectDisplayID) async -> CapturedColor? {
        let windows = WindowInfo.createWindows(option: .onScreen)

        guard
            let menuBarWindow = WindowInfo.menuBarWindow(from: windows, for: displayID),
            let wallpaperWindow = WindowInfo.wallpaperWindow(from: windows, for: displayID)
        else {
            return nil
        }

        guard
            let image = ScreenCapture.captureWindows(
                with: [menuBarWindow.windowID, wallpaperWindow.windowID],
                screenBounds: withMutableCopy(of: wallpaperWindow.bounds) { $0.size.height = 1 },
                option: .nominalResolution
            ),
            let color = image.averageColor(option: .ignoreAlpha)
        else {
            return nil
        }

        return CapturedColor(color: color)
    }
}
