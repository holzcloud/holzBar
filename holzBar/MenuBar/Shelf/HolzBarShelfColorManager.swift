//
//  HolzBarShelfColorManager.swift
//  holzBar
//
//  Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
//  SPDX-FileCopyrightText: 2026 Abin Madathil (Ice pull request 1021)
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Observation
import SwiftUI

@MainActor
@Observable
final class HolzBarShelfColorManager {
    private(set) var colorInfo: MenuBarAverageColorInfo?

    @ObservationIgnored private weak var shelfPanel: HolzBarShelfPanel?

    @ObservationIgnored private var windowImage: CGImage?

    /// The display `windowImage` was captured from: a capture colours only the Shelf on that
    /// display, never one on another (adapted from Ice pull request 1021, see NOTICE).
    @ObservationIgnored private var windowImageDisplayID: CGDirectDisplayID?

    /// When `windowImage` was captured, so one opening does not capture it again.
    @ObservationIgnored private var windowImageCapturedAt: ContinuousClock.Instant?

    /// Whether a capture off the main thread is under way.
    @ObservationIgnored private var isRefreshingWindowImage = false

    /// Observers of the Shelf panel's screen, visibility and frame.
    @ObservationIgnored private var observations = [NSKeyValueObservation]()

    /// Tasks that refresh the colour when the space, the screens or the appearance change.
    @ObservationIgnored private var observerTasks = [Task<Void, Never>]()

    /// Follows the Shelf's frame at most every 0.1 s, with its latest frame.
    @ObservationIgnored private let frameThrottle = Debouncer(delay: .milliseconds(100))

    /// Captures the menu bar and wallpaper every 5 seconds, only while the Shelf is visible.
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    func performSetup(with shelfPanel: HolzBarShelfPanel) {
        self.shelfPanel = shelfPanel
        configureObservers()
    }

    private func configureObservers() {
        guard let shelfPanel else {
            return
        }

        observations = [
            shelfPanel.observe(\.screen, options: [.initial, .new]) { [weak self] panel, _ in
                Task { @MainActor [weak self] in
                    guard let self, panel.isVisible, let screen = panel.screen else {
                        return
                    }
                    // The colour follows the capture: a Shelf that moved to another display
                    // must not keep the colour of the old one.
                    updateAllProperties(with: panel.frame, screen: screen)
                }
            },
            shelfPanel.observe(\.isVisible, options: [.initial, .new]) { [weak self] panel, _ in
                Task { @MainActor [weak self] in
                    guard let self else {
                        return
                    }
                    // The capture timer exists only while the Shelf is visible: a hidden
                    // Shelf shows no colour, so capturing for it only woke holzBar.
                    if panel.isVisible {
                        startRefreshTimer()
                        refresh()
                    } else {
                        stopRefreshTimer()
                    }
                }
            },
            shelfPanel.observe(\.frame, options: [.initial, .new]) { [weak self] panel, _ in
                Task { @MainActor [weak panel] in
                    self?.frameThrottle.throttle(latest: true) { [weak self, weak panel] in
                        guard
                            let self,
                            let panel,
                            let screen = panel.screen,
                            panel.isVisible
                        else {
                            return
                        }
                        withAnimation(.interactiveSpring) {
                            self.updateColorInfo(with: panel.frame, screen: screen)
                        }
                    }
                }
            },
        ]

        let notifications: [(NotificationCenter, Notification.Name)] = [
            (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification),
            (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
            (DistributedNotificationCenter.default(), DistributedNotificationCenter.interfaceThemeChangedNotification),
        ]
        observerTasks = notifications.map { center, name in
            Task { [weak self] in
                for await _ in center.notifications(named: name) {
                    self?.refresh()
                }
            }
        }
    }

    /// Starts capturing every 5 seconds (with a tolerance, so macOS can coalesce it).
    func startRefreshTimer() {
        // macOS 27 uses the flat colour and never captures, so there is nothing to refresh.
        if #available(macOS 27.0, *) {
            return
        }
        guard refreshTask == nil else {
            return
        }
        refreshTask = Task { [weak self] in
            while true {
                do {
                    try await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
                } catch {
                    return
                }
                self?.refresh()
            }
        }
    }

