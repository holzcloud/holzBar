//
//  LayoutBarContainer.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa

/// A container for the items in the menu bar layout interface.
final class LayoutBarContainer: NSView {
    /// Phases for a dragging session.
    enum DraggingPhase {
        case entered, exited, updated, ended
    }

    /// Cached width constraint for the container view.
    private lazy var widthConstraint: NSLayoutConstraint = {
        let constraint = widthAnchor.constraint(equalToConstant: 0)
        constraint.isActive = true
        return constraint
    }()

    /// Cached height constraint for the container view.
    private lazy var heightConstraint: NSLayoutConstraint = {
        let constraint = heightAnchor.constraint(equalToConstant: 0)
        constraint.isActive = true
        return constraint
    }()

    /// The shared app state instance.
    private(set) weak var appState: AppState?

    /// The section whose items are represented.
    let section: MenuBarSection.Name

    /// A Boolean value that indicates whether the container should
    /// animate its next layout pass.
    ///
    /// After each layout pass, this value is reset to `true`.
    var shouldAnimateNextLayoutPass = true

    /// A Boolean value that indicates whether the container can
    /// set its arranged views.
    var canSetArrangedViews = true

    /// The contaner's arranged views.
    ///
    /// The views are laid out from left to right in the order that they
    /// appear in the array. The ``spacing`` property determines the amount
    /// of space between each view.
    var arrangedViews = [LayoutBarItemView]() {
        didSet {
            layoutArrangedViews(oldViews: oldValue)
        }
    }

    /// Observers of the item list and the item images.
    private var observers = [ObservationLoop]()

