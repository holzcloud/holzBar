//
//  IslandView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The content of the Notch hub's panel: one pure black island that grows out of the notch, and
/// the selected module's content on it.
///
/// The island is one shape with no glass, no gradient and no stroke, black in every appearance, so
/// that it and the camera housing are one object. Its width and height each follow their own
/// animation (``IslandPresentation``). The content sits at a rectangle of the layout and never
/// stretches with the shape, but it is cut to the shape, so nothing shows beyond the black while
/// the shape grows or returns: it appears a moment after the shape starts to grow, from a blur and
/// a smaller scale; under Reduce Motion nothing blurs or scales and only the opacity changes.
///
/// The island shows one module at a time. Every page is as tall as its content (at least the
/// standard height) and the island grows to it, down to the bottom of the screen's usable area;
/// only a page taller than that room scrolls, in one scroll view the island owns. Choosing
/// another module cross-fades the content while it rises a few points; when the new content has
/// another height the shape follows with the opening's spring, and the module row rides on its
/// lower edge. Under Reduce Motion the height changes at
/// once and the content only fades. The arrow keys step through the modules while the hub has the
/// keyboard, and Esc closes it.
///
/// While the hub is closed and something is live, the same shape is the notch widened at menu bar
/// height and ``IslandLiveView`` draws the top activity on it. VoiceOver is told once when a new
/// activity comes to the top.
///
/// A context line below the notch says why the module in front is in front, in one fixed sentence
/// per reason (``HubContext/Reason``) that never names an event, a track or a file. VoiceOver is
/// told it once for each opening, and again when the pin changes it.
struct IslandView: View {
    let presentation: IslandPresentation
    let model: NotchHubModel
    let host: any HubHost

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var hasKeyboardFocus: Bool

    /// The opening whose context line VoiceOver was last told.
    @State private var announcedOpening = 0

    /// The live activity VoiceOver was last told about.
    @State private var announcedLiveKey: String?

    /// The Preview badge's width beside the pin, measured once by the top row; the context line
    /// keeps clear of it.
    @State private var pinBadgeWidth: CGFloat = 0

    private var canvasWidth: CGFloat {
        CGFloat(presentation.canvas.width)
    }