    /// Stops the periodic capture.
    func stopRefreshTimer() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    /// Captures the menu bar and wallpaper and updates the colour, only while the Shelf is
    /// visible. On macOS 27 it only follows the appearance with the flat colour.
    private func refresh() {
        guard let shelfPanel, shelfPanel.isVisible else {
            return
        }
        if #available(macOS 27.0, *) {
            setColor27()
            return
        }
        guard let screen = shelfPanel.screen else {
            return
        }
        updateWindowImage(for: screen)
        withAnimation {
            self.updateColorInfo(with: shelfPanel.frame, screen: screen)
        }
    }

    private func updateWindowImage(for screen: NSScreen) {
        // On macOS 27 a capture lights the recording indicator, and its colour would replace
        // the flat one the glyphs were cut for.
        if #available(macOS 27.0, *) {
            return
        }
        // Nothing captures the screen before Screen Recording is granted; the previous
        // colour stays.
        guard ScreenCapture.cachedCheckPermissions() else {
            return
        }

        let displayID = screen.displayID
        // A failed capture never leaves the colours of another display behind; one of the same
        // display keeps the last good image, so the colour does not flash to the default.
        if windowImageDisplayID != displayID {
            windowImage = nil
            windowImageDisplayID = nil
            windowImageCapturedAt = nil
        }

        // One opening asks several times (the show, the screen and the visibility observers).
        // Only a display without a capture is captured before the panel is drawn.
        switch ShelfOpening.colorCapture(
            holdsCaptureOfDisplay: windowImage != nil,
            age: windowImageCapturedAt.map { ContinuousClock.now - $0 }
        ) {
        case .captureNow:
            if let capture = Self.captureWindowImage(of: displayID) {
                hold(capture, of: displayID)
            }
        case .reuseThenRefresh:
            refreshWindowImage(of: displayID)
        case .reuse:
            break
        }
    }

    /// Captures the display off the main thread and draws the new colour when it arrives.
    /// Only one such capture runs at a time, so one that never returns costs one thread.
    private func refreshWindowImage(of displayID: CGDirectDisplayID) {
        guard !isRefreshingWindowImage else {
            return
        }
        isRefreshingWindowImage = true
        Task { [weak self] in
            let capture = await Self.captureWindowImageOffMain(of: displayID)
            guard let self else {
                return
            }
            isRefreshingWindowImage = false
            // A Shelf closed or moved to another display meanwhile takes nothing from this one.
            guard
                let capture,
                let shelfPanel,
                shelfPanel.isVisible,
                let screen = shelfPanel.screen,
                screen.displayID == displayID
            else {
                return
            }
            hold(capture, of: displayID)
            withAnimation {
                self.updateColorInfo(with: shelfPanel.frame, screen: screen)
            }
        }
    }

    private func hold(_ capture: Capture, of displayID: CGDirectDisplayID) {
        windowImage = capture.image
        windowImageDisplayID = displayID
        windowImageCapturedAt = .now
    }

    /// A capture on its way to the main actor. Nothing else holds the image, so it crosses
    /// the boundary once.
    nonisolated private struct Capture: @unchecked Sendable {
        let image: CGImage
    }

    /// Captures the wallpaper and the menu bar of the display; `nil` when that fails.
    private nonisolated static func captureWindowImage(of displayID: CGDirectDisplayID) -> Capture? {
        let windows = WindowInfo.createWindows(option: .onScreen)

        guard let wallpaperWindow = WindowInfo.wallpaperWindow(from: windows, for: displayID) else {
            return nil
        }
        // A display whose menu bar window is not on screen (a hidden bar) is sampled from its
        // wallpaper alone.
        let windowIDs = [WindowInfo.menuBarWindow(from: windows, for: displayID)?.windowID, wallpaperWindow.windowID]
            .compactMap { $0 }

        guard let image = ScreenCapture.captureWindows(
            with: windowIDs,
            screenBounds: withMutableCopy(of: wallpaperWindow.bounds) { $0.size.height = 1 },
            option: .nominalResolution
        ) else {
            return nil
        }
        return Capture(image: image)
    }

    /// ``captureWindowImage(of:)`` off the main actor.
    @concurrent
    private nonisolated static func captureWindowImageOffMain(of displayID: CGDirectDisplayID) async -> Capture? {
        captureWindowImage(of: displayID)
    }

    private func updateColorInfo(with frame: CGRect, screen: NSScreen) {
        // macOS 27 keeps its flat colour, which nothing here may replace or clear.
        if #available(macOS 27.0, *) {
            return
        }
        // A capture of another display says nothing about this one.
        guard let image = windowImage, windowImageDisplayID == screen.displayID else {
            colorInfo = nil
            return
        }

        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)

        let insetScreenFrame = screen.frame.insetBy(dx: frame.width / 2, dy: 0)
        let percentage = ((frame.midX - insetScreenFrame.minX) / insetScreenFrame.width).clamped(to: 0...1)

        let cropRect = CGRect(x: imageBounds.width * percentage, y: 0, width: 0, height: 1)
            .insetBy(dx: -150, dy: 0)
            .intersection(imageBounds)

        guard
            let croppedImage = image.cropping(to: cropRect),
            let averageColor = croppedImage.averageColor()
        else {
            return
        }

        // Just use `menuBarWindow` as the source for now, regardless
        // of whether its image contributed to the average.
        colorInfo = MenuBarAverageColorInfo(color: averageColor, source: .menuBarWindow)
    }

    func updateAllProperties(with frame: CGRect, screen: NSScreen) {
        if #available(macOS 27.0, *) {
            return
        }
        updateWindowImage(for: screen)
        updateColorInfo(with: frame, screen: screen)
    }

    /// One flat colour for macOS 27, where the menu bar window cannot be captured.
    ///
    /// Item images are cut out of a capture of the bar, so a colour read off the bar
    /// would only match the moment of that capture: when a dark window later sits under
    /// the menu bar, or the holzBar Shelf opens on the other display, the panel and the items
    /// disagree. A flat colour that follows the system appearance always agrees with the
    /// glyphs, which the capture takes in that same appearance.
    static func flatColor27() -> CGColor {
        var color = NSColor.windowBackgroundColor
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? color
        }
        return color.cgColor
    }

    /// Sets the flat macOS 27 colour.
    func setColor27() {
        colorInfo = MenuBarAverageColorInfo(color: Self.flatColor27(), source: .menuBarWindow)
    }
}
