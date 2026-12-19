//
//  LayoutBarItemView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import SwiftUI

// MARK: - LayoutBarItemView

/// A view that displays an image in a menu bar layout view.
final class LayoutBarItemView: NSView {
    private weak var appState: AppState?

    /// Observes the item's image.
    private var imageObserver: ObservationLoop?

    /// Observes the item's rule ("Show Only When…").
    private var ruleObserver: ObservationLoop?

    /// The rule that shows this item only while a condition holds, on or off.
    private var itemRule: AutomationRule? {
        didSet {
            guard itemRule != oldValue else {
                return
            }
            updateRuleToolTip()
            needsDisplay = true
        }
    }

    /// Whether a rule that is on controls the item now.
    private var isControlledByRule: Bool {
        itemRule?.isEnabled == true
    }

    /// The item that the view represents.
    let item: MenuBarItem

    /// Temporary information that the item view retains when it is moved outside
    /// of a layout view.
    ///
    /// When the item view is dragged outside of a layout view, this property is set
    /// to hold the layout view's container view, as well as the index of the item
    /// view in relation to the container's other items. Upon being inserted into a
    /// new layout view, these values are removed. If the item is dropped outside of
    /// a layout view, these values are used to reinsert the item view in its original
    /// layout view.
    var oldContainerInfo: (container: LayoutBarContainer, index: Int)?

    /// A Boolean value that indicates whether the item view is currently inside a container.
    var hasContainer = false

    /// The container the view is dragged from, which stops setting its arranged views
    /// until the dragging session ends.
    private(set) weak var dragSourceContainer: LayoutBarContainer?

    /// The image displayed inside the view: the item's chosen image, its picture or its
    /// app's icon (`ItemIconStore`).
    private var displayImage: NSImage? {
        didSet {
            setFrameSize(displayImage?.size ?? .zero)
            needsDisplay = true
            (superview as? LayoutBarContainer)?.arrangedViewDidResize()
        }
    }

    /// A Boolean value that indicates whether the item view is a dragging placeholder.
    ///
    /// If this value is `true`, the item view does not draw its image.
    var isDraggingPlaceholder = false {
        didSet {
            needsDisplay = true
        }
    }

    /// The process whose responsiveness decides whether the item can be moved: the app
    /// the item belongs to, not Control Center, which owns every item window on macOS 26.
    private var responsivenessPID: pid_t {
        item.sourcePID ?? item.ownerPID
    }

    /// A Boolean value that indicates whether the view is enabled.
    var isEnabled = true {
        didSet {
            needsDisplay = true
        }
    }

    /// Whether the pane may change the arrangement now (``AppState/canEditLayout``).
    private var canEditLayout: Bool {
        appState?.canEditLayout == true
    }

    /// Whether the item belongs to the app under the pointer (macOS 27): a ring in the
    /// accent colour.
    var isSiblingHighlighted = false {
        didSet {
            if isSiblingHighlighted != oldValue {
                needsDisplay = true
            }
        }
    }

    /// The area that tells the pane which app the pointer is on.
    private var hoverArea: NSTrackingArea?

    /// Whether Layout's filter leaves the item out: its picture is dimmed, and the tile stays
    /// reachable and movable.
    var isFilteredOut = false {
        didSet {
            if isFilteredOut != oldValue {
                needsDisplay = true
            }
        }
    }

    /// Creates a view that displays the given menu bar item.
    init(appState: AppState, item: MenuBarItem) {
        self.item = item
        self.appState = appState

        // set the frame to the full item frame size; the image will be centered when displayed
        super.init(frame: CGRect(origin: .zero, size: item.bounds.size))
        unregisterDraggedTypes()

        self.toolTip = item.displayName
        // VoiceOver reads every item as a button with its name and section, and offers the
        // moves as actions (see Accessibility below).
        setAccessibilityElement(true)
        self.isEnabled = item.isMovable && !item.isHeldByMacOS
        if item.isHeldByMacOS {
            self.toolTip = String(localized: "macOS holds this item in place.")
        } else if #available(macOS 27.0, *) {
            // macOS 27 hides whole apps, so an item is placed by its app.
            if item.sourceApplication?.bundleIdentifier == nil {
                self.isEnabled = false
                self.toolTip = String(localized: "macOS 27 hides whole apps, and holzBar can't tell which app this item belongs to.")
            }
        }

