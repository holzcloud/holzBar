//
//  MenuBarSearchPanel.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import OSLog
import SwiftUI

/// A panel that contains the menu bar search interface.
final class MenuBarSearchPanel: NSPanel {
    /// The shared app state.
    private weak var appState: AppState?

    /// Observer of the app's appearance.
    private var appearanceObservation: NSKeyValueObservation?

    /// Tasks that close the panel when the space or the screens change.
    private var observerTasks = [Task<Void, Never>]()

    /// Model for menu bar item search.
    private let model = MenuBarSearchModel()

    /// Monitor for mouse down events.
    private lazy var mouseDownMonitor = EventMonitor.universal(
        for: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self, weak appState] event in
        guard
            let self,
            let appState,
            event.window !== self
        else {
            return event
        }
        if !appState.itemManager.lastMoveOperationOccurred(within: .seconds(1)) {
            close()
        }
        return event
    }

    /// Monitor for key down events.
    private lazy var keyDownMonitor = EventMonitor.universal(
        for: [.keyDown]
    ) { [weak self] event in
        if KeyCode(rawValue: Int(event.keyCode)) == .escape {
            self?.close()
            return nil
        }
        return event
    }

    /// The default screen to show the panel on.
    var defaultScreen: NSScreen? {
        NSScreen.screenWithMouse ?? NSScreen.main
    }

    /// Overridden to always be `true`.
    override var canBecomeKey: Bool { true }

    /// Creates a menu bar search panel.
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // The panel draws its own glass surface; the system shadow follows its shape.
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovableByWindowBackground = false
        self.animationBehavior = .none
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .moveToActiveSpace]
    }

    /// Performs the initial setup of the panel.
    func performSetup(with appState: AppState) {
        self.appState = appState
        configureObservers()
        model.performSetup(with: self)
    }

    /// Configures the internal observers for the panel.
    private func configureObservers() {
        appearance = NSApp.effectiveAppearance
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.appearance = NSApp.effectiveAppearance
            }
        }

        // Close the panel when the active space changes, or when the screen parameters change.
        observerTasks = [
            Task { [weak self] in
                let center = NSWorkspace.shared.notificationCenter
                for await _ in center.notifications(named: NSWorkspace.activeSpaceDidChangeNotification) {
                    self?.close()
                }
            },
            Task { [weak self] in
                let center = NotificationCenter.default
                for await _ in center.notifications(named: NSApplication.didChangeScreenParametersNotification) {
                    self?.close()
                }
            },
        ]
    }

    /// Shows the search panel on the given screen.
    func show(on screen: NSScreen? = nil) {
        guard let appState else {
            return
        }

        // The search lists the hidden items, so it asks as showing them does.
        if appState.hiddenItemsLock.requiresAuthentication {
            appState.hiddenItemsLock.authenticate { [weak self] in
                self?.show(on: screen)
            }
            return
        }

        guard let screen = screen ?? defaultScreen else {
            Logger.default.error("Missing screen for search panel")
            return
        }

        // Important that we set the navigation state before updating the cache.
        appState.navigationState.isSearchPresented = true

        // The pictures already stored are in place before the view is built, after the lock
        // above was asked.
        appState.imageCache.showStoredImages(for: MenuBarSection.Name.allCases)

        appState.searchOpens.loadIfNeeded()

        // The selection starts at All and the facts at none, each time the panel opens.
        model.selectedCategory = nil
        model.presentCategories = []
        model.facts = ItemFactsReader()

        let hostingView = MenuBarSearchHostingView(appState: appState, model: model, displayID: screen.displayID, panel: self)
        hostingView.setFrameSize(hostingView.intrinsicContentSize)
        setFrame(hostingView.frame, display: true)

        contentView = hostingView

        // Calculate the top left position.
        let topLeft = CGPoint(
            x: screen.frame.midX - frame.width / 2,
            y: screen.frame.midY + (frame.height / 2) + (screen.frame.height / 8)
        )

        cascadeTopLeft(from: topLeft)
        makeKeyAndOrderFront(nil)

        mouseDownMonitor.start()
        keyDownMonitor.start()

        // The panel shows the cached images, or the items' app icons, at once; the view
        // observes the cache, so new images appear as the refresh lands, and a stuck
        // capture can no longer keep the search from opening.
        //
        // The task is not cancelled when the panel closes: the cache update it runs is
        // shared, and on macOS 27 cancelling it would cut short the waits that let the
        // hidden items draw before they are photographed.
        Task {
            await appState.imageCache.updateCache()
        }
    }

    /// Toggles the panel's visibility.
    func toggle() {
        if isVisible { close() } else { show() }
    }

    /// Dismisses the search panel.
    override func close() {
        super.close()
        contentView = nil
        mouseDownMonitor.stop()
        keyDownMonitor.stop()
        appState?.navigationState.isSearchPresented = false
    }
}

