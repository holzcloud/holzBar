//
//  ControlItem.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import Observation
import OSLog

// MARK: - ControlItem

/// A status item that controls a section in the menu bar.
@MainActor
@Observable
final class ControlItem {
    /// An identifier for a control item.
    nonisolated enum Identifier: String, CaseIterable {
        /// The identifier for the control item for the visible section.
        case visible = "holzBar.ControlItem.Visible"
        /// The identifier for the control item for the hidden section.
        case hidden = "holzBar.ControlItem.Hidden"
        /// The identifier for the control item for the always-hidden section.
        case alwaysHidden = "holzBar.ControlItem.AlwaysHidden"

        /// A tag for the control item with this identifier.
        var tag: MenuBarItemTag {
            switch self {
            case .visible: .visibleControlItem
            case .hidden: .hiddenControlItem
            case .alwaysHidden: .alwaysHiddenControlItem
            }
        }

        /// Returns the length associated with this identifier and
        /// the given hiding state.
        @MainActor
        func length(for state: HidingState) -> CGFloat {
            switch self {
            case .visible:
                Lengths.standard
            case .hidden, .alwaysHidden:
                switch state {
                case .showSection:
                    Lengths.standard
                case .hideSection:
                    // macOS 27 discards status items wider than the status area, so the
                    // section is concealed by `Concealer27` instead of pushed off screen.
                    if #available(macOS 27.0, *) { Lengths.standard } else { Lengths.expanded }
                }
            }
        }
    }

    /// A hiding state for a control item.
    nonisolated enum HidingState {
        case showSection
        case hideSection
    }

    /// A namespace for control item lengths.
    private enum Lengths {
        static let standard: CGFloat = NSStatusItem.variableLength
        static let expanded: CGFloat = 10_000
    }

    /// Storage for a control item's underlying status item.
    ///
    /// It lives as long as its control item, which lives as long as holzBar runs.
    private final class StatusItemStorage {
        let statusItem: NSStatusItem
        let constraint: NSLayoutConstraint?

        /// Creates a new storage instance.
        @MainActor
        init(controlItem: ControlItem) {
            ControlItemDefaults.preflightSetup(for: controlItem)

            self.statusItem = NSStatusBar.system.statusItem(withLength: 0)
            self.statusItem.autosaveName = controlItem.identifier.rawValue
            // On macOS 26, holzBar recognises its own items' windows by their frames.
            OwnStatusItemWindows.register(statusItem, for: controlItem.identifier)

            if let button = statusItem.button {
                // This could break in a new macOS release, but we need this constraint in order to
                // be able to hide the status item when the `ShowSectionDividers` setting is disabled.
                // A previous implementation used `statusItem.isVisible`, which was more robust, but
                // would completely remove the status item. With the current set of features, we use
                // the control item positions to determine the items in each section, so we need the
                // status item to be present if its section is enabled. The new solution is to remove
                // a constraint from the item's content view prevents it from having a length of zero.
                // Then, we set the length. FIXME: Find a replacement for this.
                if
                    let constraints = button.window?.contentView?.constraintsAffectingLayout(for: .horizontal),
                    let constraint = constraints.first(where: Predicates.controlItemConstraint(button: button))
                {
                    assert(constraints.filter(Predicates.controlItemConstraint(button: button)).count == 1)
                    self.constraint = constraint
                } else {
                    self.constraint = nil
                }

                // On macOS 27, holzBar finds its own items through Accessibility by this identifier.
                button.setAccessibilityIdentifier(controlItem.identifier.rawValue)
                button.target = controlItem
                button.action = #selector(controlItem.performAction)
                button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            } else {
                self.constraint = nil
            }
        }
    }

    /// The control item's hiding state.
    var state = HidingState.hideSection {
        didSet {
            updateStatusItem()
        }
    }

    /// The control item's window.
    private(set) var window: NSWindow?

    /// The control item's frame.
    private(set) var frame: CGRect?

    /// The control item's screen.
    private(set) var screen: NSScreen?

    /// The control item's frame, if it is onscreen.
    private(set) var onScreenFrame: CGRect?

    /// The control item's identifier.
    let identifier: Identifier

    /// Lazy storage for the control item's underlying status item.
    @ObservationIgnored private lazy var storage = StatusItemStorage(controlItem: self)

    /// The shared app state.
    @ObservationIgnored private weak var appState: AppState?

    /// A Boolean value that indicates whether the divider's length is stepping now, so the
    /// items beside it are still on their way. Readers of item positions wait for the end
    /// (see ``MenuBarManager``).
    @ObservationIgnored private(set) var isAnimatingLength = false

    /// The length the divider was asked to have last, which is where a movement that may
    /// still be running ends; `nil` before the first assignment.
    @ObservationIgnored private var lengthTarget: CGFloat?

    /// The numeric length the stepping assigned last; `nil` at rest.
    @ObservationIgnored private var steppedLength: Double?

    /// Runs the steps of a movement of the divider's length.
    @ObservationIgnored private let stepRunner = RevealStepRunner()

    /// Observers of the settings that decide the item's look and presence.
    @ObservationIgnored private var observers = [ObservationLoop]()