    /// Creates a container view with the given app state, section, and spacing.
    ///
    /// - Parameters:
    ///   - appState: The shared app state instance.
    ///   - section: The section whose items are represented.
    init(appState: AppState, section: MenuBarSection.Name) {
        self.appState = appState
        self.section = section
        super.init(frame: .zero)
        self.translatesAutoresizingMaskIntoConstraints = false
        unregisterDraggedTypes()
        configureObservers()
        LayoutBarRouter.shared.register(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureObservers() {
        guard let appState else {
            return
        }
        let editor = appState.layoutEditor
        let imageCache = appState.imageCache
        let navigationState = appState.navigationState
        // The pictures already stored are in place before the item views are built.
        imageCache.showStoredImages(for: [section])
        setArrangedViews(items: editor.items(in: section))
        layoutArrangedViews()
        observers = [
            // On macOS 27 the items of the app under the pointer get a ring.
            ObservationLoop.observe { editor.highlightedApp } onChange: { [weak self] _ in
                self?.applySiblingHighlight()
            },
            // Layout's filter dims the tiles it leaves out.
            ObservationLoop.observe { navigationState.layoutFilter } onChange: { [weak self] _ in
                self?.applyFilter()
            },
            // The drawing of the Layout pane, or the item cache while there is none.
            ObservationLoop.observe { editor.revision } onChange: { [weak self] _ in
                guard let self else {
                    return
                }
                setArrangedViews(items: editor.items(in: section))
            },
            ObservationLoop.observe { imageCache.images } onChange: { [weak self] _ in
                self?.layoutArrangedViews()
            },
        ]
    }

    /// Lays the views out again after one of them changed its size (a new image).
    func arrangedViewDidResize() {
        layoutArrangedViews()
    }

    /// Performs layout of the container's arranged views.
    ///
    /// The container removes from its subviews the views that are included
    /// in the `oldViews` array but not in the the current ``arrangedViews``
    /// array. Views that are found in both arrays, but at different indices
    /// are animated from their old index to their new index.
    ///
    /// - Parameter oldViews: The old value of the container's arranged views.
    ///   Pass `nil` to use the current ``arrangedViews`` array.
    private func layoutArrangedViews(oldViews: [LayoutBarItemView]? = nil) {
        defer {
            shouldAnimateNextLayoutPass = true
        }

        let oldViews = oldViews ?? arrangedViews

        // remove views that are no longer part of the arranged views
        for view in oldViews where !arrangedViews.contains(view) {
            view.removeFromSuperview()
            view.hasContainer = false
        }

        // retain the previous view on each iteration; use its frame
        // to calculate the x coordinate of the next view's origin
        var previous: NSView?

        // get the max height of all arranged views to calculate the
        // y coordinate of each view's origin
        let maxHeight = arrangedViews.lazy
            .map { $0.bounds.height }
            .max() ?? 0

        for var view in arrangedViews {
            if subviews.contains(view) {
                // view already exists inside the layout view, but may
                // have moved from its previous location;
                // with Reduce Motion on, the item jumps to its place
                if shouldAnimateNextLayoutPass, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    // replace the view with its animator proxy
                    view = view.animator()
                }
            } else {
                // view does not already exist inside the layout view;
                // add it as a subview
                addSubview(view)
                view.hasContainer = true
            }

            // set the view's origin; if the view is an animator proxy,
            // it will animate to the new position; otherwise, it must
            // be a newly added view
            view.setFrameOrigin(
                CGPoint(
                    x: previous.map { $0.frame.maxX + HolzBarTheme.Spacing.xxs } ?? 0,
                    y: (maxHeight / 2) - view.bounds.midY
                )
            )

            previous = view // retain the view
        }

        // update the width and height constraints using the information
        // collected while iterating
        widthConstraint.constant = previous?.frame.maxX ?? 0
        heightConstraint.constant = maxHeight
    }

    /// Sets the container's arranged views with the given items.
    ///
    /// - Note: If the value of the container's ``canSetArrangedViews``
    ///   property is `false`, this function returns early.
    /// Rings the tiles of the highlighted app.
    private func applySiblingHighlight() {
        let app = appState?.layoutEditor.highlightedApp
        let siblings = SiblingGrouping.siblings(
            of: app,
            among: arrangedViews.map { (key: String($0.item.windowID), appKey: $0.item.layoutKey27) }
        )
        for view in arrangedViews {
            view.isSiblingHighlighted = siblings.contains(String(view.item.windowID))
        }
    }

    /// Dims the tiles Layout's filter leaves out.
    private func applyFilter() {
        guard let filter = appState?.navigationState.layoutFilter else {
            return
        }
        for view in arrangedViews {
            view.isFilteredOut = !LayoutListFilter.matches(
                query: filter,
                itemName: view.item.displayName,
                appName: view.item.sourceApplication?.localizedName
            )
        }
    }

    func setArrangedViews(items: [MenuBarItem]?) {
        guard
            let appState,
            canSetArrangedViews
        else {
            return
        }
        guard let items else {
            arrangedViews.removeAll()
            return
        }
        // A move gives the item new bounds, so its view is replaced. The replacement, in this
        // row or the one the item moved to, takes over the keyboard focus.
        let router = LayoutBarRouter.shared
        let cache = appState.itemManager.itemCache
        let focusedView = window?.firstResponder as? LayoutBarItemView
        let focusedTag = focusedView?.item.tag ?? (window?.firstResponder === window ? router.lostFocusTag(in: cache) : nil)
        let oldViews = arrangedViews
        var newViews = [LayoutBarItemView]()
        for item in items {
            if let existingView = arrangedViews.first(where: { $0.item == item }) {
                newViews.append(existingView)
            } else {
                let view = LayoutBarItemView(appState: appState, item: item)
                newViews.append(view)
            }
        }
        arrangedViews = newViews
        applyFilter()
        applySiblingHighlight()
        guard let focusedTag else {
            return
        }
        if let successor = newViews.first(where: { $0.item.tag == focusedTag }) {
            router.forgetLostFocus()
            if successor !== focusedView {
                window?.makeFirstResponder(successor)
                // A move puts the item at one end of a row, which may be scrolled away;
                // the row first takes its new width.
                enclosingScrollView?.layoutSubtreeIfNeeded()
                successor.scrollToVisible(successor.bounds)
            }
        } else if let focusedView, oldViews.contains(focusedView) {
            // The item left this row; the row that shows it in the same cache takes the focus.
            router.loseFocus(of: focusedTag, in: cache)
        }
    }

    /// Updates the positions of the container's arranged views using the
    /// specified dragging information and phase.
    ///
    /// - Parameters:
    ///   - draggingInfo: The dragging information to use to update the
    ///     container's arranged views.
    ///   - phase: The current dragging phase of the container.
    /// - Returns: A dragging operation.
    @discardableResult
    func updateArrangedViewsForDrag(with draggingInfo: NSDraggingInfo, phase: DraggingPhase) -> NSDragOperation {
        guard let sourceView = draggingInfo.draggingSource as? LayoutBarItemView else {
            return []
        }
        switch phase {
        case .entered:
            if !arrangedViews.contains(sourceView) {
                shouldAnimateNextLayoutPass = false
            }
            return updateArrangedViewsForDrag(with: draggingInfo, phase: .updated)
        case .exited:
            if let sourceIndex = arrangedViews.firstIndex(of: sourceView) {
                shouldAnimateNextLayoutPass = false
                arrangedViews.remove(at: sourceIndex)
            }
            return .move
        case .updated:
            if
                sourceView.oldContainerInfo == nil,
                let sourceIndex = arrangedViews.firstIndex(of: sourceView)
            {
                sourceView.oldContainerInfo = (self, sourceIndex)
            }
            // updating normally relies on the presence of other arranged views,
            // but if the container is empty, it needs to be handled separately
            guard !arrangedViews.filter({ $0.isEnabled }).isEmpty else {
                arrangedViews.insert(sourceView, at: 0)
                return .move
            }
            // convert dragging location from window coordinates
            let draggingLocation = convert(draggingInfo.draggingLocation, from: nil)
            guard
                let destinationView = arrangedView(nearestTo: draggingLocation.x),
                destinationView !== sourceView,
                // don't rearrange if destination is disabled
                destinationView.isEnabled,
                // don't rearrange if in the middle of an animation
                destinationView.layer?.animationKeys() == nil,
                let destinationIndex = arrangedViews.firstIndex(of: destinationView)
            else {
                return .move
            }
            // drag must be near the horizontal center of the destination
            // view to trigger a swap
            let midX = destinationView.frame.midX
            let offset = destinationView.frame.width / 2
            // A comparison rather than a range, which would trap on a NaN frame.
            if !(abs(draggingLocation.x - midX) <= offset) {
                if sourceView.oldContainerInfo?.container === self {
                    return .move
                }
            }
            if let sourceIndex = arrangedViews.firstIndex(of: sourceView) {
                // source view is already inside this container, so move
                // it from its old index to the new one
                var targetIndex = destinationIndex
                if destinationIndex > sourceIndex {
                    targetIndex += 1
                }
                arrangedViews.move(fromOffsets: [sourceIndex], toOffset: targetIndex)
            } else {
                // source view is being dragged from another container,
                // so just insert it
                arrangedViews.insert(sourceView, at: destinationIndex)
            }
            return .move
        case .ended:
            return .move
        }
    }

    /// Returns the nearest arranged view to the given X position within
    /// the coordinate system of the container view.
    ///
    /// The nearest arranged view is defined as the arranged view whose
    /// horizontal center is closest to `xPosition`.
    ///
    /// - Parameter xPosition: A floating point value representing an X
    ///   position within the coordinate system of the container view.
    func arrangedView(nearestTo xPosition: CGFloat) -> LayoutBarItemView? {
        arrangedViews.min { view1, view2 in
            let distance1 = abs(view1.frame.midX - xPosition)
            let distance2 = abs(view2.frame.midX - xPosition)
            return distance1 < distance2
        }
    }
}

// MARK: - LayoutBarRouter

/// Moves the keyboard focus between the item rows of the Menu Bar Layout pane, one row per
/// section.
///
/// Each section's container registers itself; the arrows move within a row and to the
/// neighbouring section's row (`LayoutKeys`).
@MainActor
final class LayoutBarRouter {
    /// The router of the Layout pane.
    static let shared = LayoutBarRouter()

