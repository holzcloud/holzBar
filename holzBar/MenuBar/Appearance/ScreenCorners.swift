//
//  ScreenCorners.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import Observation

/// Draws rounded corners on every display while Appearance's "Round the screen corners" is on.
///
/// Each corner is a small borderless window, as wide as the radius, that paints the part of its
/// square outside a quarter circle black (``ScreenCornerGeometry``). The windows take no mouse
/// event, never become key or main, never activate holzBar and stay on every Space, above
/// full-screen apps, the menu bar and the Dock.
///
/// With the switch off no window exists and nothing follows the screens. A change of the switch,
/// the radius or the screens rebuilds the windows once, ``rebuildDelay`` after the last change.
@MainActor
final class ScreenCorners {
    /// How long changes must pause before the corners are rebuilt.
    private static let rebuildDelay = Duration.milliseconds(100)

    /// The window level of the corners: Core Graphics' overlay level, above the Dock, the menu
    /// bar, status items and pop-up menus, and below dragged images and the screen saver.
    private static let windowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))

    /// The settings the corners depend on.
    private struct Settings: Equatable {
        var isOn = false
        var radius: Double = 0
    }

    /// What the current windows were built for: the radius and every screen's frame.
    private struct Layout: Equatable {
        var radius: Double
        var screenFrames: [CGRect]
    }

    /// The appearance manager whose configuration holds the switch and the radius.
    private weak var appearanceManager: MenuBarAppearanceManager?

    /// The corner windows on screen.
    private var windows = [CornerWindow]()

    /// What ``windows`` were built for, or `nil` when there are none.
    private var builtLayout: Layout?

    /// Follows the switch and the radius.
    private var settingsLoop: ObservationLoop?

    /// Follows screen changes; it exists only while the switch is on.
    private var screenParametersTask: Task<Void, Never>?

    /// Coalesces bursts of changes into one rebuild.
    private let rebuildDebouncer = Debouncer(delay: rebuildDelay)

    /// Creates the object; nothing is shown before ``performSetup(with:)``.
    init() {}

    deinit {
        screenParametersTask?.cancel()
    }

    /// Starts following the appearance manager's configuration and builds the corners if the
    /// switch is on.
    func performSetup(with appearanceManager: MenuBarAppearanceManager) {
        self.appearanceManager = appearanceManager
        settingsLoop = ObservationLoop.observe({ [weak self] in
            self?.currentSettings() ?? Settings()
        }, onChange: { [weak self] _ in
            self?.scheduleRebuild()
        })
        rebuild()
    }

    /// The switch and the radius as configured now.
    private func currentSettings() -> Settings {
        guard let configuration = appearanceManager?.configuration else {
            return Settings()
        }
        return Settings(isOn: configuration.roundsScreenCorners, radius: configuration.screenCornerRadius)
    }

    /// Rebuilds the corners once the changes pause.
    private func scheduleRebuild() {
        rebuildDebouncer.schedule { [weak self] in
            self?.rebuild()
        }
    }

    /// Leaves exactly the windows the settings and the current screens call for.
    private func rebuild() {
        let settings = currentSettings()
        guard settings.isOn else {
            stopFollowingScreens()
            removeWindows()
            return
        }
        followScreens()
        let layout = Layout(radius: settings.radius, screenFrames: NSScreen.screens.map(\.frame))
        guard layout != builtLayout else {
            return
        }
        removeWindows()
        for frame in layout.screenFrames {
            for square in ScreenCornerGeometry.squares(for: frame, radius: layout.radius) {
                let window = CornerWindow(square: square, level: Self.windowLevel)
                window.orderFrontRegardless()
                windows.append(window)
            }
        }
        builtLayout = layout
    }

    /// Closes every corner window.
    private func removeWindows() {
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        builtLayout = nil
    }

    /// Starts following screen changes, unless that already happens.
    private func followScreens() {
        guard screenParametersTask == nil else {
            return
        }
        screenParametersTask = Task { [weak self] in
            let center = NotificationCenter.default
            for await _ in center.notifications(named: NSApplication.didChangeScreenParametersNotification) {
                self?.scheduleRebuild()
            }
        }
    }

    /// Stops following screen changes.
    private func stopFollowingScreens() {
        screenParametersTask?.cancel()
        screenParametersTask = nil
    }
}

// MARK: - Corner window

/// A borderless window that paints one corner square and is never in the way.
private final class CornerWindow: NSPanel {
    init(square: ScreenCornerGeometry.Square, level: NSWindow.Level) {
        super.init(
            contentRect: square.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // The object owns the window; closing it must not release it a second time.
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        contentView = CornerView(square: square)
        setFrame(square.frame, display: false)
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }
}

// MARK: - Corner view

/// Paints the part of a corner square outside the quarter circle opaque black.
private final class CornerView: NSView {
    private let square: ScreenCornerGeometry.Square

    init(square: ScreenCornerGeometry.Square) {
        self.square = square
        super.init(frame: CGRect(origin: .zero, size: square.frame.size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isOpaque: Bool {
        false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let side = square.side
        let outer = square.outerCorner
        let centre = square.arcCentre
        let start = square.arcStartAngle
        // From the outer corner along one display edge to where the arc starts, around the arc
        // to the other display edge, and back to the outer corner.
        let startRadians = start * .pi / 180
        let path = NSBezierPath()
        path.move(to: outer)
        path.line(to: CGPoint(x: centre.x + side * cos(startRadians), y: centre.y + side * sin(startRadians)))
        path.appendArc(withCenter: centre, radius: side, startAngle: start, endAngle: start + 90, clockwise: false)
        path.close()
        // A fixed colour: the same in light and dark mode.
        NSColor.black.setFill()
        path.fill()
    }
}