        configureObservers()
        configureRuleObserver()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureObservers() {
        guard let appState else {
            return
        }
        let iconStore = appState.itemIconStore
        let item = item
        if let image = iconStore.image(for: item) {
            displayImage = image
        }
        imageObserver = ObservationLoop.observe { iconStore.image(for: item) } onChange: { [weak self] image in
            guard let self, let image else {
                return
            }
            displayImage = image
        }
    }

    /// Follows the item's rule, so the badge and the menu are right when a rule is made,
    /// changed, switched or removed, here or in the Automation pane.
    private func configureRuleObserver() {
        guard let appState, !item.isControlItem else {
            return
        }
        let automation = appState.automation
        let key = appState.itemManager.identityKey(for: item)
        itemRule = automation.itemRule(forKey: key)
        ruleObserver = ObservationLoop.observe { automation.itemRule(forKey: key) } onChange: { [weak self] rule in
            self?.itemRule = rule
        }
    }

    /// Adds the rule to the tooltip of a movable item.
    private func updateRuleToolTip() {
        guard isEnabled else {
            return
        }
        if isControlledByRule, let name = itemRule?.name {
            toolTip = String(localized: "\(item.displayName)\nShown only while the rule \u{201C}\(name)\u{201D} holds")
        } else {
            toolTip = item.displayName
        }
    }

