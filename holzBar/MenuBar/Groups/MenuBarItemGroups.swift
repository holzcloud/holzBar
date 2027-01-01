//
//  MenuBarItemGroups.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Observation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

/// A named set of menu bar items behind an icon of its own.
struct MenuBarItemGroup: Codable, Hashable, Identifiable {
    var id = UUID()

    /// The group's name, shown at the top of its panel.
    var name: String

    /// The SF Symbol shown in the menu bar.
    var symbolName: String

    /// The tags of the items in the group, in order.
    var itemTags: [String]

    /// The group's color as `#RRGGBB`: its icon in the menu bar and its name in its panel.
    /// Optional, so groups saved before decode unchanged.
    var colorHex: String?

    /// An image of the user's choice for the menu bar, a file in holzBar's `ItemIcons`
    /// folder, shown instead of the symbol.
    var imageFile: String?

    /// The group's color, if it has a valid one.
    var color: NSColor? {
        guard let colorHex, let components = HexColor.components(colorHex) else {
            return nil
        }
        return NSColor(srgbRed: components.red, green: components.green, blue: components.blue, alpha: 1)
    }
}

/// Puts several menu bar items behind one icon of their own
/// (jordanbaird/Ice#46).
///
/// Each group adds an icon to the menu bar. Clicking it shows the group's items
/// in a small panel, where they can be clicked as in the holzBar Shelf. The items
/// themselves stay wherever they are, usually in a hidden section.
@MainActor
@Observable
final class MenuBarItemGroups {
    /// The saved groups.
    var groups = [MenuBarItemGroup]() {
        didSet {
            save()
            updateStatusItems()
        }
    }

    /// The symbols a group's icon can use.
    static let symbolNames = [
        "square.grid.2x2", "folder", "tray", "briefcase", "house", "gamecontroller",
        "music.note", "network", "bolt", "cloud", "wrench.and.screwdriver", "star",
    ]

    @ObservationIgnored private let logger = Logger(category: "MenuBarItemGroups")
    @ObservationIgnored private weak var appState: AppState?
    @ObservationIgnored private var statusItems = [UUID: NSStatusItem]()
    @ObservationIgnored private var targets = [UUID: ClickTarget]()
    @ObservationIgnored private let popover = NSPopover()
    /// Stored groups that did not decode, written back with every save so that they are not lost.
    @ObservationIgnored private var undecodableGroups = [Data]()
    @ObservationIgnored private var popoverObservers = [Task<Void, Never>]()

    func performSetup(with appState: AppState) {
        self.appState = appState
        if
            let data = Defaults.data(forKey: .itemGroups),
            let list = LossyJSONList<MenuBarItemGroup>(decoding: data)
        {
            undecodableGroups = list.undecodable
            groups = list.elements
        } else {
            updateStatusItems()
        }
        popover.behavior = .transient
        // The image cache refreshes item images only while a view shows them.
        let popover = popover
        popoverObservers = [(NSPopover.didShowNotification, true), (NSPopover.didCloseNotification, false)].map { name, isShown in
            Task { [weak appState] in
                for await _ in NotificationCenter.default.notifications(named: name, object: popover) {
                    appState?.navigationState.isItemGroupPanelPresented = isShown
                    // The panel's view goes once it closed. The notification arrives through a
                    // stream, so a panel opened again meanwhile keeps its view.
                    if !isShown, !popover.isShown {
                        popover.contentViewController = nil
                    }
                }
            }
        }
    }

    private func save() {
        if let data = LossyJSONList<MenuBarItemGroup>.encode(groups, keeping: undecodableGroups) {
            Defaults.set(data, forKey: .itemGroups)
        }
    }

    // MARK: Editing