private final class MenuBarSearchHostingView: NSHostingView<AnyView> {
    override var safeAreaInsets: NSEdgeInsets {
        NSEdgeInsets()
    }

    init(
        appState: AppState,
        model: MenuBarSearchModel,
        displayID: CGDirectDisplayID,
        panel: MenuBarSearchPanel
    ) {
        super.init(
            rootView: MenuBarSearchContentView { [weak panel] in panel?.close() }
                .environment(appState)
                .environment(appState.itemManager)
                .environment(appState.imageCache)
                .environment(model)
                .erasedToAnyView()
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @available(*, unavailable)
    required init(rootView: AnyView) {
        fatalError("init(rootView:) has not been implemented")
    }
}

private struct MenuBarSearchContentView: View {
    private typealias ListItem = SectionedListItem<MenuBarSearchModel.ItemID>

    @Environment(AppState.self) var appState
    @Environment(MenuBarItemManager.self) var itemManager
    @Environment(MenuBarSearchModel.self) var model
    @FocusState private var searchFieldIsFocused: Bool

    let closePanel: () -> Void

    private var hasItems: Bool {
        !itemManager.itemCache.managedItems.isEmpty
    }

    /// Whether the search offers categories. With the setting off nothing is classified, no
    /// application bundle is read and no chip is drawn.
    private var usesCategories: Bool {
        appState.settings.general.smartCategories
    }

    private var bottomBarPadding: CGFloat {
        if #available(macOS 26.0, *) { 7 } else { 5 }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
            mainContent
            bottomBar
        }
        .frame(width: 600, height: 400)
        .fixedSize()
        .clipShape(HolzBarTheme.shape(HolzBarTheme.Radius.panel))
        .holzBarGlass(in: HolzBarTheme.shape(HolzBarTheme.Radius.panel))
        .task {
            searchFieldIsFocused = true
        }
        .onChange(of: model.searchText, initial: true) {
            updateDisplayedItems()
            selectFirstDisplayedItem()
        }
        .onKeyDown(key: .rightArrow, isEnabled: usesCategories) { event in
            moveCategory(forward: true, event: event)
        }
        .onKeyDown(key: .leftArrow, isEnabled: usesCategories) { event in
            moveCategory(forward: false, event: event)
        }
        .onChange(of: usesCategories) {
            updateDisplayedItems()
            selectFirstDisplayedItem()
        }
        .onChange(of: model.selectedCategory) {
            updateDisplayedItems()
            selectFirstDisplayedItem()
            // A chip takes no keyboard focus: the field keeps the typing.
            searchFieldIsFocused = true
        }
        .onChange(of: itemManager.itemCache, initial: true) {
            updateDisplayedItems()
            if model.selection == nil {
                selectFirstDisplayedItem()
            }
        }
    }

    @ViewBuilder
    private var searchField: some View {
        let promptText = Text("Search menu bar items…")

        VStack(spacing: 0) {
            SearchField(
                text: Bindable(model).searchText,
                prompt: promptText,
                isFocused: $searchFieldIsFocused
            )

            if usesCategories, hasItems, !model.presentCategories.isEmpty {
                MenuBarSearchCategoryRow(
                    categories: model.presentCategories,
                    selection: Bindable(model).selectedCategory
                )
            }

            Divider()
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        if hasItems {
            if !model.searchText.isEmpty, !model.displayedItems.contains(where: \.isSelectable) {
                EmptyState(
                    systemImage: "magnifyingglass",
                    title: Text("No matches"),
                    message: Text("No menu bar item matches your search.")
                )
            } else {
                SectionedList(selection: Bindable(model).selection, items: Bindable(model).displayedItems)
                    .contentPadding(8)
                    .scrollContentBackground(.hidden)
            }
        } else {
            MenuBarItemsLoadingState(style: .panel, itemManager: itemManager)
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        HStack {
            SettingsButton {
                closePanel()
                itemManager.appState?.activate(for: .settings)
                itemManager.appState?.openWindow(.settings)
            }

            Spacer()

            if
                let selection = model.selection,
                let item = menuBarItem(for: selection)
            {
                ShowItemButton(item: item) {
                    performAction(for: item)
                }
            }
        }
        .padding(bottomBarPadding)
        .buttonStyle(BottomBarButtonStyle())
        .overlay(alignment: .top) {
            Divider()
        }
    }

    /// Option with the left or right arrow moves the selected chip. Every other press is left
    /// to the field and the list: only Option, no marked text of an input method, and only in
    /// the search panel.
    private func moveCategory(forward: Bool, event: NSEvent) -> KeyCode.PressResult {
        guard
            event.window is MenuBarSearchPanel,
            event.modifierFlags.intersection([.command, .option, .control, .shift]) == .option,
            !model.presentCategories.isEmpty
        else {
            return .ignored
        }
        if let client = event.window?.firstResponder as? NSTextInputClient, client.hasMarkedText() {
            return .ignored
        }
        model.selectedCategory = ItemCategoryChips.next(
            after: model.selectedCategory,
            among: model.presentCategories,
            forward: forward
        )
        return .handled
    }

    private func selectFirstDisplayedItem() {
        model.selection = model.displayedItems.first { $0.isSelectable }?.id
    }

    private func updateDisplayedItems() {
        typealias SearchItem = (listItem: ListItem, title: String, frecency: Double)

        let sections = MenuBarSection.Name.allCases.filter { name in
            guard
                let appState = itemManager.appState,
                let section = appState.menuBarManager.section(withName: name)
            else {
                return true
            }
            return section.isEnabled
        }

        // Each item's category, worked out from static facts. The same reader serves the
        // whole panel, so each application's bundle is read once. With the setting off none
        // of this runs.
        var categories = [MenuBarItemTag: ItemCategory]()
        if usesCategories {
            for name in sections {
                for item in itemManager.itemCache[name] {
                    let facts = model.facts.classifiable(item, in: name, using: itemManager)
                    categories[item.tag] = ItemCategoryClassifier.category(of: facts)
                }
            }
        }
        let present = ItemCategoryChips.chips(present: Array(categories.values))
        if model.presentCategories != present {
            model.presentCategories = present
        }
        // A category with no item any more, or a setting that is off, leaves the selection at All.
        if let selected = model.selectedCategory, !present.contains(selected) {
            model.selectedCategory = nil
        }
        let selectedCategory = model.selectedCategory

        var searchItems = [SearchItem]()
        for name in sections {
            let shown = itemManager.itemCache[name].reversed().filter { item in
                selectedCategory == nil || categories[item.tag] == selectedCategory
            }
            // The items opened from the search come first in their section; with nothing
            // remembered the order is the menu bar's.
            let items = SearchRanking.favouritesFirst(shown) { frecency(of: $0) }
            // A category leaves no header without an item under it.
            if selectedCategory != nil, items.isEmpty {
                continue
            }

            let headerItem = ListItem.header(id: .header(name)) {
                Text(name.displayString)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
            }
            searchItems.append(SearchItem(headerItem, name.displayString, 0))

            for item in items {
                let listItem = ListItem.item(id: .item(item.windowID)) {
                    performAction(for: item)
                } content: {
                    MenuBarSearchItemView(item: item)
                        .contextMenu {
                            if let appState = itemManager.appState {
                                MoveToMenuItems(item: item, section: name, appState: appState)
                            }
                        }
                }
                searchItems.append(SearchItem(listItem, item.displayName, frecency(of: item)))
            }
        }

        if model.searchText.isEmpty {
            model.displayedItems = searchItems.map { $0.listItem }
        } else {
            let selectableItems = searchItems.filter { $0.listItem.isSelectable }
            // Typed text, the full names of a short name ("bt") and what was opened lately.
            model.displayedItems = SearchRanking.rank(
                selectableItems,
                query: model.searchText,
                key: { $0.title },
                frecency: { $0.frecency }
            )
            .map { $0.listItem }
        }
    }

    private func menuBarItem(for selection: MenuBarSearchModel.ItemID) -> MenuBarItem? {
        switch selection {
        case .item(let windowID):
            return itemManager.itemCache.managedItems.first { $0.windowID == windowID }
        case .header:
            return nil
        }
    }

    /// How much the user opened the item from the search, lately and often.
    private func frecency(of item: MenuBarItem) -> Double {
        appState.searchOpens.frecency(ofItemWithKey: itemManager.identityKey(for: item))
    }

    private func performAction(for item: MenuBarItem) {
        appState.searchOpens.recordOpen(ofItemWithKey: itemManager.identityKey(for: item))
        closePanel()
        Task {
            try? await Task.sleep(for: .milliseconds(25))
            // The same path as the Shelf, groups, hotkeys and hints (`ItemOpener.swift`).
            await itemManager.openItem(item, mouseButton: .left, shelfDisplayID: nil, origin: .click)
        }
    }
}

private struct SettingsButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(.logoStroke)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
                .padding(2)
                .accessibilityLabel(Text("holzBar Settings…"))
        }
        .help("holzBar Settings…")
    }
}

