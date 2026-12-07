//
//  LayoutBarPaddingView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import OSLog

/// A Cocoa view that manages the menu bar layout interface.
final class LayoutBarPaddingView: NSView {
    private let container: LayoutBarContainer

    /// The layout view's arranged views.
    var arrangedViews: [LayoutBarItemView] {
        get { container.arrangedViews }
        set { container.arrangedViews = newValue }
    }

    /// Called with `true` when an item is dragged over the bar and with `false` when the drag
    /// leaves it or ends. Only the look of the bar follows it.
    var onDropTargetChange: ((Bool) -> Void)?

    /// Creates a layout bar view with the given app state, section, and spacing.
    ///
    /// - Parameters:
    ///   - appState: The shared app state instance.
    ///   - section: The section whose items are represented.
    init(appState: AppState, section: MenuBarSection.Name) {
        self.container = LayoutBarContainer(appState: appState, section: section)

        super.init(frame: .zero)

        addSubview(container)
        self.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            container.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: 7.5),
            leadingAnchor.constraint(lessThanOrEqualTo: container.leadingAnchor, constant: -7.5),
        ])

        registerForDraggedTypes([.layoutBarItem])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource is LayoutBarItemView {
            onDropTargetChange?(true)
        }
        return container.updateArrangedViewsForDrag(with: sender, phase: .entered)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargetChange?(false)
        if let sender {
            container.updateArrangedViewsForDrag(with: sender, phase: .exited)
        }
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        container.updateArrangedViewsForDrag(with: sender, phase: .updated)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDropTargetChange?(false)
        container.updateArrangedViewsForDrag(with: sender, phase: .ended)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            onDropTargetChange?(false)
            Task {
                self.container.canSetArrangedViews = true
                // A drawing changed by the drop shows in this row now; the row the drag began
                // in follows when the drag ends.
                if self.container.appState?.layoutEditor.draft != nil {
                    LayoutBarRouter.shared.showItemCache()
                }
            }
        }

        guard
            let draggingSource = sender.draggingSource as? LayoutBarItemView,
            let appState = container.appState
        else {
            return false
        }

        if #available(macOS 27.0, *) {
            // The row the drag began in decides, not the item cache, which may no longer list
            // the item (a new title, or its app quit).
            let item = draggingSource.item
            guard !item.isControlItem else {
                return false
            }
            let isSameRow = draggingSource.dragSourceContainer === container
            if appState.layoutEditor.ordersItems, let index = arrangedViews.firstIndex(of: draggingSource) {
                // The drawing takes the position the user chose until they apply it: before
                // the view to the right of the dropped item, or at the end of the row.
                if appState.layoutEditor.recordsChanges {
                    let next = arrangedViews.indices.contains(index + 1) ? arrangedViews[index + 1].item : nil
                    return appState.layoutEditor.recordMove(item, to: container.section, before: next)
                }
                if isSameRow {
                    // At once: left of the item to the right, else right of the item to the left.
                    // The move records its inverse, so the new order can be undone too.
                    let destination: MenuBarItemManager.MoveDestination
                    if arrangedViews.indices.contains(index + 1) {
                        destination = .leftOfItem(arrangedViews[index + 1].item)
                    } else if arrangedViews.indices.contains(index - 1) {
                        destination = .rightOfItem(arrangedViews[index - 1].item)
                    } else {
                        return false
                    }
                    LayoutBarMoves.move(
                        item,
                        to: destination,
                        appState: appState,
                        actionName: String(localized: "Move \(item.displayName)")
                    )
                    return true
                }
            }
            if !isSameRow {
                // A section that cannot be set fails the drop, like one that changes nothing.
                // The drawing takes the move until the user applies it.
                if appState.layoutEditor.recordsChanges {
                    return appState.layoutEditor.recordSection(of: item, to: container.section)
                }
                return LayoutBarMoves.setSection(of: item, to: container.section, appState: appState)
            }
            // A drop that changes nothing fails, and the end of the drag puts the rows back to
            // the item cache, after the dragged view is back in a row
            // (`draggingSession(_:endedAt:operation:)`).
            return false
        }

        let item = draggingSource.item
        let actionName = String(localized: "Move \(item.displayName)")
        if let index = arrangedViews.firstIndex(of: draggingSource) {
            if appState.layoutEditor.recordsChanges {
                // The drawing takes the move until the user applies it: before the view to the
                // right of the dropped item, or at the end of the section.
                let next = arrangedViews.indices.contains(index + 1) ? arrangedViews[index + 1].item : nil
                return appState.layoutEditor.recordMove(item, to: container.section, before: next)
            }
            if arrangedViews.count == 1 {
                // The dragging source is the only view in the layout bar, so it goes next to
                // the section's control item.
                LayoutBarMoves.moveToEnd(of: container.section, item: item, appState: appState, actionName: actionName)
            } else if arrangedViews.indices.contains(index + 1) {
                // we have a view to the right of the dragging source
                let targetItem = arrangedViews[index + 1].item
                LayoutBarMoves.move(item, to: .leftOfItem(targetItem), appState: appState, actionName: actionName)
            } else if arrangedViews.indices.contains(index - 1) {
                // we have a view to the left of the dragging source
                let targetItem = arrangedViews[index - 1].item
                LayoutBarMoves.move(item, to: .rightOfItem(targetItem), appState: appState, actionName: actionName)
            }
        }

        return true
    }
}