    /// A container, held weakly.
    private struct Entry {
        weak var container: LayoutBarContainer?
    }

    /// The containers by section.
    private var entries = [MenuBarSection.Name: Entry]()

    /// The item whose view had the keyboard focus when a cache change took it out of its
    /// row, and that cache: the row that shows the item in the same cache gives the focus
    /// to its new view. In a later cache the item has left the bar, so it is dropped.
    private var lostFocus: (tag: MenuBarItemTag, cache: MenuBarItemManager.ItemCache)?

    /// Registers the container of a section.
    func register(_ container: LayoutBarContainer) {
        entries[container.section] = Entry(container: container)
        // A new pane has no focus to hand over.
        lostFocus = nil
    }

    /// Records that the focused view of an item left its row with the given cache.
    func loseFocus(of tag: MenuBarItemTag, in cache: MenuBarItemManager.ItemCache) {
        lostFocus = (tag, cache)
    }

    /// The item whose view lost the focus with the given cache; one of another cache is
    /// forgotten.
    func lostFocusTag(in cache: MenuBarItemManager.ItemCache) -> MenuBarItemTag? {
        guard let lostFocus, lostFocus.cache == cache else {
            lostFocus = nil
            return nil
        }
        return lostFocus.tag
    }

    /// Forgets the item whose view lost the focus, once a new view has it.
    func forgetLostFocus() {
        lostFocus = nil
    }

    /// Puts every row back to the item cache, after a drag or a move that changed nothing:
    /// a row may show the order of the drag, and frozen rows missed the cache's changes.
    func showItemCache() {
        for entry in entries.values {
            guard let container = entry.container, let appState = container.appState else {
                continue
            }
            container.setArrangedViews(items: appState.layoutEditor.items(in: container.section))
        }
    }

    /// The rows on screen, top to bottom.
    private var rows: [LayoutBarContainer] {
        MenuBarSection.Name.allCases.compactMap { name in
            guard let container = entries[name]?.container, container.window != nil else {
                return nil
            }
            return container
        }
    }

    /// Moves the focus from the given item for a focus command.
    func moveFocus(from view: LayoutBarItemView, command: LayoutKeys.Command) {
        let rows = self.rows
        guard
            let row = rows.firstIndex(where: { $0.arrangedViews.contains(view) }),
            let index = rows[row].arrangedViews.firstIndex(of: view)
        else {
            return
        }
        let target = LayoutKeys.focusTarget(
            from: LayoutKeys.Position(row: row, index: index),
            command: command,
            rowCounts: rows.map(\.arrangedViews.count)
        )
        guard target != LayoutKeys.Position(row: row, index: index) else {
            NSSound.beep()
            return
        }
        let targetView = rows[target.row].arrangedViews[target.index]
        targetView.window?.makeFirstResponder(targetView)
        targetView.scrollToVisible(targetView.bounds)
    }
}