    func addGroup(named name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return
        }
        groups.append(MenuBarItemGroup(name: name, symbolName: Self.symbolNames[groups.count % Self.symbolNames.count], itemTags: []))
    }

    /// Deletes the group and the image file it no longer uses.
    /// Removes a group. Its image stays until the deletion can no longer be undone
    /// (``discardImage(of:)``).
    ///
    /// - Returns: The group and its former index, for an undo; `nil` if it was not there.
    @discardableResult
    func deleteGroup(_ group: MenuBarItemGroup) -> (group: MenuBarItemGroup, index: Int)? {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else {
            return nil
        }
        let removed = groups.remove(at: index)
        return (removed, index)
    }

    /// Puts a deleted group back at its former index, unless a group with its identifier is
    /// there again.
    func reinsertGroup(_ group: MenuBarItemGroup, at index: Int) {
        guard !groups.contains(where: { $0.id == group.id }) else {
            return
        }
        DeletionUndo.reinsert(group, at: index, into: &groups)
    }

    /// Deletes a removed group's image file, unless a group still names it.
    func discardImage(of group: MenuBarItemGroup) {
        guard let imageFile = group.imageFile, !groups.contains(where: { $0.imageFile == imageFile }) else {
            return
        }
        appState?.itemIconStore.deleteFile(named: imageFile)
    }

    func toggle(_ item: MenuBarItem, in group: MenuBarItemGroup) {
        guard
            let itemManager = appState?.itemManager,
            let index = groups.firstIndex(where: { $0.id == group.id })
        else {
            return
        }
        // Members are stored under their identity, which survives a changing title; keys of
        // earlier versions (`namespace:title`) match through it too.
        let identityKey = itemManager.identityKey(for: item)
        if let itemIndex = groups[index].itemTags.firstIndex(where: { itemManager.storedIdentityKey($0) == identityKey }) {
            groups[index].itemTags.remove(at: itemIndex)
        } else {
            groups[index].itemTags.append(identityKey)
        }
    }

    /// Whether the given item belongs to the group.
    func contains(_ item: MenuBarItem, in group: MenuBarItemGroup) -> Bool {
        guard let itemManager = appState?.itemManager else {
            return false
        }
        let identityKey = itemManager.identityKey(for: item)
        return group.itemTags.contains { itemManager.storedIdentityKey($0) == identityKey }
    }

    func setSymbol(_ symbolName: String, for group: MenuBarItemGroup) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else {
            return
        }
        groups[index].symbolName = symbolName
        setImageFile(nil, at: index)
    }

    /// Sets the group's color, or removes it (`nil`).
    func setColor(_ color: NSColor?, for group: MenuBarItemGroup) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else {
            return
        }
        guard let color = color?.usingColorSpace(.sRGB) else {
            groups[index].colorHex = nil
            return
        }
        groups[index].colorHex = HexColor.string(
            red: Double(color.redComponent),
            green: Double(color.greenComponent),
            blue: Double(color.blueComponent)
        )
    }

    /// Lets the user choose an image for the group's icon in the menu bar.
    func chooseImage(for group: MenuBarItemGroup) {
        guard let iconStore = appState?.itemIconStore else {
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose an image for the group \u{201C}\(group.name)\u{201D}.")
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        let id = group.id
        Task {
            let name = await iconStore.storeImage(from: url)
            guard let name, let index = groups.firstIndex(where: { $0.id == id }) else {
                // The group was deleted meanwhile: the new file belongs to nothing.
                if let name {
                    iconStore.deleteFile(named: name)
                }
                NSSound.beep()
                return
            }
            setImageFile(name, at: index)
        }
    }

    /// Shows the group's symbol again instead of its image.
    func useSymbol(for group: MenuBarItemGroup) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else {
            return
        }
        setImageFile(nil, at: index)
    }

    /// Sets the image of the group at the index and deletes the file it no longer uses.
    private func setImageFile(_ name: String?, at index: Int) {
        let previous = groups[index].imageFile
        guard previous != name else {
            return
        }
        groups[index].imageFile = name
        if let previous {
            appState?.itemIconStore.deleteFile(named: previous)
        }
    }

    /// The image of the group's icon in the menu bar: its chosen image, or its symbol in
    /// its color (a template image without a color).
    private func statusItemImage(for group: MenuBarItemGroup) -> NSImage? {
        if
            let imageFile = group.imageFile,
            let image = appState?.itemIconStore.storedImage(named: imageFile)
        {
            return ItemIconStore.sizedForMenuBar(image)
        }
        let symbol = NSImage(systemSymbolName: group.symbolName, accessibilityDescription: group.name)
        guard let color = group.color else {
            symbol?.isTemplate = true
            return symbol
        }
        let configured = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color]))
        configured?.isTemplate = false
        return configured
    }

    // MARK: Status Items

    private func updateStatusItems() {
        let ids = Set(groups.map(\.id))
        for (id, statusItem) in statusItems where !ids.contains(id) {
            NSStatusBar.system.removeStatusItem(statusItem)
            statusItems[id] = nil
            targets[id] = nil
        }
        for group in groups {
            let statusItem = statusItems[group.id] ?? {
                let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                statusItem.autosaveName = "holzBar.Group.\(group.id.uuidString)"
                return statusItem
            }()
            statusItems[group.id] = statusItem
            let target = targets[group.id] ?? ClickTarget { [weak self] button in
                self?.showPanel(for: group.id, relativeTo: button)
            }
            targets[group.id] = target
            if let button = statusItem.button {
                button.image = statusItemImage(for: group)
                button.toolTip = group.name
                button.target = target
                button.action = #selector(ClickTarget.clicked(_:))
            }
        }
    }

    /// Whether an item of the group that is in the menu bar is not in Visible.
    private func holdsHiddenItem(_ group: MenuBarItemGroup, appState: AppState) -> Bool {
        let itemManager = appState.itemManager
        let keys = Set(group.itemTags.map { itemManager.storedIdentityKey($0) })
        return [MenuBarSection.Name.hidden, .alwaysHidden].contains { section in
            itemManager.itemCache[section].contains { keys.contains(itemManager.identityKey(for: $0)) }
        }
    }

    private func showPanel(for id: UUID, relativeTo button: NSStatusBarButton) {
        guard let appState, let group = groups.first(where: { $0.id == id }) else {
            return
        }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        // A group that holds a hidden item asks as showing it does.
        let lock = appState.hiddenItemsLock
        if lock.requiresAuthentication, holdsHiddenItem(group, appState: appState) {
            lock.authenticate { [weak self, weak button] in
                if let button {
                    self?.showPanel(for: id, relativeTo: button)
                }
            }
            return
        }
        // The pictures already stored are in place before the view is built.
        appState.imageCache.showStoredImages(for: MenuBarSection.Name.allCases)
        let view = MenuBarItemGroupPanel(
            group: group,
            imageCache: appState.imageCache,
            itemManager: appState.itemManager
        ) { [weak self] in
            self?.popover.performClose(nil)
        }
        popover.contentViewController = NSHostingController(rootView: view)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Set at once (the notification may come later), so the update below captures.
        appState.navigationState.isItemGroupPanelPresented = true
        Task {
            await appState.imageCache.updateCache(sections: MenuBarSection.Name.allCases)
        }
    }

    /// Forwards a status item button's click to a closure.
    private final class ClickTarget: NSObject {
        let action: (NSStatusBarButton) -> Void

        init(action: @escaping (NSStatusBarButton) -> Void) {
            self.action = action
        }

        @objc func clicked(_ sender: NSStatusBarButton) {
            action(sender)
        }
    }
}