// MARK: - LayoutBarMoves

/// Moves items from the Layout pane, the menu bar and the Shelf, by a drop or the keyboard, and
/// records the inverse of every move in the undo history of the layout: before
/// macOS 27 a user move back next to the item's former neighbour, on macOS 27 the former
/// section of its application. The inverse of an undo is the redo.
@MainActor
enum LayoutBarMoves {
    /// Where an item was before a move: beside its right neighbour, else its left one, else
    /// at the end of its section. Only identifiers, so undo works with whatever the bar
    /// holds then.
    private enum Anchor {
        case leftOf(CGWindowID)
        case rightOf(CGWindowID)
        case endOf(MenuBarSection.Name)
    }

    // MARK: Before macOS 27

    /// Moves an item to a destination on the bar, as the user asked.
    ///
    /// - Parameters:
    ///   - announcement: What VoiceOver hears; with a recorded move it is also the toast's
    ///     sentence.
    ///   - registersUndo: Whether the move records its inverse; a caller that records it
    ///     itself passes `false`.
    ///   - place: Where the undo toast shows.
    static func move(
        _ item: MenuBarItem,
        to destination: MenuBarItemManager.MoveDestination,
        appState: AppState,
        actionName: String,
        announcement: String? = nil,
        registersUndo: Bool = true,
        recordedChange: UUID? = nil,
        place: LayoutUndo.Place = .settings
    ) {
        var announcement = announcement
        var changeID = recordedChange
        if registersUndo, let anchor = anchor(of: item, appState: appState) {
            let sentence = announcement ?? String(localized: "\(item.displayName) moved")
            changeID = recordMove(windowID: item.windowID, anchor: anchor, sentence: sentence, actionName: actionName, place: place, appState: appState)
            // The record announces the sentence, so VoiceOver hears it once.
            announcement = nil
        }
        Task {
            try? await Task.sleep(for: .milliseconds(25))
            do {
                try await appState.itemManager.move(item: item, to: destination, origin: .user)
                appState.itemManager.removeTemporarilyShownItemFromCache(with: item.tag)
                // The user arranged the item: its section is the one to restore from now on.
                appState.itemManager.saveSectionsSoon()
                if let announcement {
                    LayoutBarItemView.announce(announcement)
                }
            } catch {
                Logger.default.error("Error moving menu bar item: \(error, privacy: .private)")
                // The move never happened, so its undo entry and toast are withdrawn.
                if let changeID {
                    appState.layoutUndo.withdraw(changeID: changeID)
                }
                // The item stays where it was, so no cache change brings back the rows a
                // drag rearranged; the cache the rows missed during the drag is shown now.
                LayoutBarRouter.shared.showItemCache()
                await NSAlert(error: error).present(attachedTo: appState.navigationState.settingsWindow)
            }
        }
    }