    /// Provides an alert to display when the item view is disabled.
    func provideAlertForDisabledItem() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "Menu bar item is not movable.")
        alert.informativeText = String(localized: "macOS prohibits \u{201C}\(item.displayName)\u{201D} from being moved.")
        return alert
    }

    /// Provides an alert to display when a menu bar item is unresponsive.
    func provideAlertForUnresponsiveItem() -> NSAlert {
        let alert = provideAlertForDisabledItem()
        alert.informativeText = String(localized: "\(item.displayName) is unresponsive. Until it is restarted, it cannot be moved. Movement of other menu bar items may also be affected until this is resolved.")
        return alert
    }

    /// Shows the alert as a sheet on the view's window, unless a sheet is already there.
    ///
    /// A drag reports many events, so this shows one sheet per drag, not a stack of them.
    private func showSheet(_ alert: NSAlert) {
        guard let window, window.attachedSheet == nil else {
            return
        }
        alert.beginSheetModal(for: window, completionHandler: nil)
    }

    /// Draws the image. A template is drawn in the colour that reads on the strip's
    /// background, which is `black` when the strip is bright; drawn as it is, a template is
    /// black, and unreadable on a dark strip.
    private func drawDisplayImage() {
        guard let displayImage else {
            return
        }
        var fraction: CGFloat = isEnabled ? 1.0 : 0.67
        if isFilteredOut {
            fraction *= HolzBarTheme.LayoutList.filteredOutOpacity
        }
        guard displayImage.isTemplate else {
            displayImage.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: fraction)
            return
        }
        let isBright: Bool
        if let colorInfo = appState?.menuBarManager.averageColorInfo {
            isBright = colorInfo.isBright
        } else {
            isBright = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        }
        let color: NSColor = isBright ? .black : .white
        let tinted = NSImage(size: bounds.size, flipped: false) { rect in
            displayImage.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: fraction)
    }

    /// A small eye with a slash at the item's corner: a rule shows this item only sometimes.
    private func drawRuleBadge() {
        let configuration = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
            .applying(.init(paletteColors: [.white]))
        guard let symbol = NSImage(systemSymbolName: "eye.slash.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        else {
            return
        }
        let diameter: CGFloat = 12
        let circle = NSRect(x: bounds.maxX - diameter, y: bounds.maxY - diameter, width: diameter, height: diameter)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: circle).fill()
        let size = symbol.size
        symbol.draw(in: NSRect(
            x: circle.midX - size.width / 2,
            y: circle.midY - size.height / 2,
            width: size.width,
            height: size.height
        ))
    }

    override func draw(_ dirtyRect: NSRect) {
        if !isDraggingPlaceholder {
            drawDisplayImage()
            if isSiblingHighlighted {
                let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
                ring.lineWidth = HolzBarTheme.LayoutList.siblingRingWidth
                NSColor(HolzBarTheme.Palette.accent).setStroke()
                ring.stroke()
            }
            if isControlledByRule {
                drawRuleBadge()
            }
            if Bridging.isProcessUnresponsive(responsivenessPID) {
                let warningImage = NSImage.warning
                let width: CGFloat = 15
                let scale = width / warningImage.size.width
                let size = CGSize(
                    width: width,
                    height: warningImage.size.height * scale
                )
                warningImage.draw(
                    in: CGRect(
                        x: bounds.maxX - size.width,
                        y: bounds.minY,
                        width: size.width,
                        height: size.height
                    )
                )
            }
        }
    }

    // MARK: Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        makeContextMenu()
    }

    /// The item's menu: its hotkey and the other settings of the item.
    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu(title: item.displayName)
        if let appState, !item.isControlItem {
            // "Move to" first: the same move as the VoiceOver actions and the list.
            let moveItem = NSMenuItem(title: String(localized: "Move to"), action: nil, keyEquivalent: "")
            let sections = NSMenu(title: String(localized: "Move to"))
            for name in appState.layoutEditor.availableSections {
                let sectionItem = NSMenuItem(
                    title: name.displayString,
                    action: #selector(moveToSectionFromMenu(_:)),
                    keyEquivalent: ""
                )
                sectionItem.target = self
                sectionItem.tag = MenuBarSection.Name.allCases.firstIndex(of: name) ?? 0
                sectionItem.state = name == section ? .on : .off
                sections.addItem(sectionItem)
            }
            moveItem.submenu = sections
            if !isEnabled {
                // A pinned item, or one without an app on macOS 27; the tooltip says why.
                moveItem.isEnabled = false
                moveItem.toolTip = toolTip
            } else if !canEditLayout {
                moveItem.isEnabled = false
            }
            menu.addItem(moveItem)
            menu.addItem(.separator())
        }
        let hotkeyItem = NSMenuItem(
            title: String(localized: "Set Hotkey…"),
            action: #selector(showHotkeyPopover),
            keyEquivalent: ""
        )
        hotkeyItem.target = self
        menu.addItem(hotkeyItem)
        if let iconStore = appState?.itemIconStore, !item.isControlItem {
            menu.addItem(.separator())
            let choice = iconStore.choice(for: item)
            let chooseImageItem = NSMenuItem(
                title: String(localized: "Choose Image…"),
                action: #selector(chooseImage),
                keyEquivalent: ""
            )
            let useAppIconItem = NSMenuItem(
                title: String(localized: "Use App Icon"),
                action: #selector(useAppIcon),
                keyEquivalent: ""
            )
            useAppIconItem.state = choice == .appIcon ? .on : .off
            useAppIconItem.isEnabled = item.sourceApplication != nil
            let resetImageItem = NSMenuItem(
                title: String(localized: "Reset Image"),
                action: #selector(resetImage),
                keyEquivalent: ""
            )
            resetImageItem.isEnabled = choice != nil
            for menuItem in [chooseImageItem, useAppIconItem, resetImageItem] {
                menuItem.target = self
                menu.addItem(menuItem)
            }
            menu.autoenablesItems = false
            menu.addItem(.separator())
        }
        if appState != nil, !item.isControlItem {
            let ruleItem = NSMenuItem(
                title: itemRule == nil
                    ? String(localized: "Show Only When…")
                    : String(localized: "Edit Rule…"),
                action: #selector(editItemRule),
                keyEquivalent: ""
            )
            ruleItem.target = self
            menu.addItem(ruleItem)
            if itemRule != nil {
                let removeItem = NSMenuItem(
                    title: String(localized: "Remove Rule"),
                    action: #selector(removeItemRule),
                    keyEquivalent: ""
                )
                removeItem.target = self
                menu.addItem(removeItem)
            }
        }
        if let watcher = appState?.itemChangeWatcher, !item.isControlItem {
            let changeItem = NSMenuItem(
                title: String(localized: "Show When It Changes"),
                action: #selector(toggleRevealOnChange),
                keyEquivalent: ""
            )
            changeItem.state = watcher.isRevealedOnChange(item) ? .on : .off
            changeItem.target = self
            menu.addItem(changeItem)
        }
        return menu
    }

    /// Lets the user choose an image for the item.
    @objc private func moveToSectionFromMenu(_ sender: NSMenuItem) {
        let names = MenuBarSection.Name.allCases
        guard names.indices.contains(sender.tag), names[sender.tag] != section else {
            return
        }
        let target = names[sender.tag]
        move(to: target)
    }

    @objc private func chooseImage() {
        appState?.itemIconStore.chooseImage(for: item)
    }

    /// Shows the app's icon for the item.
    @objc private func useAppIcon() {
        appState?.itemIconStore.useAppIcon(for: item)
    }

    /// Goes back to the item's own picture.
    @objc private func resetImage() {
        appState?.itemIconStore.reset(for: item)
    }

    /// Opens the item's rule in the Menu Bar Layout pane: a new one, or the one it has.
    @objc private func editItemRule() {
        guard let appState else {
            return
        }
        appState.navigationState.itemRuleTarget = ItemRuleTarget(
            key: appState.itemManager.identityKey(for: item),
            name: item.displayName
        )
    }

    /// Removes the item's rule. The item stays where the rule put it.
    @objc private func removeItemRule() {
        guard let appState else {
            return
        }
        appState.automation.removeItemRule(forKey: appState.itemManager.identityKey(for: item))
    }

    /// Marks or unmarks the item "Show When It Changes".
    @objc private func toggleRevealOnChange() {
        guard let watcher = appState?.itemChangeWatcher else {
            return
        }
        watcher.setRevealedOnChange(!watcher.isRevealedOnChange(item), for: item)
    }

    /// Opens the item's menu below it, from the keyboard or VoiceOver.
    private func showContextMenu() {
        makeContextMenu().popUp(positioning: nil, at: CGPoint(x: 0, y: -4), in: self)
    }

    // MARK: Keyboard

    /// The section whose row shows the item.
    private var section: MenuBarSection.Name? {
        (superview as? LayoutBarContainer)?.section
    }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        appState?.layoutEditor.highlightApp(of: item)
    }

    override func mouseExited(with event: NSEvent) {
        appState?.layoutEditor.clearHighlight(of: item)
    }

    override func becomeFirstResponder() -> Bool {
        let didBecome = super.becomeFirstResponder()
        if didBecome {
            appState?.layoutEditor.highlightApp(of: item)
        }
        return didBecome
    }

    override func resignFirstResponder() -> Bool {
        let didResign = super.resignFirstResponder()
        if didResign {
            appState?.layoutEditor.clearHighlight(of: item)
        }
        return didResign
    }

    override var canBecomeKeyView: Bool { true }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
    }

    override func keyDown(with event: NSEvent) {
        let keyCode = Int(event.keyCode)
        let modifiers = Modifiers(nsEventFlags: event.modifierFlags)
        // Undo and redo, which the Edit menu would do: holzBar hides its main menu.
        if keyCode == KeyCode.z.rawValue, modifiers == .command || modifiers == [.command, .shift] {
            let undoManager = appState?.navigationState.settingsWindow?.undoManager
            if modifiers == .command {
                undoManager?.undo()
            } else {
                undoManager?.redo()
            }
            return
        }
        guard let command = LayoutKeys.command(keyCode: keyCode, modifiers: modifiers) else {
            super.keyDown(with: event)
            return
        }
        perform(command)
    }

    /// Performs what a key in the Layout pane asks for.
    private func perform(_ command: LayoutKeys.Command) {
        switch command {
        case .focus:
            LayoutBarRouter.shared.moveFocus(from: self, command: command)
        case .moveWithinSection(let step):
            moveWithinSection(by: step)
        case .moveToSection(let target):
            guard
                let appState,
                let section,
                let index = MenuBarSection.Name.allCases.firstIndex(of: section)
            else {
                return
            }
            let sectionCount = appState.settings.advanced.enableAlwaysHiddenSection ? 3 : 2
            guard
                let targetIndex = LayoutKeys.sectionIndex(for: target, from: index, sectionCount: sectionCount)
            else {
                NSSound.beep()
                return
            }
            move(to: MenuBarSection.Name.allCases[targetIndex])
        case .openMenu:
            showContextMenu()
        }
    }

    /// Whether the item can be moved; otherwise beeps and says why.
    private func checkMovable() -> Bool {
        guard canEditLayout else {
            NSSound.beep()
            return false
        }
        guard isEnabled, !Bridging.isProcessUnresponsive(responsivenessPID) else {
            NSSound.beep()
            Self.announce(toolTip ?? String(localized: "Menu bar item is not movable."))
            return false
        }
        return true
    }

    /// Moves the item one place left (`-1`) or right (`1`) within its section.
    private func moveWithinSection(by step: Int) {
        guard
            checkMovable(),
            let appState,
            appState.layoutEditor.ordersItems,
            let container = superview as? LayoutBarContainer,
            let index = container.arrangedViews.firstIndex(of: self),
            container.arrangedViews.indices.contains(index + step)
        else {
            NSSound.beep()
            return
        }
        let neighbour = container.arrangedViews[index + step].item
        if appState.layoutEditor.recordsChanges {
            // Into the drawing; Apply lays the bar out.
            if appState.layoutEditor.recordMove(item, relativeTo: neighbour, isRight: step > 0) {
                Self.announce(step < 0
                    ? String(localized: "\(item.displayName) moved left")
                    : String(localized: "\(item.displayName) moved right"))
            } else {
                NSSound.beep()
            }
            return
        }
        let destination: MenuBarItemManager.MoveDestination = step < 0 ? .leftOfItem(neighbour) : .rightOfItem(neighbour)
        let announcement = step < 0
            ? String(localized: "\(item.displayName) moved left")
            : String(localized: "\(item.displayName) moved right")
        LayoutBarMoves.move(
            item,
            to: destination,
            appState: appState,
            actionName: String(localized: "Move \(item.displayName)"),
            announcement: announcement
        )
    }

    /// Moves the item to another section.
    private func move(to section: MenuBarSection.Name) {
        guard checkMovable(), let appState else {
            return
        }
        // The one path of the tiles, their VoiceOver actions and the list.
        if !appState.layoutEditor.moveFromPane(item, to: section) {
            NSSound.beep()
        }
    }

    /// Asks VoiceOver to read a message.
    static func announce(_ message: String) {
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }

    // MARK: Accessibility

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        guard let section else {
            return item.displayName
        }
        return String(localized: "\(item.displayName), \(section.displayString)")
    }

    override func accessibilityHelp() -> String? {
        isEnabled ? nil : toolTip
    }

    override func accessibilityPerformPress() -> Bool {
        showContextMenu()
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions = [NSAccessibilityCustomAction]()
        if isEnabled, canEditLayout, let section, let appState {
            let moves: [(MenuBarSection.Name, String, Selector)] = [
                (.visible, String(localized: "Move to Visible"), #selector(accessibilityMoveToVisible)),
                (.hidden, String(localized: "Move to Hidden"), #selector(accessibilityMoveToHidden)),
                (.alwaysHidden, String(localized: "Move to Always Hidden"), #selector(accessibilityMoveToAlwaysHidden)),
            ]
            for (name, title, selector) in moves where name != section {
                if name == .alwaysHidden, !appState.settings.advanced.enableAlwaysHiddenSection {
                    continue
                }
                actions.append(NSAccessibilityCustomAction(name: title, target: self, selector: selector))
            }
            actions.append(NSAccessibilityCustomAction(name: String(localized: "Move Left"), target: self, selector: #selector(accessibilityMoveLeft)))
            actions.append(NSAccessibilityCustomAction(name: String(localized: "Move Right"), target: self, selector: #selector(accessibilityMoveRight)))
        }
        if appState != nil, !item.isControlItem {
            actions.append(NSAccessibilityCustomAction(
                name: itemRule == nil ? String(localized: "Show Only When…") : String(localized: "Edit Rule…"),
                target: self,
                selector: #selector(accessibilityEditItemRule)
            ))
            if itemRule != nil {
                actions.append(NSAccessibilityCustomAction(
                    name: String(localized: "Remove Rule"),
                    target: self,
                    selector: #selector(accessibilityRemoveItemRule)
                ))
            }
        }
        actions.append(NSAccessibilityCustomAction(name: String(localized: "Set Hotkey…"), target: self, selector: #selector(accessibilitySetHotkey)))
        return actions
    }

    @objc private func accessibilityEditItemRule() -> Bool {
        editItemRule()
        return true
    }

    @objc private func accessibilityRemoveItemRule() -> Bool {
        removeItemRule()
        return true
    }

    @objc private func accessibilityMoveToVisible() -> Bool {
        move(to: .visible)
        return true
    }

    @objc private func accessibilityMoveToHidden() -> Bool {
        move(to: .hidden)
        return true
    }

    @objc private func accessibilityMoveToAlwaysHidden() -> Bool {
        move(to: .alwaysHidden)
        return true
    }

    @objc private func accessibilityMoveLeft() -> Bool {
        moveWithinSection(by: -1)
        return true
    }

    @objc private func accessibilityMoveRight() -> Bool {
        moveWithinSection(by: 1)
        return true
    }

    @objc private func accessibilitySetHotkey() -> Bool {
        showHotkeyPopover()
        return true
    }

    /// Shows a recorder for the hotkey that opens the item's menu.
    @objc private func showHotkeyPopover() {
        guard let appState else {
            return
        }
        let key = appState.itemManager.identityKey(for: item)
        let hotkey = appState.settings.hotkeys.hotkey(for: .openItem(key))
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: ItemHotkeyView(hotkey: hotkey, settings: appState.settings.hotkeys, itemName: item.displayName)
        )
        popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)

        guard canEditLayout else {
            return
        }

        guard isEnabled else {
            showSheet(provideAlertForDisabledItem())
            return
        }

        guard !Bridging.isProcessUnresponsive(responsivenessPID) else {
            showSheet(provideAlertForUnresponsiveItem())
            return
        }

        // Data doesn't matter, but we do need to set the type.
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setData(Data(), forType: .layoutBarItem)

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        draggingItem.setDraggingFrame(bounds, contents: displayImage)

        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }
}

// MARK: LayoutBarItemView: NSDraggingSource
extension LayoutBarItemView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .move
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        // make sure the container doesn't update its arranged views and that items
        // aren't arranged during a dragging session
        if let container = superview as? LayoutBarContainer {
            container.canSetArrangedViews = false
            dragSourceContainer = container
        }

        // prevent the dragging image from animating back to its original location
        session.animatesToStartingPositionsOnCancelOrFail = false

        // A profile bound to a display or a Space waits until the drop.
        appState?.profiles.isLayoutDragInProgress = true
        appState?.layoutEditor.highlightApp(of: item)

        // async to prevent the view from disappearing before the dragging image appears
        Task {
            self.isDraggingPlaceholder = true
        }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let sourceContainer = dragSourceContainer
        defer {
            // always remove container info at the end of a session
            oldContainerInfo = nil
            appState?.profiles.isLayoutDragInProgress = false
            appState?.layoutEditor.clearHighlight(of: item)
            // The source row follows the item cache again: after a drop that moves the item
            // the move's cache change updates the rows. A drag that moved nothing (dropped
            // outside every row, cancelled, or refused by the row) puts them back to the
            // cache now, which may also have changed during the drag.
            dragSourceContainer = nil
            sourceContainer?.canSetArrangedViews = true
            // A drawing changed by the drop shows in the rows once the drag has ended.
            if operation.isEmpty || appState?.layoutEditor.draft != nil {
                LayoutBarRouter.shared.showItemCache()
            }
        }

        // since the session's `animatesToStartingPositionsOnCancelOrFail` property was
        // set to false when the session began (above), there is no delay between the user
        // releasing the dragging item and this method being called; thus, `isDraggingPlaceholder`
        // only needs to be updated here; if we ever decide we want animation, it may also
        // need to be updated inside `performDragOperation(_:)` on `LayoutBarPaddingView`
        isDraggingPlaceholder = false

        // if the drop occurs outside of a container, reinsert the view into its original
        // container at its original index
        if !hasContainer {
            // The row stays as it was during the drag, unless it was rebuilt meanwhile.
            guard
                let (container, index) = oldContainerInfo,
                !container.arrangedViews.contains(where: { $0.item.tag == item.tag })
            else {
                return
            }
            container.shouldAnimateNextLayoutPass = false
            container.arrangedViews.insert(self, at: min(index, container.arrangedViews.count))
        }
    }
}

extension LayoutBarItemView: NSAccessibilityLayoutItem { }

// MARK: - ItemHotkeyView

/// The hotkey recorder for opening one item's menu.
private struct ItemHotkeyView: View {
    let hotkey: Hotkey
    let settings: HotkeysSettings
    let itemName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Open \u{201C}\(itemName)\u{201D} with a hotkey")
                .font(.headline)
            HotkeyRecorder(hotkey: hotkey, settings: settings) {
                Text("Hotkey")
            }
        }
        .padding()
        .frame(width: 320)
    }
}

// MARK: Layout Bar Item Pasteboard Type
extension NSPasteboard.PasteboardType {
    static let layoutBarItem = Self("\(Constants.bundleIdentifier).layout-bar-item")
}