    /// Key-value observers of the status item and its button.
    @ObservationIgnored private var statusItemObservations = [NSKeyValueObservation]()

    /// Key-value observers of the item's window and screen.
    @ObservationIgnored private var windowObservations = [NSKeyValueObservation]()

    /// Key-value observer of the screen's frame.
    @ObservationIgnored private var screenObservation: NSKeyValueObservation?

    /// A Boolean value that indicates whether the fallback from an undecodable
    /// custom icon to the default icon has been logged.
    @ObservationIgnored private var didLogCustomIconFallback = false

    /// The dot over holzBar's icon while another app uses the microphone or a camera.
    ///
    /// On macOS 27 Control Centre's capture indicator is not drawn while holzBar conceals
    /// items, so holzBar marks its own icon instead; never while nothing is concealed.
    @ObservationIgnored private var captureDot: CaptureDotView?

    /// The capsule with the number of hidden items over holzBar's icon, while that setting is on
    /// and items are hidden.
    @ObservationIgnored private var countBadgeView: CountBadgeView?

    /// The badge the capsule shows now; `nil` while none is drawn.
    @ObservationIgnored private var drawnCountBadge: HiddenItemCount.Badge?

    /// A Boolean value that indicates whether the icon's tooltip and accessibility value are set.
    @ObservationIgnored private var hasIconDescription = false

    /// Follows the count of hidden items for the badge. It exists only while the setting is on;
    /// with the setting off nothing observes the item cache for the badge.
    @ObservationIgnored private var countObserver: ObservationLoop?

    /// Follows the setting that shows the number of hidden items.
    @ObservationIgnored private var countSettingObserver: ObservationLoop?

    /// Logger for the control item.
    private static let logger = Logger(category: "ControlItem")