private struct ShowItemButton: View {
    let item: MenuBarItem
    let action: () -> Void

    private var backgroundShape: some InsettableShape {
        if #available(macOS 26.0, *) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
        } else {
            RoundedRectangle(cornerRadius: 3, style: .circular)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Group {
                    if Bridging.isWindowOnScreen(item.windowID) {
                        Text("Click Item")
                    } else {
                        Text("Show Item")
                    }
                }
                .padding(.leading, 5)

                Image(systemName: "return")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 11, height: 11)
                    .foregroundStyle(.secondary)
                    .fontWeight(.bold)
                    .accessibilityHidden(true)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background {
                        backgroundShape
                            .fill(.regularMaterial)
                            .brightness(0.25)
                            .opacity(0.5)
                    }
            }
        }
    }
}

private struct BottomBarButtonStyle: ButtonStyle {
    @State private var isHovering = false

    private var borderShape: some InsettableShape {
        if #available(macOS 26.0, *) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
        } else {
            RoundedRectangle(cornerRadius: 5, style: .circular)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(height: 22)
            .frame(minWidth: 22)
            .padding(3)
            .background {
                borderShape
                    .fill(.regularMaterial)
                    .brightness(0.25)
                    .opacity(configuration.isPressed ? 0.5 : isHovering ? 0.25 : 0)
            }
            .contentShape([.focusEffect, .interaction], borderShape)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}

@MainActor
private let controlCenterIcon: NSImage? = {
    guard let app = NSRunningApplication
        .runningApplications(withBundleIdentifier: "com.apple.controlcenter")
        .first
    else {
        return nil
    }
    return app.icon
}()

private struct MenuBarSearchItemView: View {
    @Environment(AppState.self) var appState
    @Environment(MenuBarItemImageCache.self) var imageCache
    @Environment(MenuBarSearchModel.self) var model