// MARK: - MenuBarItemGroupPanel

/// The items of a group, shown below the group's icon.
private struct MenuBarItemGroupPanel: View {
    let group: MenuBarItemGroup
    var imageCache: MenuBarItemImageCache
    var itemManager: MenuBarItemManager
    let close: () -> Void

    private var items: [MenuBarItem] {
        let byIdentityKey = Dictionary(
            itemManager.itemCache.managedItems.map { (itemManager.identityKey(for: $0), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return group.itemTags.compactMap { byIdentityKey[itemManager.storedIdentityKey($0)] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.name)
                .font(.headline)
                .foregroundStyle(group.color.map { Color(nsColor: $0) } ?? .primary)
            if items.isEmpty {
                Text("Add items to this group in holzBar's Profiles & History settings.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 4) {
                    ForEach(items, id: \.windowID) { item in
                        Button {
                            close()
                            Task {
                                try? await Task.sleep(for: .milliseconds(25))
                                await itemManager.openItem(item, mouseButton: .left, shelfDisplayID: nil, origin: .command)
                            }
                        } label: {
                            if let image = itemManager.appState?.itemIconStore.image(for: item) ?? imageCache.images[item.tag]?.nsImage {
                                Image(nsImage: image)
                                    .accessibilityLabel(Text(verbatim: item.displayName))
                            } else {
                                Text(item.displayName)
                            }
                        }
                        .buttonStyle(.plain)
                        .help(item.displayName)
                    }
                }
            }
        }
        .padding(12)
        .frame(minWidth: 180)
    }
}