    /// What holzBar's icon shows while another app records; `nil` for the dividers and before
    /// macOS 27.
    private var captureBadge: CaptureBadge? {
        guard identifier == .visible, #available(macOS 27.0, *) else {
            return nil
        }
        return appState?.captureBadge27
    }

    /// The control item's underlying status item.
    private var statusItem: NSStatusItem {
        storage.statusItem
    }

    /// A horizontal constraint for the control item's content view.
    private var constraint: NSLayoutConstraint? {
        storage.constraint
    }

    /// A Boolean value that indicates whether the control item serves as
    /// a divider between sections.
    var isSectionDivider: Bool {
        identifier != .visible
    }

    /// A Boolean value that indicates whether the control item is currently
    /// displayed in the menu bar.
    var isAddedToMenuBar: Bool {
        statusItem.isVisible
    }

    /// The corresponding section name for the control item.
    var sectionName: MenuBarSection.Name {
        switch identifier {
        case .visible: .visible
        case .hidden: .hidden
        case .alwaysHidden: .alwaysHidden
        }
    }

    /// Creates a control item with the given identifier.
    init(identifier: Identifier) {
        self.identifier = identifier
    }

    /// Performs the initial setup of the control item.
    func performSetup(with appState: AppState) {
        self.appState = appState
        configureObservers()
    }

    /// Configures the internal observers for the control item.
    private func configureObservers() {
        updateStatusItem()

        statusItemObservations.append(
            statusItem.observe(\.isVisible, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in
                    self?.statusItemVisibilityDidChange()
                }
            }
        )

        if let button = statusItem.button {
            statusItemObservations.append(
                button.observe(\.window, options: [.initial, .new]) { [weak self] button, _ in
                    Task { @MainActor in
                        self?.windowDidChange(button.window)
                    }
                }
            )
        }

        guard let appState else {
            return
        }

        observers.append(
            ObservationLoop.observe { appState.isDraggingMenuBarItem } onChange: { [weak self] _ in
                // Redraw when a drag ends too, so the dividers drop the drag marker and width.
                self?.updateStatusItem()
            }
        )

        let general = appState.settings.general
        let advanced = appState.settings.advanced

        if identifier == .visible {
            observers.append(
                ObservationLoop.observe { general.showHolzBarIcon } onChange: { [weak self] _ in
                    self?.updateMenuBarPresence()
                }
            )
            observers.append(
                ObservationLoop.observe {
                    (general.holzBarIcon, general.customHolzBarIconIsTemplate)
                } onChange: { [weak self] _ in
                    self?.updateStatusItem()
                }
            )
            if #available(macOS 27.0, *) {
                observers.append(
                    ObservationLoop.observe { appState.captureBadge27 } onChange: { [weak self] _ in
                        self?.updateMenuBarPresence()
                        self?.updateStatusItem()
                    }
                )
            }
            countSettingObserver = ObservationLoop.observe { general.showsHiddenItemCount } onChange: { [weak self] _ in
                self?.updateCountObserver()
            }
            updateCountObserver()
        }

        if identifier == .alwaysHidden {
            observers.append(
                ObservationLoop.observe { advanced.enableAlwaysHiddenSection } onChange: { [weak self] _ in
                    self?.updateMenuBarPresence()
                }
            )
        }

        if isSectionDivider {
            // The dividers come out of the menu bar while the manager is switched off and return
            // when it is switched on.
            observers.append(
                ObservationLoop.observe { general.managesMenuBar } onChange: { [weak self] _ in
                    self?.updateMenuBarPresence()
                }
            )
            observers.append(
                ObservationLoop.observe { advanced.sectionDividerStyle } onChange: { [weak self] _ in
                    self?.updateStatusItem()
                }
            )
        }
    }

    /// Follows the status item's visibility: the section's hotkey works only while the
    /// item is in the menu bar, and the item is put back where it has to be.
    private func statusItemVisibilityDidChange() {
        let isVisible = statusItem.isVisible
        if
            let menuBarManager = appState?.menuBarManager,
            let section = menuBarManager.section(withName: sectionName),
            let hotkey = section.hotkey
        {
            if isVisible {
                hotkey.enable()
            } else {
                hotkey.disable()
            }
        }
        updateMenuBarPresence()
    }

    /// Adds the item to the menu bar or removes it, as its settings say.
    ///
    /// The hidden section's divider must always be in the menu bar, but it can still
    /// be dragged out of it with Command held down. Nothing brought it back, and the
    /// hidden section was gone for good (jordanbaird/Ice#619).
    private func updateMenuBarPresence() {
        guard let appState else {
            return
        }
        switch identifier {
        case .visible:
            // The icon also shows while it carries the capture dot.
            if CaptureIndicator.showsHolzBarIcon(isIconEnabled: appState.settings.general.showHolzBarIcon, badge: captureBadge) {
                addToMenuBar()
            } else {
                removeFromMenuBar()
            }
        case .hidden:
            // With the manager switched off the divider stays out; its preferred position is
            // kept, so it returns to its place when the manager is switched on.
            if ManagerSwitch.dividerBelongsInMenuBar(
                isAlwaysHidden: false,
                alwaysHiddenEnabled: appState.settings.advanced.enableAlwaysHiddenSection,
                isOn: appState.settings.general.managesMenuBar
            ) {
                if !statusItem.isVisible {
                    addToMenuBar()
                }
            } else {
                removeFromMenuBar()
            }
        case .alwaysHidden:
            if ManagerSwitch.dividerBelongsInMenuBar(
                isAlwaysHidden: true,
                alwaysHiddenEnabled: appState.settings.advanced.enableAlwaysHiddenSection,
                isOn: appState.settings.general.managesMenuBar
            ) {
                addToMenuBar()
            } else {
                removeFromMenuBar()
            }
        }
    }

    /// Records the item's new window and follows its frame and screen.
    private func windowDidChange(_ newWindow: NSWindow?) {
        window = newWindow
        windowObservations.removeAll()
        guard let newWindow else {
            return
        }
        windowObservations = [
            newWindow.observe(\.frame, options: [.initial, .new]) { [weak self] window, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.window === window, frame != window.frame else {
                        return
                    }
                    frame = window.frame
                    updateOnScreenFrame()
                    // A change of the bar's height moves the icon, and the dot with it.
                    positionCaptureDot()
                    positionCountBadge()
                }
            },
            newWindow.observe(\.screen, options: [.initial, .new]) { [weak self] window, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.window === window else {
                        return
                    }
                    screenDidChange(window.screen)
                }
            },
        ]
    }

    /// Records the item's new screen and follows its frame.
    private func screenDidChange(_ newScreen: NSScreen?) {
        if screen !== newScreen {
            screen = newScreen
        }
        screenObservation = newScreen?.observe(\.frame, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.updateOnScreenFrame()
            }
        }
        updateOnScreenFrame()
    }

    /// Updates ``onScreenFrame`` from the item's frame and its screen's frame.
    private func updateOnScreenFrame() {
        guard let frame, let screen else {
            return
        }
        let newValue: CGRect? = screen.frame.intersects(frame) ? frame : nil
        if onScreenFrame != newValue {
            onScreenFrame = newValue
        }
    }

    /// Updates the appearance of the status item using the current hiding state.
    private func updateStatusItem() {
        guard
            let appState,
            let button = statusItem.button
        else {
            return
        }

        button.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
        button.title = ""
        button.image = nil

        switch identifier {
        case .visible:
            updateStatusItemVisibility(true)
            button.appearsDisabled = false

            let icon = appState.settings.general.holzBarIcon

            // We can usually just create the image directly from the icon.
            var image = switch state {
            case .showSection: icon.visible.nsImage(for: appState)
            case .hideSection: icon.hidden.nsImage(for: appState)
            }

            if case .custom = icon.name {
                if let originalImage = image {
                    // Custom icons need to be resized to fit inside the button.
                    let originalWidth = originalImage.size.width
                    let originalHeight = originalImage.size.height
                    let ratio = max(originalWidth / 25, originalHeight / 17)
                    let newSize = CGSize(width: originalWidth / ratio, height: originalHeight / ratio)
                    image = originalImage.resized(to: newSize)
                } else {
                    // A stored custom icon the bitmap decoder refuses, such as an SVG or PDF
                    // icon imported from Ice, falls back to the default icon instead of
                    // leaving the holzBar icon an empty slot.
                    if !didLogCustomIconFallback {
                        didLogCustomIconFallback = true
                        Self.logger.notice("Custom icon could not be decoded, so using the default icon")
                    }
                    let defaultIcon = ControlItemImageSet.defaultHolzBarIcon
                    image = switch state {
                    case .showSection: defaultIcon.visible.nsImage(for: appState)
                    case .hideSection: defaultIcon.hidden.nsImage(for: appState)
                    }
                }
            }

            button.image = image
            updateCaptureDot(on: button)
            updateCountBadge(on: button)
            updateIconDescription(on: button)
        case .hidden, .alwaysHidden:
            if #available(macOS 27.0, *) {
                // holzBar is signed locally, so MenuBarAgent drops its items whenever anything is
                // concealed (measured on macOS 27.0). A divider is therefore never drawn, yet a
                // standard-width status item still holds 18 points of the bar, which reads as a
                // gap between the neighbouring icons. Sections come from the saved layout on 27,
                // so the dividers only have to stay in the bar, not to take up room in it.
                updateStatusItemVisibility(false)
                button.appearsDisabled = true
                button.isHighlighted = false
                return
            }
            switch state {
            case .showSection:
                switch appState.settings.advanced.sectionDividerStyle {
                case .noDivider:
                    updateStatusItemVisibility(false)
                    button.appearsDisabled = true
                    button.isHighlighted = false

                    if appState.isDraggingMenuBarItem && appState.settings.advanced.showAllSectionsOnUserDrag {
                        // We still want a subtle marker between sections.
                        button.title = "|"
                    }
                case .chevron:
                    updateStatusItemVisibility(true)
                    button.appearsDisabled = false

                    button.image = switch identifier {
                    case .hidden:
                        ControlItemImage.builtin(.chevronLarge).nsImage(for: appState)
                    case .alwaysHidden:
                        ControlItemImage.builtin(.chevronSmall).nsImage(for: appState)
                    case .visible: nil
                    }
                }
            case .hideSection:
                updateStatusItemVisibility(true)
                button.appearsDisabled = true
                button.isHighlighted = false
            }
        }
    }

    /// Shows or hides the dot over holzBar's icon. What it means is said by
    /// ``updateIconDescription(on:)``.
    ///
    /// The status item's length never changes for the dot, so the bar does not reflow on
    /// macOS 27.
    private func updateCaptureDot(on button: NSStatusBarButton) {
        guard let badge = captureBadge else {
            if captureDot != nil {
                captureDot?.removeFromSuperview()
                captureDot = nil
            }
            return
        }
        let dot = captureDot ?? CaptureDotView()
        if dot.superview !== button {
            button.addSubview(dot)
        }
        captureDot = dot
        dot.color = badge.showsCamera ? .systemGreen : .systemOrange
        positionCaptureDot()
    }

    /// Sets the icon's tooltip and accessibility value to say what its decorations mean: what is
    /// in use (the capture dot) and how many items are hidden (the count badge), both when both
    /// show.
    ///
    /// One function owns the three, so neither decoration clears the other's description. The
    /// accessibility label stays holzBar's name, so VoiceOver still names the control that shows
    /// and hides items and reads the rest as its value. A button that never had a description is
    /// left alone.
    private func updateIconDescription(on button: NSStatusBarButton) {
        var sentences = [String]()
        if let badge = captureBadge {
            let sentence = switch badge {
            case .microphone: String(localized: "Microphone in use")
            case .camera: String(localized: "Camera in use")
            case .cameraAndMicrophone: String(localized: "Camera and microphone in use")
            }
            sentences.append(sentence)
        }
        if let drawnCountBadge {
            sentences.append(String(localized: "\(drawnCountBadge.count) hidden items"))
        }
        guard !sentences.isEmpty else {
            if hasIconDescription {
                hasIconDescription = false
                button.toolTip = nil
                button.setAccessibilityLabel(nil)
                button.setAccessibilityValue(nil)
            }
            return
        }
        let description = sentences.joined(separator: ". ")
        hasIconDescription = true
        button.toolTip = description
        button.setAccessibilityLabel(Constants.displayName)
        button.setAccessibilityValue(description)
    }

    /// Places the capture dot at the top trailing corner of the drawn icon, overlapping it.
    private func positionCaptureDot() {
        guard let captureDot, let button = statusItem.button else {
            return
        }
        let imageRect = button.cell?.imageRect(forBounds: button.bounds) ?? button.bounds
        let diameter = CaptureDotView.diameter
        let x = min(imageRect.maxX - diameter + 1, button.bounds.maxX - diameter)
        let y = if button.isFlipped {
            max(imageRect.minY - 1, button.bounds.minY)
        } else {
            min(imageRect.maxY - diameter + 1, button.bounds.maxY - diameter)
        }
        captureDot.frame = CGRect(x: x, y: y, width: diameter, height: diameter)
    }

    // MARK: Count Badge

    /// The badge for the number of hidden items, or `nil` for none.
    ///
    /// While the setting is off this reads the setting and nothing else, so no observer of
    /// the item cache is ever armed for the badge.
    private func currentCountBadge() -> HiddenItemCount.Badge? {
        guard let appState, appState.settings.general.showsHiddenItemCount else {
            return nil
        }
        let hidden = appState.itemManager.itemCache[.hidden].count { !$0.isControlItem }
        let isSectionHidden = appState.menuBarManager.controlItem(withName: .hidden)?.state == .hideSection
        let isHiding = isSectionHidden && !appState.navigationState.isShelfPresented
        return HiddenItemCount.badge(
            hidden: hidden,
            alwaysHidden: 0,
            includesAlwaysHidden: false,
            isHiding: isHiding,
            isEnabled: true
        )
    }

    /// Starts or stops following the count of hidden items, as the setting says, and redraws.
    private func updateCountObserver() {
        if appState?.settings.general.showsHiddenItemCount == true {
            if countObserver == nil {
                countObserver = ObservationLoop.observe { [weak self] in
                    self?.currentCountBadge()
                } onChange: { [weak self] _ in
                    self?.updateStatusItem()
                }
            }
        } else {
            countObserver?.cancel()
            countObserver = nil
        }
        updateStatusItem()
    }

    /// Shows, updates or removes the capsule with the number of hidden items.
    ///
    /// The status item's length never changes for the badge, so the bar does not reflow.
    private func updateCountBadge(on button: NSStatusBarButton) {
        guard let badge = currentCountBadge() else {
            if countBadgeView != nil {
                countBadgeView?.removeFromSuperview()
                countBadgeView = nil
            }
            drawnCountBadge = nil
            return
        }
        let view = countBadgeView ?? CountBadgeView()
        if view.superview !== button {
            button.addSubview(view)
        }
        countBadgeView = view
        if drawnCountBadge != badge || view.text != badge.text {
            view.text = badge.text
        }
        drawnCountBadge = badge
        view.frame.size.width = CountBadgeView.width(for: badge.text)
        positionCountBadge()
    }

    /// Places the count badge at the bottom trailing corner of the drawn icon, overlapping it
    /// and kept inside the button; the capture dot keeps the top trailing corner.
    private func positionCountBadge() {
        guard let countBadgeView, let button = statusItem.button else {
            return
        }
        let imageRect = button.cell?.imageRect(forBounds: button.bounds) ?? button.bounds
        let width = countBadgeView.frame.width
        let height = CountBadgeView.height
        let x = max(min(imageRect.maxX - width + 2, button.bounds.maxX - width), button.bounds.minX)
        let y = if button.isFlipped {
            min(imageRect.maxY - height + 1, button.bounds.maxY - height)
        } else {
            max(imageRect.minY - 1, button.bounds.minY)
        }
        countBadgeView.frame = CGRect(x: x, y: y, width: width, height: height)
    }

    /// Updates the visibility of the status item.
    ///
    /// The hidden and always-hidden control items must always be present in
    /// the menu bar, as we use their positions to determine the items in each
    /// section. Setting `statusItem.isVisible` to `false` completely removes
    /// the item. Instead, we toggle the width constraint on the item's content
    /// view, update the item's length, then adjust the content size of the
    /// item's window if needed.
    private func updateStatusItemVisibility(_ isVisible: Bool) {
        guard let appState else {
            return
        }

        if isVisible {
            constraint?.isActive = true
            applyLength(identifier.length(for: state))
        } else {
            let showOnDrag = appState.settings.advanced.showAllSectionsOnUserDrag
            let isDragging = appState.isDraggingMenuBarItem

            let shouldShow = showOnDrag && isDragging

            constraint?.isActive = false
            applyLength(shouldShow ? 3 : 0) { [weak self] in
                if let window = self?.window {
                    let size = withMutableCopy(of: window.frame.size) { $0.width = shouldShow ? 3 : 1 }
                    window.setContentSize(size)
                }
            }
        }
    }

    // MARK: Stepped Length

    /// Gives the status item its length.
    ///
    /// A hidden section's divider is `Lengths.expanded` points long. Showing the section used
    /// to assign the short length at once, so every item of the section appeared in the same
    /// frame. On macOS 26, with "Animate showing and hiding" on, the length steps for about
    /// 0.18 s instead, so the items slide in or out. The section's state has changed by then:
    /// only the picture follows, and a new change cancels the movement and starts from the
    /// length reached, so quick changes never queue.
    ///
    /// Whenever the movement is not wanted (the setting is off, Reduce Motion is on, an item is
    /// dragged, another macOS) or something it needs is not known, the length is assigned at
    /// once, as before. A movement always ends with the exact target length.
    ///
    /// - Parameters:
    ///   - target: The length the divider has when the movement is over.
    ///   - completion: Runs when the target length is in place (at once, or after the steps).
    private func applyLength(_ target: CGFloat, completion: @escaping @MainActor () -> Void = {}) {
        let previousTarget = lengthTarget
        if isAnimatingLength, previousTarget == target {
            // Icon, divider style and drag marker changes ask for the same length again.
            return
        }
        lengthTarget = target
        guard
            let previousTarget,
            let schedule = lengthSchedule(from: previousTarget, to: target)
        else {
            stopStepping()
            statusItem.length = target
            completion()
            return
        }
        let startedAt = ContinuousClock.now
        isAnimatingLength = true
        stepRunner.run(schedule) { [weak self] length in
            self?.steppedLength = length
            self?.statusItem.length = CGFloat(length)
        } finish: { [weak self] in
            guard let self else {
                return
            }
            statusItem.length = target
            completion()
            stopStepping()
            let elapsed = (ContinuousClock.now - startedAt).components
            let milliseconds = Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
            Self.logger.debug("A divider movement took \(milliseconds, privacy: .public) ms in \(schedule.steps.count, privacy: .public) steps")
            // The application menus are decided from the final positions.
            appState?.menuBarManager.sectionStatesDidChange()
        }
    }

    /// Ends a running movement without applying anything more.
    private func stopStepping() {
        stepRunner.cancel()
        isAnimatingLength = false
        steppedLength = nil
    }

    /// The steps for moving the divider from one target length to another, or `nil` when the
    /// change is to be instant.
    private func lengthSchedule(from previous: CGFloat, to target: CGFloat) -> RevealAnimationSchedule? {
        guard
            isSectionDivider,
            let appState,
            RevealAnimationPolicy.stepsDivider(
                style: appState.settings.general.revealAnimationStyle,
                reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                backend: .current,
                isDraggingItem: appState.isDraggingMenuBarItem
            ),
            let frame,
            let screen,
            let applicationMenuFrame = appState.applicationMenuFrames.frame(for: screen)
        else {
            return nil
        }
        let isReveal = previous == Lengths.expanded && target < Lengths.expanded
        let isHide = previous < Lengths.expanded && target == Lengths.expanded
        guard
            isReveal || isHide,
            let shortLength = numericLength(of: isReveal ? target : previous),
            let startLength = RevealAnimationSchedule.startLength(
                dividerMaxX: frame.maxX,
                applicationMenuMaxX: applicationMenuFrame.maxX,
                endLength: shortLength
            )
        else {
            return nil
        }
        // A movement that was cut short has reached some length; go on from there.
        let schedule = if isReveal {
            RevealAnimationSchedule.make(
                direction: .reveal,
                from: min(steppedLength ?? startLength, startLength),
                to: shortLength
            )
        } else {
            RevealAnimationSchedule.make(
                direction: .hide,
                from: steppedLength ?? shortLength,
                to: startLength
            )
        }
        return schedule.isInstant ? nil : schedule
    }

    /// The width in points that a length stands for, or `nil` if the item has none yet.
    private func numericLength(of length: CGFloat) -> Double? {
        guard length == Lengths.standard else {
            return Double(length)
        }
        let width = Double(statusItem.button?.fittingSize.width ?? 0)
        return width > 0 ? width : nil
    }

    /// Adds the control item to the menu bar.
    private func addToMenuBar() {
        guard !isAddedToMenuBar else {
            return
        }
        statusItem.isVisible = true
    }

    /// Removes the control item from the menu bar.
    private func removeFromMenuBar() {
        guard isAddedToMenuBar else {
            return
        }
        // Setting `statusItem.isVisible` to `false` has the unwanted side
        // effect of deleting the preferred position. Cache and restore it.
        let autosaveName = statusItem.autosaveName as String
        let cached = ControlItemDefaults[.preferredPosition, autosaveName]
        statusItem.isVisible = false
        ControlItemDefaults[.preferredPosition, autosaveName] = cached
    }

    /// Takes the control item out of the menu bar and puts it back, keeping its preferred
    /// position.
    ///
    /// On macOS 27 MenuBarAgent can drop holzBar's own icon while assertions are active
    /// (jordanbaird/Ice#1001); adding the status item again brings it back.
    func reinsert() {
        removeFromMenuBar()
        addToMenuBar()
    }

    /// Performs the control item's action.
    @objc private func performAction() {
        guard
            let menuBarManager = appState?.menuBarManager,
            let event = NSApp.currentEvent
        else {
            return
        }

        switch event.type {
        case .leftMouseDown:
            let modifierFlags = NSEvent.heldModifierFlags
            let click = ManagerSwitch.iconClick(
                isOn: appState?.settings.general.managesMenuBar ?? true,
                hubIsActive: appState?.notchHub.isActive ?? false
            )

            if modifierFlags == .control || click == .showMenu {
                // Shown from a run loop block, not from a task: the menu's tracking loop
                // inside a main-actor job would hold back every other main-actor job while
                // the menu is open, on macOS 27 clicks on the clock, battery, Wi-Fi and
                // Control Centre among them. The common modes include the button's
                // own mouse tracking, so the menu opens on the click as before.
                RunLoop.main.perform(inModes: [.common]) { [weak self] in
                    MainActor.assumeIsolated {
                        self?.showMenu()
                    }
                }
                // A block added to a run loop does not wake it up by itself.
                CFRunLoopWakeUp(CFRunLoopGetMain())
                return
            }

            // Nothing is hidden while the menu bar manager is off: the icon opens the hub.
            if click == .openHub {
                appState?.notchHub.toggle()
                return
            }

            BarClickLog.trace.record(BarClickTrace.controlClick(
                seconds: BarClickLog.seconds,
                section: String(describing: sectionName),
                wasHidden: menuBarManager.section(withName: sectionName)?.isHidden ?? false
            ))

            // Running this from a Task seems to improve the visual
            // responsiveness of the status item's button.
            Task {
                if
                    modifierFlags == .option,
                    let section = menuBarManager.section(withName: .alwaysHidden),
                    section.isEnabled
                {
                    section.toggle(isUserRequest: true, origin: .click)
                    return
                }

                if
                    let section = menuBarManager.section(withName: sectionName),
                    section.isEnabled
                {
                    section.toggle(isUserRequest: true, origin: .click)
                }
            }
        case .rightMouseUp:
            showMenu()
        default:
            return
        }
    }

    /// Creates a menu to show under the control item.
    private func createMenu(with appState: AppState) -> NSMenu {
        let menu = NSMenu(title: "holzBar")

        let settingsItem = NSMenuItem(
            title: String(localized: "holzBar Settings…"),
            action: #selector(AppDelegate.openSettingsWindow),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = .command
        menu.addItem(settingsItem)

        // While the menu bar manager is off there is nothing to arrange, search or toggle.
        if ManagerSwitch.menuOffersSectionCommands(isOn: appState.settings.general.managesMenuBar) {
            addSectionCommands(to: menu, with: appState)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: String(localized: "Quit holzBar"),
            action: #selector(NSApp.terminate),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = .command
        menu.addItem(quitItem)

        return menu
    }

    /// Adds the commands of the menu bar manager to the menu: arranging, searching, the sections,
    /// the profiles and, on macOS 27, restart and pause.
    private func addSectionCommands(to menu: NSMenu, with appState: AppState) {
        func hotkey(withAction action: HotkeyAction) -> Hotkey? {
            appState.settings.hotkeys.hotkey(withAction: action)
        }

        let arrangeItem = NSMenuItem(
            title: String(localized: "Arrange Menu Bar…"),
            action: #selector(arrangeMenuBar),
            keyEquivalent: ""
        )
        arrangeItem.target = self
        menu.addItem(arrangeItem)

        menu.addItem(.separator())

        let searchItem = NSMenuItem(
            title: String(localized: "Search Menu Bar Items"),
            action: #selector(showSearchPanel),
            keyEquivalent: ""
        )
        if
            let hotkey = hotkey(withAction: .searchMenuBarItems),
            let keyCombination = hotkey.keyCombination
        {
            searchItem.keyEquivalent = keyCombination.key.keyEquivalent
            searchItem.keyEquivalentModifierMask = keyCombination.modifiers.nsEventFlags
        }
        searchItem.target = self
        menu.addItem(searchItem)

        menu.addItem(.separator())

        // Add items to toggle the hidden and always-hidden sections.
        for name: MenuBarSection.Name in [.hidden, .alwaysHidden] {
            guard
                let section = appState.menuBarManager.section(withName: name),
                section.isEnabled
            else {
                continue
            }
            let title = switch (name, section.isHidden) {
            case (.alwaysHidden, true): String(localized: "Show Always Hidden Items")
            case (.alwaysHidden, false): String(localized: "Hide Always Hidden Items")
            case (_, true): String(localized: "Show Hidden Items")
            case (_, false): String(localized: "Hide Hidden Items")
            }
            let item = NSMenuItem(
                title: title,
                action: #selector(toggleMenuBarSection),
                keyEquivalent: ""
            )
            if
                let hotkey = section.hotkey,
                let keyCombination = hotkey.keyCombination
            {
                item.keyEquivalent = keyCombination.key.keyEquivalent
                item.keyEquivalentModifierMask = keyCombination.modifiers.nsEventFlags
            }
            item.target = self
            item.representedObject = section
            menu.addItem(item)
        }

        let profiles = appState.profiles.profiles
        if !appState.profiles.profiles.isEmpty {
            // Applies a profile as Apply in Settings does, hooks included, with the undo
            // toast under the menu bar.
            let profilesItem = NSMenuItem(title: String(localized: "Profiles"), action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: String(localized: "Profiles"))
            for profile in profiles {
                let item = NSMenuItem(title: profile.name, action: #selector(applyProfile(_:)), keyEquivalent: "")
                item.representedObject = profile.name
                item.state = profile.name == appState.profiles.currentProfileName ? .on : .off
                item.target = self
                submenu.addItem(item)
            }
            profilesItem.submenu = submenu
            menu.addItem(profilesItem)
        }

        // macOS 27: the commands for a stalled MenuBarAgent. Never offered to holzbar:// URL
        // commands, Shortcuts or automation rules; only here, in the palette and in Settings.
        if #available(macOS 27.0, *), MenuBarBackendKind.current == .accessibility27 {
            var commandItems = [NSMenuItem]()
            // The restart needs MenuBarAgent visible to NSRunningApplication; checked each time
            // the menu is built.
            if MenuBarAgentRestart27.isAvailable {
                let restartItem = NSMenuItem(
                    title: String(localized: "Restart Menu Bar"),
                    action: #selector(restartMenuBar),
                    keyEquivalent: ""
                )
                restartItem.target = self
                commandItems.append(restartItem)
            }
            // Pause does not depend on MenuBarAgent being visible.
            let pauseItem = NSMenuItem(
                title: appState.concealer27.pause.isPaused
                    ? String(localized: "Resume holzBar")
                    : String(localized: "Pause holzBar"),
                action: #selector(togglePause),
                keyEquivalent: ""
            )
            pauseItem.target = self
            commandItems.append(pauseItem)
            menu.addItem(.separator())
            commandItems.forEach(menu.addItem)
        }
    }

    /// Shows the control item's menu.
    private func showMenu() {
        guard let appState else {
            return
        }
        let menu = createMenu(with: appState)
        statusItem.showMenu(menu)
    }

    /// Opens Settings on Layout; while permissions are missing the settings path shows
    /// the Permissions window instead.
    @objc private func arrangeMenuBar() {
        appState?.navigationState.settingsNavigationIdentifier = .menuBarLayout
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }

    /// Applies the profile the menu item names.
    @objc private func applyProfile(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else {
            return
        }
        appState?.profiles.apply(named: name, undoPlace: .menuBar)
    }

    /// Toggles the menu bar section associated with the given menu item.
    @objc private func toggleMenuBarSection(for menuItem: NSMenuItem) {
        guard let section = menuItem.representedObject as? MenuBarSection else {
            return
        }
        section.toggle(isUserRequest: true)
    }

    /// Opens the menu bar search panel.
    @objc private func showSearchPanel() {
        appState?.menuBarManager.searchPanel.show()
    }

    /// Pauses holzBar, or resumes it, on macOS 27: while paused every item is shown.
    @objc private func togglePause() {
        guard #available(macOS 27.0, *) else {
            return
        }
        appState?.concealer27.togglePause()
    }

    /// Restarts MenuBarAgent on macOS 27 (user-initiated, see ``MenuBarAgentRestart27``).
    @objc private func restartMenuBar() {
        guard #available(macOS 27.0, *), let appState else {
            return
        }
        MenuBarAgentRestart27.restart(appState: appState)
    }
}

