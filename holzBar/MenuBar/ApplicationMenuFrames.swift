//
//  ApplicationMenuFrames.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import Observation
import OSLog
import os

/// The frame of the application menu on each display, read off the main thread.
///
/// Show on click and hover, the secondary context menu, hiding application menus,
/// temporarily shown items and the menu bar overlay all need to know where the frontmost
/// application's menus end. Reading that asks the application through Accessibility,
/// which blocks until it answers. holzBar used to read it on the main thread, where its
/// event monitors and the click tap of macOS 27 wait too, so a hung application froze
/// every click on the Mac. Now it is read on a queue of its own, with a short messaging
/// timeout, when something that can change it happens; everything else reads the cache.
@MainActor
@Observable
final class ApplicationMenuFrames {
    /// The frame of the application menu on each display; a missing entry means there is none.
    private(set) var frames = [CGDirectDisplayID: CGRect]()

    /// The Apple menu's x span on each display, relative to the display's left edge, for the
    /// Apple-logo style. Kept from the last read that saw one: the Apple menu does not depend
    /// on the application in front, and a read that finds no menu bar (on macOS 27 while
    /// holzBar's own menus are in front) says nothing about it.
    private(set) var appleMenuSpans = [CGDirectDisplayID: ClosedRange<Double>]()

    /// The displays whose menu bar window is a menu bar Accessibility can reach. The menu
    /// bar overlay draws only there (see `MenuBarManager.hasValidMenuBar(in:for:)`).
    private(set) var validMenuBars = Set<CGDirectDisplayID>()

    /// The queue that reads the frames. Accessibility calls block, so they never run on
    /// the main thread or in the Swift concurrency pool.
    @ObservationIgnored private let queue = DispatchQueue(
        label: "com.holzcloud.holzBar.ApplicationMenuFrames",
        qos: .userInitiated
    )

    /// The number of the latest read. A read that a newer one replaced is dropped.
    @ObservationIgnored private let latestGeneration = OSAllocatedUnfairLock(initialState: 0)

    /// The reads that follow a change once more, for applications that draw their menus late.
    @ObservationIgnored private var settleTask: Task<Void, Never>?

    /// Whether a refresh asked for with ``requestRefresh(reason:)`` has not run yet.
    @ObservationIgnored private var isRefreshRequested = false

    /// Tasks that observe notifications, kept while the cache exists.
    @ObservationIgnored private var observerTasks = [Task<Void, Never>]()

    /// Key-value observers of the workspace.
    @ObservationIgnored private var keyValueObservations = [NSKeyValueObservation]()

    @ObservationIgnored private let logger = Logger(category: "ApplicationMenuFrames")

    /// What one read found on every display.
    private nonisolated struct ReadResult: Sendable {
        var frames = [CGDirectDisplayID: CGRect]()
        var appleMenuSpans = [CGDirectDisplayID: ClosedRange<Double>]()
        var validMenuBars = Set<CGDirectDisplayID>()
    }

    /// When the follow-up reads run after a change, counted from the change: an application
    /// that has just become frontmost may build its menus a moment later.
    private static let settleReads: [Duration] = [.milliseconds(150), .milliseconds(600)]

    deinit {
        for task in observerTasks {
            task.cancel()
        }
        settleTask?.cancel()
    }