    private var canvasHeight: CGFloat {
        CGFloat(presentation.canvas.height)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            closingLayer
            island
            // The open island's parts are cut to the animated shape, so they never show beyond
            // the black while it is still growing out of the notch or returning into it.
            ZStack(alignment: .topLeading) {
                topRow
                contextLine
                content
                moduleRow
            }
            .frame(width: canvasWidth, height: canvasHeight, alignment: .topLeading)
            .mask(alignment: .topLeading) {
                silhouette(IslandShape(
                    topRadius: CGFloat(presentation.topRadius),
                    bottomRadius: CGFloat(presentation.bottomRadius),
                    convexTop: presentation.convexTop
                ))
            }
            liveContent
                .animation(presentation.liveContentAnimation, value: presentation.showsLiveContent)
        }
        .frame(width: canvasWidth, height: canvasHeight, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .focusable(presentation.takesKeyboard)
        .focused($hasKeyboardFocus)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            step(by: -1)
        }
        .onKeyPress(.rightArrow) {
            step(by: 1)
        }
        .onKeyPress(.escape) {
            host.close()
            return .handled
        }
        .onAppear {
            if presentation.takesKeyboard {
                hasKeyboardFocus = true
            }
            announceContextLine()
            announceLiveActivity()
        }
        .onChange(of: presentation.openingCount) {
            // A hub that opens again while it closes keeps this view.
            announceContextLine()
        }
        .onChange(of: model.pin.isPinned) {
            // The line changes with the pin, so VoiceOver is told the new one once.
            if let line = contextLineText {
                AccessibilityNotification.Announcement(line).post()
            }
        }
        .onChange(of: presentation.liveBoard?.compact?.key) {
            announceLiveActivity()
        }
        .onChange(of: presentation.takesKeyboard) { _, takesKeyboard in
            // A hub that opens again while it closes keeps this view.
            if takesKeyboard {
                hasKeyboardFocus = true
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Notch hub"))
    }

    /// Tells VoiceOver why the module is in front, once for each opening; a later change of the
    /// line during the same opening is not announced.
    private func announceContextLine() {
        guard presentation.openingCount != announcedOpening, let line = contextLineText else {
            return
        }
        announcedOpening = presentation.openingCount
        AccessibilityNotification.Announcement(line).post()
    }

    /// Tells VoiceOver once that an activity started or came to the top. The activity's own title
    /// is read; an alert that announces itself is not read twice.
    private func announceLiveActivity() {
        guard let activity = presentation.liveBoard?.compact else {
            announcedLiveKey = nil
            return
        }
        guard activity.key != announcedLiveKey else {
            return
        }
        announcedLiveKey = activity.key
        if !activity.announcesItself {
            AccessibilityNotification.Announcement(activity.title).post()
        }
    }

    /// Moves to the next or previous tab, wrapping.
    private func step(by delta: Int) -> KeyPress.Result {
        model.select(HubTabStrip.step(from: model.selectedID, by: delta, in: model.allTabIDs))
        return .handled
    }

    // MARK: The island

    /// The transparent rest of the panel, under the island: a click in the margin of a transition
    /// or in a concave cut-out closes the hub instead of being swallowed. At rest the panel is the
    /// shape, so there is almost nothing of it.
    private var closingLayer: some View {
        Color.clear
            .frame(width: canvasWidth, height: canvasHeight)
            .contentShape(Rectangle())
            .onTapGesture {
                host.close()
            }
            .accessibilityHidden(true)
    }

    /// The black shape, centred at the top of the canvas, with the lower-edge line under Increase
    /// Contrast. The width, the height and the corners each carry the animation that belongs to
    /// them, so the island can widen with one spring and deepen with another. Its hit area is the
    /// shape itself: a click in a concave corner or beside a rounded bottom corner never reaches
    /// the island, and the layer under it closes the hub.
    private var island: some View {
        let topRadius = CGFloat(presentation.topRadius)
        let bottomRadius = CGFloat(presentation.bottomRadius)
        return silhouette(
            ZStack {
                IslandShape(topRadius: topRadius, bottomRadius: bottomRadius, convexTop: presentation.convexTop)
                    .fill(HolzBarTheme.Island.surface)
                if contrast == .increased {
                    IslandLowerEdge(topRadius: topRadius, bottomRadius: bottomRadius, convexTop: presentation.convexTop)
                        .stroke(HolzBarTheme.Island.edge, lineWidth: HolzBarTheme.Island.edgeWidth)
                }
            }
        )
    }

    /// Places `shape` where the island is and gives it the island's motion: the width, the height
    /// and the corners each carry the animation that belongs to them. The black island and the
    /// mask of its parts both go through here, so the parts are cut to exactly the shape on screen.
    private func silhouette(_ shape: some View) -> some View {
        shape
            .animation(presentation.heightAnimation, value: presentation.bottomRadius)
            .frame(width: CGFloat(presentation.width))
            .animation(presentation.widthAnimation, value: presentation.width)
            .frame(height: CGFloat(presentation.height))
            .animation(presentation.heightAnimation, value: presentation.height)
            .contentShape(IslandShape(
                topRadius: CGFloat(presentation.topRadius),
                bottomRadius: CGFloat(presentation.bottomRadius),
                convexTop: presentation.convexTop
            ))
            .offset(x: CGFloat(presentation.centreX - (presentation.canvas.x + presentation.canvas.width / 2)))
            .animation(presentation.widthAnimation, value: presentation.centreX)
            .frame(width: canvasWidth, height: canvasHeight, alignment: .top)
    }

    // MARK: The content

    /// The status pills beside the notch and the settings gear below it, from the top of the
    /// shape down to the end of the context-line row. It shows only while the hub is open, never in
    /// the live state.
    @ViewBuilder
    private var topRow: some View {
        if let layout = presentation.layout {
            let area = NotchHubGeometry.Rect(
                x: layout.shape.x,
                y: layout.shape.y,
                width: layout.shape.width,
                height: layout.contextRow.maxY - layout.shape.y
            )
            staged(
                IslandTopRowView(model: model, layout: layout, host: host, badgeWidth: $pinBadgeWidth),
                in: area,
                alignment: .topLeading
            )
        }
    }

    /// The sentence of the context line: the pin's own while the hub is pinned (also when no
    /// reason is in front), else the reason why the module in front is in front.
    private var contextLineText: String? {
        model.pin.isPinned ? String(localized: "Pinned by you") : model.frontReason?.line
    }

    /// The context line, centred in its row below the notch and clear of the pin, its badge and
    /// the gear at the row's ends, so it stays centred.
    @ViewBuilder
    private var contextLine: some View {
        if let area = presentation.layout?.contextRow, let line = contextLineText {
            let clear = HolzBarTheme.Island.gearSize + HolzBarTheme.Spacing.xs + pinBadgeWidth + HolzBarTheme.Spacing.xs
            let room = CGFloat(area.width) - 2 * clear
            staged(
                IslandContextLine(line: line, maxWidth: max(room, 0)),
                in: area,
                alignment: .center
            )
        }
    }

    /// The selected module's content or the Overview, in the layout's content rectangle.
    @ViewBuilder
    private var content: some View {
        if let area = presentation.layout?.content {
            staged(selectedContent, in: area, alignment: .top)
        }
    }

    /// The row of module buttons, in the layout's module row rectangle; it comes and goes with
    /// the content.
    @ViewBuilder
    private var moduleRow: some View {
        if let area = presentation.layout?.moduleRow {
            // The row's place is the animated one, so it rides on the shape's lower edge.
            staged(
                IslandModuleRowView(model: model, ids: presentation.rowIDs, fit: presentation.rowFit),
                in: area,
                alignment: .center,
                top: presentation.moduleRowY
            )
        }
    }

    /// The live state: the top activity's symbol and short value on the widened notch, over the
    /// shape's own rectangle. It shows only while the hub is closed.
    @ViewBuilder
    private var liveContent: some View {
        if presentation.showsLiveContent, let board = presentation.liveBoard, let live = presentation.liveLayout {
            IslandLiveView(
                board: board,
                layout: live,
                origin: CGPoint(
                    x: live.shape.x - presentation.canvas.x,
                    y: live.shape.y - presentation.canvas.y
                )
            ) {
                presentation.onLiveTap?()
            }
            // It fades in and out with the animation of ``IslandPresentation/liveContentAnimation``.
            .transition(.opacity)
        }
    }

    /// Places a part of the island at its rectangle of the layout, relative to the canvas, and
    /// stages it with the content: it appears after the shape starts to grow, from a blur and a
    /// smaller scale, and leaves first.
    ///
    /// A part that rides on the shape's lower edge passes its own `top`, in display coordinates,
    /// instead of the rectangle's, and it moves with the animation of
    /// ``IslandPresentation/rowAnimation``.
    private func staged(
        _ part: some View,
        in area: NotchHubGeometry.Rect,
        alignment: Alignment,
        top: Double? = nil
    ) -> some View {
        let isShown = presentation.contentShown
        return part
            .frame(width: CGFloat(area.width), height: CGFloat(area.height), alignment: alignment)
            .blur(radius: reduceMotion || isShown ? 0 : HolzBarTheme.Island.contentBlur)
            .scaleEffect(reduceMotion || isShown ? 1 : HolzBarTheme.Island.contentScale, anchor: .top)
            .opacity(isShown ? 1 : 0)
            // A part at opacity 0 still takes clicks and stays in the accessibility tree: while the
            // island closes, or has not yet faded the content in, it must be neither.
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
            .animation(presentation.contentAnimation, value: isShown)
            .offset(
                x: CGFloat(area.x - presentation.canvas.x),
                y: CGFloat((top ?? area.y) - presentation.canvas.y)
            )
            .animation(presentation.rowAnimation, value: top)
            // A part never fades in as a view that is inserted; only its opacity moves.
            .transition(.identity)
    }

    /// The Overview, or the selected module's body, one at a time, with the module's pinned footer
    /// below it. Each is as tall as its content, reports that height to the model (the island
    /// grows to it) and only scrolls when the screen has no more room. Choosing another module cross-fades them: the new content rises into
    /// place while it fades in, the old one fades out. Under Reduce Motion the content only
    /// fades.
    private var selectedContent: some View {
        ZStack(alignment: .top) {
            HubPage(id: model.selectedID, model: model, footer: selectedFooter) { selectedBody }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .id(model.selectedID)
                .transition(switchTransition)
        }
        .animation(reduceMotion ? HolzBarTheme.Motion.reduced : HolzBarTheme.Motion.islandSwitch, value: model.selectedID)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    @ViewBuilder
    private var selectedBody: some View {
        if let runtime = model.selectedRuntime {
            runtime.makeBody(host: host)
        } else {
            HubOverviewView(model: model, host: host)
        }
    }

    /// The selected module's footer, pinned under its body, or `nil` for the Overview and a module
    /// without one.
    private var selectedFooter: AnyView? {
        model.selectedRuntime?.makeFooter(host: host)
    }

    /// The new content fades in while it rises into place; the old content only fades out.
    private var switchTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: HolzBarTheme.Island.switchRise)),
            removal: .opacity
        )
    }
}