    let item: MenuBarItem

    /// The item's chosen image, its trimmed picture or its app's icon (`ItemIconStore`).
    private var itemImage: NSImage {
        var captured: NSImage?
        if
            let cached = imageCache.images[item.tag],
            let trimmed = cached.cgImage.trimmingTransparency(around: [.minXEdge, .maxXEdge])
        {
            let size = CGSize(
                width: CGFloat(trimmed.width) / cached.scale,
                height: CGFloat(trimmed.height) / cached.scale
            )
            captured = NSImage(cgImage: trimmed, size: size)
        }
        return appState.itemIconStore.image(for: item, captured: captured) ?? NSImage()
    }

    private var appIcon: NSImage? {
        guard let app = item.sourceApplication else {
            return nil
        }
        switch item.tag.namespace {
        case .controlCenter, .systemUIServer, .textInputMenuAgent:
            return controlCenterIcon
        default:
            return app.icon
        }
    }

    private var backgroundShape: some InsettableShape {
        if #available(macOS 26.0, *) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
        } else {
            RoundedRectangle(cornerRadius: 5, style: .circular)
        }
    }

    private var dimension: CGFloat {
        if #available(macOS 26.0, *) { 26 } else { 24 }
    }

    private var padding: CGFloat {
        if #available(macOS 26.0, *) { 6 } else { 8 }
    }

    var body: some View {
        HStack {
            Label {
                labelText
            } icon: {
                labelIcon
            }
            Spacer()
            itemView
        }
        .padding(padding)
    }

    @ViewBuilder
    private var labelText: some View {
        Text(item.displayName)
    }

    @ViewBuilder
    private var labelIcon: some View {
        if let appIcon {
            Image(nsImage: appIcon)
                .resizable()
                .scaledToFit()
                .frame(width: dimension, height: dimension)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.accentColor.gradient)
                .strokeBorder(Color.primary.gradient.quaternary)
                .overlay {
                    Image(systemName: "rectangle.topthird.inset.filled")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.white)
                        .padding(3)
                        .shadow(radius: 2)
                        .accessibilityHidden(true)
                }
                .padding(2.5)
                .shadow(color: .black.opacity(0.1), radius: 2)
                .frame(width: dimension, height: dimension)
        }
    }

    @ViewBuilder
    private var itemView: some View {
        Image(nsImage: itemImage)
            .accessibilityHidden(true)
            .frame(
                width: item.bounds.width,
                height: dimension
            )
            .menuBarItemContainer(
                appState: appState,
                colorInfo: model.averageColorInfo
            )
            .clipShape(backgroundShape)
            .overlay {
                backgroundShape
                    .strokeBorder(.quaternary)
            }
    }
}