    /// Starts following the events that can change the application menu, and reads it.
    func performSetup() {
        // One app switch changes both the frontmost application and the menu bar owner, in the
        // same turn of the main actor. They ask for a refresh instead of running one each, so
        // the switch is read once; a change in a later turn refreshes again.
        keyValueObservations.append(
            NSWorkspace.shared.observe(\.frontmostApplication, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in
                    self?.requestRefresh(reason: "frontmost application changed")
                }
            }
        )
        keyValueObservations.append(
            NSWorkspace.shared.observe(\.menuBarOwningApplication, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in
                    self?.requestRefresh(reason: "menu bar owner changed")
                }
            }
        )
        observerTasks.append(Task { [weak self] in
            let center = NSWorkspace.shared.notificationCenter
            for await _ in center.notifications(named: NSWorkspace.activeSpaceDidChangeNotification) {
                self?.refresh(reason: "active space changed")
            }
        })
        observerTasks.append(Task { [weak self] in
            let center = NotificationCenter.default
            for await _ in center.notifications(named: NSApplication.didChangeScreenParametersNotification) {
                self?.refresh(reason: "screens changed")
            }
        })
        refresh(reason: "setup")
    }

    /// The frame of the application menu on the given screen, from the last read.
    ///
    /// It never asks another application, so it is safe on any input path.
    func frame(for screen: NSScreen) -> CGRect? {
        frames[screen.displayID]
    }

    /// The Apple menu's x span on the given screen, relative to its left edge, from the last
    /// read that saw one.
    ///
    /// It never asks another application, so it is safe on any input path.
    func appleMenuSpan(for screen: NSScreen) -> ClosedRange<Double>? {
        appleMenuSpans[screen.displayID]
    }

    /// Whether the menu bar window of the given display was a menu bar at the last read.
    ///
    /// It never asks another application, so it is safe on the main thread.
    func hasValidMenuBar(on displayID: CGDirectDisplayID) -> Bool {
        validMenuBars.contains(displayID)
    }

    /// Reads the frames now and, unless `settling` is `false`, twice more shortly after
    /// (150 ms and 600 ms), then stops. A refresh replaces the one that is still running.
    ///
    /// - Parameters:
    ///   - reason: What changed, for the debug log.
    ///   - settling: Whether the follow-up reads run.
    func refresh(reason: String, settling: Bool = true) {
        logger.debug("Refreshing application menu frames: \(reason, privacy: .public)")
        settleTask?.cancel()
        settleTask = nil
        read()
        guard settling else {
            return
        }
        settleTask = Task { [weak self] in
            var elapsed = Duration.zero
            for delay in Self.settleReads {
                do {
                    try await Task.sleep(for: delay - elapsed)
                } catch {
                    return
                }
                elapsed = delay
                self?.read(isLate: delay == Self.settleReads.last)
            }
        }
    }

    /// Refreshes once after the callers of this turn of the main actor, however many asked.
    ///
    /// - Parameter reason: What changed, for the debug log; the first caller's is logged.
    private func requestRefresh(reason: String) {
        guard !isRefreshRequested else {
            return
        }
        isRefreshRequested = true
        Task { [weak self] in
            self?.isRefreshRequested = false
            self?.refresh(reason: reason)
        }
    }

    /// Reads the frame on every screen on the queue and publishes the result on the main actor.
    ///
    /// - Parameter isLate: Whether this is the last of the follow-up reads after a change.
    private func read(isLate: Bool = false) {
        let queries = NSScreen.screens.map(\.applicationMenuQuery)
        let generation = latestGeneration.withLock { value in
            value += 1
            return value
        }
        Task { [weak self, queue, latestGeneration] in
            guard let result = await Self.readFrames(
                queries,
                generation: generation,
                latestGeneration: latestGeneration,
                on: queue
            ) else {
                return
            }
            self?.publish(result, generation: generation, isLate: isLate)
        }
    }

    /// Reads the frames on the given queue, or returns `nil` when a newer read started first.
    private nonisolated static func readFrames(
        _ queries: [ApplicationMenuQuery],
        generation: Int,
        latestGeneration: OSAllocatedUnfairLock<Int>,
        on queue: DispatchQueue
    ) async -> ReadResult? {
        await withCheckedContinuation { continuation in
            queue.async {
                var result = ReadResult()
                for query in queries {
                    // A newer read has started; it answers instead.
                    guard latestGeneration.withLock({ $0 }) == generation else {
                        continuation.resume(returning: nil)
                        return
                    }
                    if query.hasValidMenuBar() {
                        result.validMenuBars.insert(query.displayID)
                    }
                    let read = query.readApplicationMenu()
                    if let frame = read.frame {
                        result.frames[query.displayID] = frame
                    }
                    if let span = read.appleMenuSpan {
                        result.appleMenuSpans[query.displayID] = span
                    }
                }
                continuation.resume(returning: result)
            }
        }
    }

    /// Stores the result of a read, unless a newer read has started since.
    private func publish(_ result: ReadResult, generation: Int, isLate: Bool) {
        guard latestGeneration.withLock({ $0 }) == generation else {
            return
        }
        // Stored only when they change: observers redraw on every assignment.
        let framesChanged = result.frames != frames
        if framesChanged {
            frames = result.frames
        }
        // Measurement builds record whether the late read still changed anything.
        if isLate {
            Signposts.event("appMenu.lateRead", framesChanged ? 1 : 0)
        }
        // The Apple menu's span is only ever replaced, never removed.
        for (displayID, span) in result.appleMenuSpans where appleMenuSpans[displayID] != span {
            appleMenuSpans[displayID] = span
        }
        if result.validMenuBars != validMenuBars {
            validMenuBars = result.validMenuBars
        }
    }
}