    /// Moves an item to the end of a section, next to the section's control item.
    static func moveToEnd(
        of section: MenuBarSection.Name,
        item: MenuBarItem,
        appState: AppState,
        actionName: String,
        announcement: String? = nil,
        place: LayoutUndo.Place = .settings
    ) {
        var announcement = announcement
        // Recorded now, while the item is still where it was.
        var changeID: UUID?
        if let anchor = anchor(of: item, appState: appState) {
            let sentence = announcement ?? String(localized: "\(item.displayName) moved")
            changeID = recordMove(windowID: item.windowID, anchor: anchor, sentence: sentence, actionName: actionName, place: place, appState: appState)
            announcement = nil
        }
        Task {
            let items = await MenuBarItem.getMenuBarItems(option: .activeSpace)
            guard let destination = endDestination(of: section, in: items) else {
                Logger.default.error("No control item to move next to")
                if let changeID {
                    appState.layoutUndo.withdraw(changeID: changeID)
                }
                LayoutBarRouter.shared.showItemCache()
                return
            }
            move(item, to: destination, appState: appState, actionName: actionName, announcement: announcement, registersUndo: false, recordedChange: changeID)
        }
    }

    /// The place at the end of a section: left of its control item (right of the hidden
    /// section's control item for the visible section).
    private static func endDestination(of section: MenuBarSection.Name, in items: [MenuBarItem]) -> MenuBarItemManager.MoveDestination? {
        switch section {
        case .visible:
            items.first(matching: .hiddenControlItem).map { .rightOfItem($0) }
        case .hidden:
            items.first(matching: .hiddenControlItem).map { .leftOfItem($0) }
        case .alwaysHidden:
            items.first(matching: .alwaysHiddenControlItem).map { .leftOfItem($0) }
        }
    }

    /// Where the item is now, read from the item cache, whose sections list the items from
    /// left to right.
    private static func anchor(of item: MenuBarItem, appState: AppState) -> Anchor? {
        let cache = appState.itemManager.itemCache
        guard let address = cache.address(for: item.tag) else {
            return nil
        }
        let items = cache[address.section]
        if items.indices.contains(address.index + 1) {
            return .leftOf(items[address.index + 1].windowID)
        }
        if items.indices.contains(address.index - 1) {
            return .rightOf(items[address.index - 1].windowID)
        }
        return .endOf(address.section)
    }

    /// Records a move in the undo history: its undo puts the item back at the anchor.
    private static func recordMove(
        windowID: CGWindowID,
        anchor: Anchor,
        sentence: String,
        actionName: String,
        place: LayoutUndo.Place,
        appState: AppState
    ) -> UUID {
        let change = moveChange(windowID: windowID, anchor: anchor, sentence: sentence, actionName: actionName, appState: appState)
        appState.layoutUndo.record(change, place: place)
        return change.id
    }

    private static func moveChange(
        windowID: CGWindowID,
        anchor: Anchor,
        sentence: String,
        actionName: String,
        appState: AppState
    ) -> LayoutUndo.Change {
        LayoutUndo.Change(
            sentence: sentence,
            actionName: actionName,
            inverse: {
                // Where the item is now, before the undo moves it: the redo goes back there.
                guard
                    let item = appState.itemManager.itemCache.managedItems.first(where: { $0.windowID == windowID }),
                    let current = LayoutBarMoves.anchor(of: item, appState: appState)
                else {
                    return nil
                }
                return moveChange(windowID: windowID, anchor: current, sentence: sentence, actionName: actionName, appState: appState)
            },
            perform: {
                await moveBack(windowID: windowID, to: anchor, appState: appState)
            }
        )
    }

