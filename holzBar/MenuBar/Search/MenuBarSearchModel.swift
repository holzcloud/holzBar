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

    /// Observers of the panel's screen and visibility.
    @ObservationIgnored private var observations = [NSKeyValueObservation]()

    func performSetup(with panel: MenuBarSearchPanel) {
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

    private func updateAverageColorInfo(for screen: NSScreen) {
        // On macOS 27 a capture lights the recording indicator, so the search stands on the
        // flat colour of the bar, as the Shelf does.
        if #available(macOS 27.0, *) {
            let info = MenuBarAverageColorInfo(color: HolzBarShelfColorManager.flatColor27(), source: .menuBarWindow)
            if averageColorInfo != info {
                averageColorInfo = info
            }
            return
        }

        // Nothing captures the screen before Screen Recording is granted.
        guard ScreenCapture.cachedCheckPermissions() else {
            return
        }

        let windows = WindowInfo.createWindows(option: .onScreen)
        let displayID = screen.displayID

        guard
            let menuBarWindow = WindowInfo.menuBarWindow(from: windows, for: displayID),
            let wallpaperWindow = WindowInfo.wallpaperWindow(from: windows, for: displayID)
        else {
            return
        }

        guard
            let image = ScreenCapture.captureWindows(
                with: [menuBarWindow.windowID, wallpaperWindow.windowID],
                screenBounds: withMutableCopy(of: wallpaperWindow.bounds) { $0.size.height = 1 },
                option: .nominalResolution
            ),
            let color = image.averageColor(option: .ignoreAlpha)
        else {
            return
        }

        let info = MenuBarAverageColorInfo(color: color, source: .menuBarWindow)

        if averageColorInfo != info {
            averageColorInfo = info
        }
    }
}