/// The context line: a small sparkles symbol and one fixed sentence in quiet white. It stays one
/// line, shrinks a little before it truncates, and its tooltip carries the full text.
private struct IslandContextLine: View {
    let line: String
    let maxWidth: CGFloat

    var body: some View {
        HStack(spacing: HolzBarTheme.Spacing.xs) {
            Image(systemName: "sparkles")
                .font(HolzBarTheme.Island.contextSymbolFont)
                .accessibilityHidden(true)
            Text(line)
                .font(HolzBarTheme.Island.contextFont)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(HolzBarTheme.Island.contextText)
        .frame(maxWidth: maxWidth)
        .help(line)
    }
}

/// The sentence that says why a module is in front. Never a name, a title or a file.
private extension HubContext.Reason {
    var line: String {
        switch self {
        case .meetingSoon: String(localized: "In front because your meeting starts soon")
        case .meetingNow: String(localized: "In front because your meeting is on")
        case .liveActivity: String(localized: "In front because something is running")
        case .music: String(localized: "In front because music is playing")
        case .overview: String(localized: "Overview: nothing is active right now")
        case .chosen: String(localized: "Chosen by you")
        }
    }
}

/// Hosts ``IslandView`` in the panel.
///
/// The panel's frame comes from the geometry, so the view never sizes the window; the safe area
/// is zero, because the island lies over the notch's strip. It adds no shadow work of its own:
/// the window's shadow is handled where the frame is.
final class IslandHostingView: NSHostingView<IslandView> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }

    init(view: IslandView) {
        super.init(rootView: view)
        sizingOptions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @available(*, unavailable)
    required init(rootView: IslandView) {
        fatalError("init(rootView:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

/// Lays out one hub page at its natural height, but never shorter than `minimumHeight` (the
/// standard content height less the page's pinned footer): the page is measured with no height
/// proposed and then placed in what it measured, so a body that fills with an unbounded height (an
/// empty state) stays centred in the standard height, and a long page gets exactly its natural
/// height with nothing compressed. The floor is a constant, never the viewport, so measuring never
/// feeds back into itself.
private struct HubPageLayout: Layout {
    var minimumHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let natural = subviews
            .map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
            .max() ?? 0
        return CGSize(width: width, height: max(natural, minimumHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(
                at: bounds.origin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
            )
        }
    }
}

/// One hub page: its content at its natural height and, pinned below it, the module's footer. The
/// page reports the height of both to the model under the page's tab id, so the island grows to
/// it.
///
/// The scroll view is the last resort for a page taller than the room the screen leaves, and it
/// scrolls only then: only the content scrolls, the footer stays where it is, and the footer takes
/// at most half of the room (it scrolls inside itself beyond that). It shows no scroller, so the
/// width the page is measured at never depends on one; the trackpad, the wheel and the keyboard
/// scroll it. While the page fits, scrolling is off, so nothing bounces.
private struct HubPage<Content: View>: View {
    let id: String
    let model: NotchHubModel
    let footer: AnyView?
    @ViewBuilder let content: Content

    /// The natural height of the content, `0` until it has been measured.
    @State private var contentHeight = 0.0
    /// The natural height of the footer.
    @State private var footerHeight = 0.0

    /// The height the footer takes: its own, up to half of what the screen leaves.
    private var shownFooterHeight: Double {
        guard footer != nil else {
            return 0
        }
        let limit = NotchHubGeometry.pinnedFooterLimit(contentLimit: model.contentLimit)
        return NotchHubGeometry.measuredHeight(min(footerHeight, limit)) ?? 0
    }

    private var pageHeight: Double {
        contentHeight + shownFooterHeight
    }

    private var overflows: Bool {
        contentHeight > 0 && NotchHubGeometry.pageOverflows(pageHeight, limit: model.contentLimit)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                HubPageLayout(minimumHeight: CGFloat(NotchHubGeometry.pageContentFloor(footerHeight: shownFooterHeight))) {
                    content
                }
                .onGeometryChange(for: Double.self) { Double($0.size.height) } action: { contentHeight = $0 }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(!overflows)
            if let footer {
                pinned(footer)
            }
        }
        .onChange(of: pageHeight) { _, height in
            // The height is reported once the content has been measured: the footer is measured
            // in the same pass, and a content height of 0 would be a page without its body.
            if contentHeight > 0 {
                model.pageHeightDidChange(height, for: id)
            }
        }
    }

    /// The footer in a scroll view of its own, as tall as the footer unless that is more than half
    /// of the room, so that a long footer never takes the page away.
    private func pinned(_ footer: AnyView) -> some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                footer
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: Double.self) { Double($0.size.height) } action: { footerHeight = $0 }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDisabled(footerHeight <= NotchHubGeometry.pinnedFooterLimit(contentLimit: model.contentLimit))
        .frame(height: CGFloat(shownFooterHeight))
    }
}