    /// Puts an item back where the anchor says.
    ///
    /// - Returns: Whether the item is back; an item that left the bar counts as back, since
    ///   nothing is left to put back.
    private static func moveBack(windowID: CGWindowID, to anchor: Anchor, appState: AppState) async -> Bool {
        let items = await MenuBarItem.getMenuBarItems(option: .activeSpace)
        guard let item = items.first(where: { $0.windowID == windowID }) else {
            return true
        }
        let destination: MenuBarItemManager.MoveDestination? = switch anchor {
        case .leftOf(let neighbour):
            items.first { $0.windowID == neighbour }.map { .leftOfItem($0) }
        case .rightOf(let neighbour):
            items.first { $0.windowID == neighbour }.map { .rightOfItem($0) }
        case .endOf(let section):
            endDestination(of: section, in: items)
        }
        guard let destination else {
            return false
        }
        do {
            try await appState.itemManager.move(item: item, to: destination, origin: .user)
            appState.itemManager.removeTemporarilyShownItemFromCache(with: item.tag)
            appState.itemManager.saveSectionsSoon()
            return true
        } catch {
            Logger.default.error("Error putting a menu bar item back: \(error, privacy: .private)")
            LayoutBarRouter.shared.showItemCache()
            return false
        }
    }

    // MARK: Sections

    /// Moves an item to another section: on macOS 27 its application (a widget, which is
    /// holzBar's own item, under its own key), before next to the section's control item.
    ///
    /// - Returns: `false` if the section cannot be set (on macOS 27 an item without an
    ///   application); a move that fails later is reported then.
    @discardableResult
    static func setSection(
        of item: MenuBarItem,
        to section: MenuBarSection.Name,
        appState: AppState,
        place: LayoutUndo.Place = .settings
    ) -> Bool {
        let actionName = String(localized: "Change Section")
        let announcement = String(localized: "\(item.displayName) moved to \(section.displayString)")
        if #available(macOS 27.0, *) {
            guard let key = item.layoutKey27 else {
                NSSound.beep()
                return false
            }
            setSection27(MacOS27Section(section), for: key, sentence: announcement, actionName: actionName, place: place, appState: appState)
            return true
        }
        moveToEnd(of: section, item: item, appState: appState, actionName: actionName, announcement: announcement, place: place)
        return true
    }

    /// Sets an application's section on macOS 27 and records the former one in the undo
    /// history.
    @available(macOS 27.0, *)
    private static func setSection27(
        _ section: MacOS27Section,
        for bundleID: String,
        sentence: String,
        actionName: String,
        place: LayoutUndo.Place,
        appState: AppState
    ) {
        let layout = Defaults.dictionary(forKey: .macOS27Layout) as? [String: Int] ?? [:]
        // An application missing from the layout is visible.
        let former = layout[bundleID].flatMap(MacOS27Section.init(rawValue:)) ?? .visible
        appState.layoutUndo.record(
            section27Change(to: former, from: section, for: bundleID, sentence: sentence, actionName: actionName, appState: appState),
            place: place
        )
        appState.concealer27.setSection(section, for: bundleID)
        // A rule that controls the item has to look at it again.
        appState.automation.itemsWereArrangedByHand()
    }

    /// A change whose undo puts the application into `target`; its inverse puts it back into
    /// `current`.
    @available(macOS 27.0, *)
    static func section27Change(
        to target: MacOS27Section,
        from current: MacOS27Section,
        for bundleID: String,
        sentence: String,
        actionName: String,
        appState: AppState
    ) -> LayoutUndo.Change {
        LayoutUndo.Change(
            sentence: sentence,
            actionName: actionName,
            inverse: {
                section27Change(to: current, from: target, for: bundleID, sentence: sentence, actionName: actionName, appState: appState)
            },
            perform: {
                appState.concealer27.setSection(target, for: bundleID)
                appState.automation.itemsWereArrangedByHand()
                // macOS arranges per application and needs a moment; one wait, then one read.
                try? await Task.sleep(for: LayoutUndo.settleDelay27)
                await appState.itemManager.cacheItemsRegardless()
                return ArrangementUndo.isRestored(app: bundleID, wantedSection: target.rawValue, sections: sections27(appState))
            }
        )
    }

    /// The application and section of every item in the cache (0 visible, 1 hidden, 2 always
    /// hidden).
    @available(macOS 27.0, *)
    static func sections27(_ appState: AppState) -> [(app: String?, section: Int)] {
        let cache = appState.itemManager.itemCache
        let names: [MenuBarSection.Name] = [.visible, .hidden, .alwaysHidden]
        return names.flatMap { name in
            cache[name].map { (app: $0.layoutKey27, section: MacOS27Section(name).rawValue) }
        }
    }
}