// MARK: - ControlItemDefaults

/// Proxy getters and setters for a control item's stored
/// UserDefaults values.
enum ControlItemDefaults {
    /// Accesses the value associated with the specified key
    /// and autosave name.
    static subscript<Value>(key: Key<Value>, autosaveName: String) -> Value? {
        get {
            let stringKey = key.stringKey(for: autosaveName)
            return UserDefaults.standard.object(forKey: stringKey) as? Value
        }
        set {
            let stringKey = key.stringKey(for: autosaveName)
            return UserDefaults.standard.set(newValue, forKey: stringKey)
        }
    }

    /// Migrates the given control item defaults key from an old
    /// autosave name to a new autosave name.
    static func migrate<Value>(key: Key<Value>, from oldAutosaveName: String, to newAutosaveName: String) {
        guard newAutosaveName != oldAutosaveName else {
            return
        }
        Self[key, newAutosaveName] = Self[key, oldAutosaveName]
        Self[key, oldAutosaveName] = nil
    }

    /// Performs some initial required setup work before the
    /// creation of a control item.
    fileprivate static func preflightSetup(for controlItem: ControlItem) {
        let autosaveName = controlItem.identifier.rawValue

        // Visible and hidden control items should be added before
        // existing items in the status bar.
        if ControlItemDefaults[.preferredPosition, autosaveName] == nil {
            switch controlItem.identifier {
            case .visible:
                ControlItemDefaults[.preferredPosition, autosaveName] = 0
            case .hidden:
                ControlItemDefaults[.preferredPosition, autosaveName] = 1
            case .alwaysHidden:
                break
            }
        }

        // The control item should be visible by default. We change
        // this after finishing setup, if needed.
        if ControlItemDefaults[.visible, autosaveName] == nil {
            ControlItemDefaults[.visible, autosaveName] = true
        }
        if
            #available(macOS 26.0, *),
            ControlItemDefaults[.visibleCC, autosaveName] == nil
        {
            ControlItemDefaults[.visibleCC, autosaveName] = true
        }
    }
}

// MARK: - ControlItemDefaults.Key

extension ControlItemDefaults {
    /// Keys used to look up UserDefaults values for control items.
    struct Key<Value> {
        /// The raw value of the key.
        let rawValue: String

        /// Returns the full string key for the given autosave name.
        func stringKey(for autosaveName: String) -> String {
            "NSStatusItem \(rawValue) \(autosaveName)"
        }
    }
}

// MARK: ControlItemDefaults.Key<CGFloat>
extension ControlItemDefaults.Key<CGFloat> {
    /// String key: "NSStatusItem Preferred Position autosaveName"
    static let preferredPosition = Self(rawValue: "Preferred Position")
}

// MARK: ControlItemDefaults.Key<Bool>
extension ControlItemDefaults.Key<Bool> {
    /// String key: "NSStatusItem Visible autosaveName"
    static let visible = Self(rawValue: "Visible")

    /// String key: "NSStatusItem VisibleCC autosaveName"
    static let visibleCC = Self(rawValue: "VisibleCC")
}
