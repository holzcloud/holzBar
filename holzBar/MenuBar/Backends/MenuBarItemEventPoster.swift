//
//  MenuBarItemEventPoster.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import os
import OSLog

/// Moves and clicks menu bar items by posting CGEvents to them, as holzBar does
/// before macOS 27, where every item is a window that can be dragged and clicked.
///
/// The posting runs on the main actor, where the event taps it waits on deliver
/// their callbacks; the window bounds it polls are read off the main actor. An
/// `AsyncLock` keeps two moves or clicks from overlapping.
@MainActor
final class MenuBarItemEventPoster {
    typealias EventError = MenuBarItemManager.EventError
    typealias MoveDestination = MenuBarItemManager.MoveDestination

    /// Logger for posting events.
    private let logger = Logger.eventPoster

    /// Serialises the posting of move and click events, so two never overlap
    /// (holzBar's own FIFO, cancellation-aware lock, see `AsyncLock`).
    private let eventLock = AsyncLock()

    /// Timestamp of the most recent menu bar item move operation.
    private(set) var lastMoveOperationTimestamp: ContinuousClock.Instant?

    /// Cached timeouts for move operations.
    private var moveOperationTimeouts = [MenuBarItemTag: Duration]()

    /// Returns a Boolean value that indicates whether the user has
    /// paused input for at least the given duration.
    ///
    /// - Parameter duration: The duration that certain types of input
    ///   events must not have occured within in order to return `true`.
    static func hasUserPausedInput(for duration: Duration) -> Bool {
        NSEvent.heldModifierFlags.isEmpty &&
        !MouseHelpers.lastMovementOccurred(within: duration) &&
        !MouseHelpers.lastScrollWheelOccurred(within: duration) &&
        !MouseHelpers.isButtonPressed()
    }

    /// Waits asynchronously for the user to pause input.
    ///
    /// Gives up with ``EventError/userInputNotPaused`` after five seconds, and with
    /// ``EventError/cannotComplete`` when the calling task is cancelled, so a move or
    /// click never waits for good.
    static func waitForUserToPauseInput() async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !Self.hasUserPausedInput(for: .milliseconds(50)) {
            guard ContinuousClock.now < deadline else {
                Logger.eventPoster.notice("Timed out waiting for the user to pause input")
                throw EventError.userInputNotPaused
            }
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                throw EventError.cannotComplete
            }
        }
    }

    /// Waits between move operations for a dynamic amount of time,
    /// based on the timestamp of the last move operation.
    private func waitForMoveOperationBuffer() async throws {
        if let timestamp = lastMoveOperationTimestamp {
            let buffer = max(.milliseconds(25) - timestamp.duration(to: .now), .zero)
            logger.debug("Move operation buffer: \(buffer, privacy: .public)")
            do {
                try await Task.sleep(for: buffer)
            } catch {
                throw EventError.cannotComplete
            }
        }
    }

    /// Waits for the given duration between event operations.
    ///
    /// Since most event operations must perform cleanup or otherwise
    /// run to completion, this method ignores task cancellation.
    static func eventSleep(for duration: Duration = .milliseconds(25)) async {
        let task = Task {
            try? await Task.sleep(for: duration)
        }
        await task.value
    }

    /// Returns the current bounds for the given item.
    ///
    /// `@concurrent` runs the window server query off the main actor.
    @concurrent
    nonisolated func getCurrentBounds(for item: MenuBarItem) async throws -> CGRect {
        guard let bounds = Bridging.getWindowBounds(for: item.windowID) else {
            throw EventError.missingItemBounds(item)
        }
        return bounds
    }

    /// Returns the current mouse location.
    private func getMouseLocation() throws -> CGPoint {
        guard let location = MouseHelpers.locationCoreGraphics else {
            throw EventError.missingMouseLocation
        }
        return location
    }

    /// Returns the process identifier that can be used to create
    /// and post a menu bar item event.
    private nonisolated func getEventPID(for item: MenuBarItem) -> pid_t {
        item.sourcePID ?? item.ownerPID
    }

    /// Returns an event source for a menu bar item event operation.
    ///
    /// The cache is guarded by a lock. The unchecked lock API is used because
    /// `CGEventSource` is not Sendable.
    private func getEventSource(
        with stateID: CGEventSourceStateID = .hidSystemState
    ) throws -> CGEventSource {
        enum Context {
            static let sources = OSAllocatedUnfairLock(uncheckedState: [CGEventSourceStateID: CGEventSource]())
        }
        return try Context.sources.withLockUnchecked { sources in
            if let source = sources[stateID] {
                return source
            }
            guard let source = CGEventSource(stateID: stateID) else {
                throw EventError.invalidEventSource
            }
            sources[stateID] = source
            return source
        }
    }

    /// Prevents local events from being suppressed.
    private func permitLocalEvents() throws {
        let source = try getEventSource(with: .combinedSessionState)
        let states: [CGEventSuppressionState] = [
            .eventSuppressionStateRemoteMouseDrag,
            .eventSuppressionStateSuppressionInterval,
        ]
        for state in states {
            source.setLocalEventsFilterDuringSuppressionState(.permitAllEvents, state: state)
        }
        source.localEventsSuppressionInterval = 0
    }

    /// Posts an event to the given menu bar item and waits until
    /// it is received before returning.
    ///
    /// - Parameters:
    ///   - event: The event to post.
    ///   - item: The menu bar item that the event targets.
    ///   - timeout: The base duration to wait before throwing an error.
    ///     The value of this parameter is multiplied by `count` to
    ///     produce the actual timeout duration, which `bound` may raise.
    ///   - count: The number of times to repeat the operation. As it
    ///     is considerably more efficient, prefer increasing this value
    ///     over repeatedly calling `postEventWithBarrier`.
    ///   - bound: How long the barrier waits when an event is lost
    ///     (``EventBarrierPolicy/Bound``); a successful round trip
    ///     returns as soon as its exit event arrives.
    private func postEventWithBarrier(
        _ event: CGEvent,
        to item: MenuBarItem,
        timeout: Duration,
        repeating count: Int = 1,
        bound: EventBarrierPolicy.Bound = .main
    ) async throws {
        MouseHelpers.hideCursor()
        defer {
            MouseHelpers.showCursor()
        }

        guard
            let entryEvent = CGEvent.uniqueNullEvent(),
            let exitEvent = CGEvent.uniqueNullEvent()
        else {
            throw EventError.eventCreationFailure(item)
        }

        let pid = getEventPID(for: item)
        event.setTargetPID(pid)

        let firstLocation = EventTap.Location.pid(pid)
        let secondLocation = EventTap.Location.sessionEventTap

        let wait = bound.wait(timeout: timeout, count: count)
        let losesRoundTrip = Defaults.bool(forKey: .debugDropsBarrierExitEvent)
        let startedAt = ContinuousClock.now
        var count = count

        let timeoutTask = Task(timeout: wait) {
            // Resumed once: by the exit event, by cancellation (which is how the timeout
            // ends the barrier) or by a check that the barrier cannot complete.
            let barrier = ResumeOnce<Void>()

            // Listen for the following events at the first location
            // and perform the following actions:
            //
            // - Entry event: Decrement the count and post the real
            //   event to the second location (handled in EventTap 2).
            // - Exit event: Resume the barrier.
            //
            // These events serve as start (or continue) and stop
            // signals, and are discarded.
            let eventTap1 = EventTap(
                label: "EventTap 1",
                type: .null,
                location: firstLocation,
                placement: .headInsertEventTap,
                option: .defaultTap
            ) { tap, rEvent in
                if rEvent.matches(entryEvent, byIntegerFields: [.eventSourceUserData]) {
                    // The debug default loses the round trip: the real event never reaches
                    // the item, no exit event comes back, and the barrier times out.
                    guard !losesRoundTrip else {
                        return nil
                    }
                    count -= 1
                    event.post(to: secondLocation)
                    return nil
                }
                if rEvent.matches(exitEvent, byIntegerFields: [.eventSourceUserData]) {
                    tap.disable()
                    barrier.resume(with: .success(()))
                    return nil
                }
                return rEvent
            }

            // Listen for the real event at the second location and,
            // depending on the count, post either the entry or exit
            // event to the first location (handled in EventTap 1).
            let eventTap2 = EventTap(
                label: "EventTap 2",
                type: event.type,
                location: secondLocation,
                placement: .tailAppendEventTap,
                option: .listenOnly
            ) { tap, rEvent in
                guard rEvent.matches(event, byIntegerFields: CGEventField.menuBarItemEventFields) else {
                    return rEvent
                }
                if count <= 0 {
                    tap.disable()
                    exitEvent.post(to: firstLocation)
                } else {
                    entryEvent.post(to: firstLocation)
                }
                rEvent.setTargetPID(pid)
                return rEvent
            }

            // The array keeps the taps alive until the barrier ends; on every way out
            // (exit event, timeout, cancellation, failure) they stop listening here, on
            // the main actor.
            let eventTaps = [eventTap1, eventTap2]
            defer {
                for eventTap in eventTaps {
                    eventTap.disable()
                }
            }

            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    // A barrier cancelled before it started enables and posts nothing.
                    guard barrier.store(continuation) else {
                        return
                    }
                    if let error = self.enableBarrierTaps(eventTaps, pid: pid, item: item) {
                        barrier.resume(throwing: error)
                        return
                    }
                    entryEvent.post(to: firstLocation)
                }
            } onCancel: {
                barrier.resume(throwing: CancellationError())
            }
        }
        do {
            try await withTaskCancellationHandler {
                try await timeoutTask.value
            } onCancel: {
                timeoutTask.cancel()
            }
            logger.debug(
                "Event barrier round trip took \(startedAt.duration(to: .now), privacy: .public) of \(wait, privacy: .public)"
            )
        } catch is TaskTimeoutError {
            logger.notice("Event barrier timed out after \(wait, privacy: .public)")
            throw EventError.eventOperationTimeout(item)
        } catch let error as EventError {
            throw error
        } catch {
            throw EventError.cannotComplete
        }
    }

    /// Enables the taps of an event barrier, or returns the error to fail it with at once
    /// when it cannot complete, instead of waiting for its timeout.
    ///
    /// The target process may have quit since the item was read, and a tap whose port
    /// could not be created stays silent when enabled.
    private func enableBarrierTaps(_ eventTaps: [EventTap], pid: pid_t, item: MenuBarItem) -> EventError? {
        // `EPERM` means the process exists but is not ours; only `ESRCH` means it is gone.
        if kill(pid, 0) == -1, errno == ESRCH {
            logger.notice("The target process of the event barrier is gone")
            return .cannotComplete
        }
        for eventTap in eventTaps {
            eventTap.enable()
        }
        if let invalidTap = eventTaps.first(where: { !$0.isValid }) {
            logger.error("\(invalidTap.label, privacy: .public) is not valid")
            return .eventCreationFailure(item)
        }
        return nil
    }

    /// Returns whether the given error is an event barrier that timed out, which means
    /// an event was lost.
    private static func isBarrierTimeout(_ error: any Error) -> Bool {
        if case .eventOperationTimeout = error as? EventError {
            return true
        }
        return false
    }

    /// Casts forbidden magic to make a menu bar item receive and
    /// respond to an event during a move operation.
    ///
    /// - Parameters:
    ///   - event: The event to post.
    ///   - item: The menu bar item that the event targets.
    ///   - timeout: The base duration to wait before throwing an error.
    ///     The value of this parameter is multiplied by `count` to
    ///     produce the actual timeout duration, which `bound` may raise.
    ///   - count: The number of times to repeat the operation. As it
    ///     is considerably more efficient, prefer increasing this value
    ///     over repeatedly calling `scrombleEvent`.
    ///   - bound: How long the barrier waits when an event is lost
    ///     (``EventBarrierPolicy/Bound``); a successful round trip
    ///     returns as soon as its exit event arrives.
    private func scrombleEvent(
        _ event: CGEvent,
        item: MenuBarItem,
        timeout: Duration,
        repeating count: Int = 1,
        bound: EventBarrierPolicy.Bound = .main
    ) async throws {
        MouseHelpers.hideCursor()
        defer {
            MouseHelpers.showCursor()
        }

        guard
            let entryEvent = CGEvent.uniqueNullEvent(),
            let exitEvent = CGEvent.uniqueNullEvent()
        else {
            throw EventError.eventCreationFailure(item)
        }

        let pid = getEventPID(for: item)
        event.setTargetPID(pid)

        let firstLocation = EventTap.Location.pid(pid)
        let secondLocation = EventTap.Location.sessionEventTap

        let wait = bound.wait(timeout: timeout, count: count)
        let losesRoundTrip = Defaults.bool(forKey: .debugDropsBarrierExitEvent)
        let startedAt = ContinuousClock.now
        var count = count

        let timeoutTask = Task(timeout: wait) {
            // Resumed once: by the exit event, by cancellation (which is how the timeout
            // ends the barrier) or by a check that the barrier cannot complete.
            let barrier = ResumeOnce<Void>()

            // Listen for the following events at the first location
            // and perform the following actions:
            //
            // - Entry event: Decrement the count and post the real
            //   event to the second location (handled in EventTap 2).
            // - Exit event: Resume the barrier.
            //
            // These events serve as start (or continue) and stop
            // signals, and are discarded.
            let eventTap1 = EventTap(
                label: "EventTap 1",
                type: .null,
                location: firstLocation,
                placement: .headInsertEventTap,
                option: .defaultTap
            ) { tap, rEvent in
                if rEvent.matches(entryEvent, byIntegerFields: [.eventSourceUserData]) {
                    // The debug default loses the round trip: the real event never reaches
                    // the item, no exit event comes back, and the barrier times out.
                    guard !losesRoundTrip else {
                        return nil
                    }
                    count -= 1
                    event.post(to: secondLocation)
                    return nil
                }
                if rEvent.matches(exitEvent, byIntegerFields: [.eventSourceUserData]) {
                    tap.disable()
                    barrier.resume(with: .success(()))
                    return nil
                }
                return rEvent
            }

            // Listen for the real event at the second location and
            // post the real event to the first location (handled in
            // EventTap 3).
            let eventTap2 = EventTap(
                label: "EventTap 2",
                type: event.type,
                location: secondLocation,
                placement: .tailAppendEventTap,
                option: .listenOnly
            ) { tap, rEvent in
                guard rEvent.matches(event, byIntegerFields: CGEventField.menuBarItemEventFields) else {
                    return rEvent
                }
                if count <= 0 {
                    tap.disable()
                }
                event.post(to: firstLocation)
                rEvent.setTargetPID(pid)
                return rEvent
            }

            // Listen for the real event at the first location and,
            // depending on the count, post either the entry or exit
            // event to the first location (handled in EventTap 1).
            let eventTap3 = EventTap(
                label: "EventTap 3",
                type: event.type,
                location: firstLocation,
                placement: .headInsertEventTap,
                option: .listenOnly
            ) { tap, rEvent in
                guard rEvent.matches(event, byIntegerFields: CGEventField.menuBarItemEventFields) else {
                    return rEvent
                }
                if count <= 0 {
                    tap.disable()
                    exitEvent.post(to: firstLocation)
                } else {
                    entryEvent.post(to: firstLocation)
                }
                rEvent.setTargetPID(pid)
                return rEvent
            }

            // The array keeps the taps alive until the barrier ends; on every way out
            // (exit event, timeout, cancellation, failure) they stop listening here, on
            // the main actor.
            let eventTaps = [eventTap1, eventTap2, eventTap3]
            defer {
                for eventTap in eventTaps {
                    eventTap.disable()
                }
            }

            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    // A barrier cancelled before it started enables and posts nothing.
                    guard barrier.store(continuation) else {
                        return
                    }
                    if let error = self.enableBarrierTaps(eventTaps, pid: pid, item: item) {
                        barrier.resume(throwing: error)
                        return
                    }
                    entryEvent.post(to: firstLocation)
                }
            } onCancel: {
                barrier.resume(throwing: CancellationError())
            }
        }
        do {
            try await withTaskCancellationHandler {
                try await timeoutTask.value
            } onCancel: {
                timeoutTask.cancel()
            }
            logger.debug(
                "Event barrier round trip took \(startedAt.duration(to: .now), privacy: .public) of \(wait, privacy: .public)"
            )
        } catch is TaskTimeoutError {
            logger.notice("Event barrier timed out after \(wait, privacy: .public)")
            throw EventError.eventOperationTimeout(item)
        } catch let error as EventError {
            throw error
        } catch {
            throw EventError.cannotComplete
        }
    }

    /// Returns the default timeout for move operations associated
    /// with the given item.
    private func getDefaultMoveOperationTimeout(for item: MenuBarItem) -> Duration {
        if item.isBentoBox {
            // Bento Boxes (i.e. Control Center groups) generally
            // take a little longer to respond.
            return .milliseconds(100)
        }
        return .milliseconds(50)
    }

    /// Returns the cached timeout for move operations associated
    /// with the given item.
    private func getMoveOperationTimeout(for item: MenuBarItem) -> Duration {
        if let timeout = moveOperationTimeouts[item.tag] {
            return timeout
        }
        return getDefaultMoveOperationTimeout(for: item)
    }

    /// Updates the cached timeout for move operations associated
    /// with the given item.
    private func updateMoveOperationTimeout(_ timeout: Duration, for item: MenuBarItem) {
        let current = getMoveOperationTimeout(for: item)
        let average = (timeout + current) / 2
        let clamped = average.clamped(min: .milliseconds(25), max: .milliseconds(150))
        moveOperationTimeouts[item.tag] = clamped
    }

    /// Returns the target points for creating the events needed to
    /// move a menu bar item to the given destination.
    private func getTargetPoints(
        forMoving item: MenuBarItem,
        to destination: MoveDestination
    ) async throws -> (start: CGPoint, end: CGPoint) {
        let itemBounds = try await getCurrentBounds(for: item)
        let targetBounds = try await getCurrentBounds(for: destination.targetItem)
        switch destination {
        case .leftOfItem:
            var start = CGPoint(x: targetBounds.minX, y: targetBounds.minY)
            var end = start
            if itemBounds.maxX <= targetBounds.minX {
                // Direction of movement: ->
                end.x -= itemBounds.width
            } else {
                // Direction of movement: <-
                start.x -= 1
            }
            return (start, end)
        case .rightOfItem:
            var start = CGPoint(x: targetBounds.maxX, y: targetBounds.minY)
            var end = start
            if itemBounds.minX <= targetBounds.maxX {
                // Direction of movement: ->
                end.x -= itemBounds.width
            } else {
                // Direction of movement: <-
                start.x += 1
            }
            return (start, end)
        }
    }

    /// The tolerance used when checking whether an item has reached its
    /// destination.
    ///
    /// Window bounds come from the window server and carry sub-point values on a
    /// scaled display, so two items that are visually flush can report edges that
    /// differ by a fraction. Comparing them exactly made a move that had in fact
    /// succeeded look like a failure, sending it around the retry loop again — up
    /// to `maxAttempts` times, each with its own wait. A tolerance well under the
    /// width of the narrowest menu bar item cannot accept a wrong position.
    private static let positionTolerance: CGFloat = 2

    /// Returns a Boolean value that indicates whether the given menu bar
    /// item has the correct position, relative to the given destination.
    private func itemHasCorrectPosition(
        item: MenuBarItem,
        for destination: MoveDestination
    ) async throws -> Bool {
        let itemBounds = try await getCurrentBounds(for: item)
        let targetBounds = try await getCurrentBounds(for: destination.targetItem)
        let tolerance = Self.positionTolerance
        return switch destination {
        case .leftOfItem: abs(itemBounds.maxX - targetBounds.minX) <= tolerance
        case .rightOfItem: abs(itemBounds.minX - targetBounds.maxX) <= tolerance
        }
    }

    /// Waits for a menu bar item to respond to a series of previously
    /// posted move events.
    ///
    /// - Parameters:
    ///   - item: The item to check for a response.
    ///   - initialOrigin: The origin of the item before the events were posted.
    ///   - timeout: The duration to wait before throwing an error.
    private func waitForMoveEventResponse(
        from item: MenuBarItem,
        initialOrigin: CGPoint,
        timeout: Duration
    ) async throws -> CGPoint {
        MouseHelpers.hideCursor()
        defer {
            MouseHelpers.showCursor()
        }
        let responseTask = Task.detached {
            while true {
                try Task.checkCancellation()
                let origin = try await self.getCurrentBounds(for: item).origin
                if origin != initialOrigin {
                    return origin
                }
            }
        }
        let timeoutTask = Task(timeout: timeout) {
            try await withTaskCancellationHandler {
                try await responseTask.value
            } onCancel: {
                responseTask.cancel()
            }
        }
        do {
            let origin = try await timeoutTask.value
            logger.debug(
                """
                Item responded to events with new origin: \
                \(String(describing: origin), privacy: .public)
                """
            )
            return origin
        } catch let error as EventError {
            throw error
        } catch is TaskTimeoutError {
            throw EventError.itemResponseTimeout(item)
        } catch {
            throw EventError.cannotComplete
        }
    }

    /// Creates and posts a series of events to move a menu bar item
    /// to the given destination.
    ///
    /// - Parameters:
    ///   - item: The menu bar item to move.
    ///   - destination: The destination to move the menu bar item.
    private func postMoveEvents(item: MenuBarItem, destination: MoveDestination) async throws {
        try await eventLock.lock()
        defer {
            eventLock.unlock()
        }

        var itemOrigin = try await getCurrentBounds(for: item).origin
        let targetPoints = try await getTargetPoints(forMoving: item, to: destination)
        let mouseLocation = try getMouseLocation()
        let source = try getEventSource()

        try permitLocalEvents()

        guard
            let mouseDown = CGEvent.menuBarItemEvent(
                item: item,
                source: source,
                type: .move(.mouseDown),
                location: targetPoints.start
            ),
            let mouseUp = CGEvent.menuBarItemEvent(
                item: destination.targetItem,
                source: source,
                type: .move(.mouseUp),
                location: targetPoints.end
            )
        else {
            throw EventError.eventCreationFailure(item)
        }

        var timeout = getMoveOperationTimeout(for: item)
        logger.debug("Move operation timeout: \(timeout, privacy: .public)")

        lastMoveOperationTimestamp = .now
        MouseHelpers.hideCursor()
        defer {
            MouseHelpers.warpCursor(to: mouseLocation)
            MouseHelpers.showCursor()
            lastMoveOperationTimestamp = .now
            updateMoveOperationTimeout(timeout, for: item)
        }

        do {
            try await scrombleEvent(
                mouseDown,
                item: item,
                timeout: timeout
            )
            itemOrigin = try await waitForMoveEventResponse(
                from: item,
                initialOrigin: itemOrigin,
                timeout: timeout
            )
            try await scrombleEvent(
                mouseUp,
                item: item,
                timeout: timeout,
                repeating: 2 // Double mouse up prevents invalid item state.
            )
            itemOrigin = try await waitForMoveEventResponse(
                from: item,
                initialOrigin: itemOrigin,
                timeout: timeout
            )
            timeout -= timeout / 4
        } catch {
            do {
                logger.warning("Move events failed, posting fallback")
                // A fresh task, so that a cancelled caller does not cancel the cleanup
                // before it posts the mouse up (as in `eventSleep(for:)`).
                try await Task {
                    try await scrombleEvent(
                        mouseUp,
                        item: item,
                        timeout: .milliseconds(100), // Fixed timeout for fallback.
                        repeating: 2, // Double mouse up prevents invalid item state.
                        bound: .fallback // Keeps its designed bound of 200 ms.
                    )
                }.value
            } catch {
                // Catch this for logging purposes only. We want to propagate
                // the original error.
                logger.error("Fallback failed with error: \(error, privacy: .private)")
            }
            timeout = EventBarrierPolicy.moveTimeout(
                afterFailure: timeout,
                barrierTimedOut: Self.isBarrierTimeout(error)
            )
            throw error
        }
    }

    /// Moves a menu bar item to the given destination.
    ///
    /// A move counts as done only when the item stands at its target: after the events were
    /// posted the position is checked, and an item that is still away from its target is a failed
    /// attempt, retried within the attempt budget, and reported as ``EventError/cannotComplete``
    /// when the budget is spent.
    ///
    /// - Parameters:
    ///   - item: The menu bar item to move.
    ///   - destination: The destination to move the item to.
    func move(item: MenuBarItem, to destination: MoveDestination, appState: AppState) async throws {
        guard item.isMovable else {
            throw EventError.itemNotMovable(item)
        }

        try await Self.waitForUserToPauseInput()

        appState.hidEventManager.stopAll()
        defer {
            appState.hidEventManager.startAll()
        }

        try await waitForMoveOperationBuffer()

        logger.log(
            """
            Moving \(item.logString, privacy: .private(mask: .hash)) to \
            \(destination.logString, privacy: .private(mask: .hash))
            """
        )

        guard try await !itemHasCorrectPosition(item: item, for: destination) else {
            logger.debug("Item has correct position, cancelling move")
            return
        }

        MouseHelpers.hideCursor()
        defer {
            MouseHelpers.showCursor()
        }

        let maxAttempts = 8
        // A lost event allows one more attempt, not all of them.
        var budget = EventBarrierPolicy.AttemptBudget(maxAttempts: maxAttempts)
        for n in 1...maxAttempts {
            guard !Task.isCancelled else {
                throw EventError.cannotComplete
            }
            do {
                if try await itemHasCorrectPosition(item: item, for: destination) {
                    logger.debug("Item has correct position, finished with move")
                    return
                }
                try await postMoveEvents(item: item, destination: destination)
                // Posted events are not a finished move: only an item at its target is.
                if try await itemHasCorrectPosition(item: item, for: destination) {
                    logger.debug("Attempt \(n, privacy: .public) succeeded, finished with move")
                    return
                }
                logger.debug("Attempt \(n, privacy: .public) left the item away from its target")
                throw EventError.cannotComplete
            } catch {
                logger.debug("Attempt \(n, privacy: .public) failed: \(error, privacy: .private)")
                if budget.allowsRetry(afterFailedAttempt: n, barrierTimedOut: Self.isBarrierTimeout(error)) {
                    try await waitForMoveOperationBuffer()
                    continue
                }
                if error is EventError {
                    throw error
                }
                throw EventError.cannotComplete
            }
        }
    }

    // MARK: Clicking

    /// Returns the equivalent event subtypes for clicking a menu bar
    /// item with the given mouse button.
    private func getClickSubtypes(
        for mouseButton: CGMouseButton
    ) -> (down: MenuBarItemEventType.ClickSubtype, up: MenuBarItemEventType.ClickSubtype) {
        switch mouseButton {
        case .left: (.leftMouseDown, .leftMouseUp)
        case .right: (.rightMouseDown, .rightMouseUp)
        default: (.otherMouseDown, .otherMouseUp)
        }
    }

    /// Creates and posts a series of events to click a menu bar item.
    ///
    /// - Parameters:
    ///   - item: The menu bar item to click.
    ///   - mouseButton: The mouse button to click the item with.
    private func postClickEvents(item: MenuBarItem, mouseButton: CGMouseButton) async throws {
        try await eventLock.lock()
        defer {
            eventLock.unlock()
        }

        let clickPoint = try await getCurrentBounds(for: item).center
        let mouseLocation = try getMouseLocation()
        let source = try getEventSource()

        try permitLocalEvents()

        let clickTypes = getClickSubtypes(for: mouseButton)
        let timeout = Duration.milliseconds(250)

        guard
            let mouseDown = CGEvent.menuBarItemEvent(
                item: item,
                source: source,
                type: .click(clickTypes.down),
                location: clickPoint
            ),
            let mouseUp = CGEvent.menuBarItemEvent(
                item: item,
                source: source,
                type: .click(clickTypes.up),
                location: clickPoint
            )
        else {
            throw EventError.eventCreationFailure(item)
        }

        MouseHelpers.hideCursor()
        defer {
            MouseHelpers.warpCursor(to: mouseLocation)
            MouseHelpers.showCursor()
        }

        do {
            try await postEventWithBarrier(
                mouseDown,
                to: item,
                timeout: timeout
            )
            try await postEventWithBarrier(
                mouseUp,
                to: item,
                timeout: timeout,
                repeating: 2 // Double mouse up prevents invalid item state.
            )
        } catch {
            do {
                logger.warning("Click events failed, posting fallback")
                // A fresh task, so that a cancelled caller does not cancel the cleanup
                // before it posts the mouse up (as in `eventSleep(for:)`).
                try await Task {
                    try await postEventWithBarrier(
                        mouseUp,
                        to: item,
                        timeout: timeout,
                        repeating: 2, // Double mouse up prevents invalid item state.
                        bound: .fallback // Keeps its designed bound of 500 ms.
                    )
                }.value
            } catch {
                // Catch this for logging purposes only. We want to propagate
                // the original error.
                logger.error("Fallback failed with error: \(error, privacy: .private)")
            }
            throw error
        }
    }

    /// Clicks a menu bar item with the given mouse button.
    ///
    /// - Parameters:
    ///   - item: The menu bar item to click.
    ///   - mouseButton: The mouse button to click the item with.
    func click(item: MenuBarItem, with mouseButton: CGMouseButton, appState: AppState) async throws {

        try await Self.waitForUserToPauseInput()

        logger.log(
            """
            Clicking \(item.logString, privacy: .private(mask: .hash)) with \
            \(mouseButton.logString, privacy: .public)
            """
        )

        appState.hidEventManager.stopAll()
        defer {
            appState.hidEventManager.startAll()
        }

        let maxAttempts = 4
        // A lost event allows one more attempt, not all of them.
        var budget = EventBarrierPolicy.AttemptBudget(maxAttempts: maxAttempts)
        for n in 1...maxAttempts {
            guard !Task.isCancelled else {
                throw EventError.cannotComplete
            }
            do {
                try await postClickEvents(item: item, mouseButton: mouseButton)
                logger.debug("Attempt \(n, privacy: .public) succeeded, finished with click")
                return
            } catch {
                logger.debug("Attempt \(n, privacy: .public) failed: \(error, privacy: .private)")
                if budget.allowsRetry(afterFailedAttempt: n, barrierTimedOut: Self.isBarrierTimeout(error)) {
                    await Self.eventSleep()
                    continue
                }
                if error is EventError {
                    throw error
                }
                throw EventError.cannotComplete
            }
        }
    }
}

// MARK: - MenuBarItemEventType

/// Event types for menu bar item events.
private enum MenuBarItemEventType {
    /// The event type for moving a menu bar item.
    case move(MoveSubtype)
    /// The event type for clicking a menu bar item.
    case click(ClickSubtype)

    var cgEventType: CGEventType {
        switch self {
        case .move(let subtype): subtype.cgEventType
        case .click(let subtype): subtype.cgEventType
        }
    }

    var cgEventFlags: CGEventFlags {
        switch self {
        case .move(.mouseDown): .maskCommand
        case .move, .click: []
        }
    }

    var cgMouseButton: CGMouseButton {
        switch self {
        case .move: .left
        case .click(let subtype): subtype.cgMouseButton
        }
    }

    // MARK: Subtypes

    /// Subtype for menu bar item move events.
    enum MoveSubtype {
        case mouseDown
        case mouseUp

        var cgEventType: CGEventType {
            switch self {
            case .mouseDown: .leftMouseDown
            case .mouseUp: .leftMouseUp
            }
        }
    }

    /// Subtype for menu bar item click events.
    enum ClickSubtype {
        case leftMouseDown
        case leftMouseUp
        case rightMouseDown
        case rightMouseUp
        case otherMouseDown
        case otherMouseUp

        var cgEventType: CGEventType {
            switch self {
            case .leftMouseDown: .leftMouseDown
            case .leftMouseUp: .leftMouseUp
            case .rightMouseDown: .rightMouseDown
            case .rightMouseUp: .rightMouseUp
            case .otherMouseDown: .otherMouseDown
            case .otherMouseUp: .otherMouseUp
            }
        }

        var cgMouseButton: CGMouseButton {
            switch self {
            case .leftMouseDown, .leftMouseUp: .left
            case .rightMouseDown, .rightMouseUp: .right
            case .otherMouseDown, .otherMouseUp: .center
            }
        }

        var clickState: Int64 {
            switch self {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: 1
            case .leftMouseUp, .rightMouseUp, .otherMouseUp: 0
            }
        }
    }
}

// MARK: - CGEventField Helpers

private extension CGEventField {
    /// Key to access a field that contains the event's window identifier.
    static let windowID = CGEventField(rawValue: 0x33)! // swiftlint:disable:this force_unwrapping

    /// Fields that can be used to compare menu bar item events.
    static let menuBarItemEventFields: [CGEventField] = [
        .eventSourceUserData,
        .mouseEventWindowUnderMousePointer,
        .mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
        .windowID,
    ]
}

// MARK: - CGEventFilterMask Helpers

private extension CGEventFilterMask {
    /// Specifies that all events should be permitted during event suppression states.
    static let permitAllEvents: CGEventFilterMask = [
        .permitLocalMouseEvents,
        .permitLocalKeyboardEvents,
        .permitSystemDefinedEvents,
    ]
}

// MARK: - CGEventType Helpers

private extension CGEventType {
    /// A string to use for logging purposes.
    var logString: String {
        switch self {
        case .null: "null event"
        case .leftMouseDown: "leftMouseDown event"
        case .leftMouseUp: "leftMouseUp event"
        case .rightMouseDown: "rightMouseDown event"
        case .rightMouseUp: "rightMouseUp event"
        case .mouseMoved: "mouseMoved event"
        case .leftMouseDragged: "leftMouseDragged event"
        case .rightMouseDragged: "rightMouseDragged event"
        case .keyDown: "keyDown event"
        case .keyUp: "keyUp event"
        case .flagsChanged: "flagsChanged event"
        case .scrollWheel: "scrollWheel event"
        case .tabletPointer: "tabletPointer event"
        case .tabletProximity: "tabletProximity event"
        case .otherMouseDown: "otherMouseDown event"
        case .otherMouseUp: "otherMouseUp event"
        case .otherMouseDragged: "otherMouseDragged event"
        case .tapDisabledByTimeout: "tapDisabledByTimeout event"
        case .tapDisabledByUserInput: "tapDisabledByUserInput event"
        @unknown default: "unknown event"
        }
    }
}

// MARK: - CGMouseButton Helpers

extension CGMouseButton {
    /// A string to use for logging purposes.
    var logString: String {
        switch self {
        case .left: "left mouse button"
        case .right: "right mouse button"
        case .center: "center mouse button"
        @unknown default: "unknown mouse button"
        }
    }
}

// MARK: - CGEvent Helpers

private extension CGEvent {
    /// Returns an event that can be sent to a menu bar item.
    ///
    /// - Parameters:
    ///   - item: The event's target item.
    ///   - source: The event's source.
    ///   - type: The event's specialized type.
    ///   - location: The event's location. Does not need to be
    ///     within the bounds of the item.
    static func menuBarItemEvent(
        item: MenuBarItem,
        source: CGEventSource,
        type: MenuBarItemEventType,
        location: CGPoint
    ) -> CGEvent? {
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type.cgEventType,
            mouseCursorPosition: location,
            mouseButton: type.cgMouseButton
        ) else {
            return nil
        }
        event.setFlags(for: type)
        event.setUserData(ObjectIdentifier(event))
        event.setWindowID(item.windowID, for: type)
        event.setClickState(for: type)
        return event
    }

    /// Returns a null event with unique user data.
    static func uniqueNullEvent() -> CGEvent? {
        guard let event = CGEvent(source: nil) else {
            return nil
        }
        event.setUserData(ObjectIdentifier(event))
        return event
    }

    /// Posts the event to the given event tap location.
    ///
    /// - Parameter location: The event tap location to post the event to.
    func post(to location: EventTap.Location) {
        let type = self.type
        Logger.eventPoster.debug(
            """
            Posting \(type.logString, privacy: .public) \
            to \(location.logString, privacy: .public)
            """
        )
        switch location {
        case .hidEventTap: post(tap: .cghidEventTap)
        case .sessionEventTap: post(tap: .cgSessionEventTap)
        case .annotatedSessionEventTap: post(tap: .cgAnnotatedSessionEventTap)
        case .pid(let pid): postToPid(pid)
        }
    }

    /// Returns a Boolean value that indicates whether the given integer
    /// fields from this event are equivalent to the same integer fields
    /// from the specified event.
    ///
    /// - Parameters:
    ///   - other: The event to compare with this event.
    ///   - fields: The integer fields to check.
    func matches(_ other: CGEvent, byIntegerFields fields: [CGEventField]) -> Bool {
        fields.allSatisfy { field in
            getIntegerValueField(field) == other.getIntegerValueField(field)
        }
    }

    func setTargetPID(_ pid: pid_t) {
        let targetPID = Int64(pid)
        setIntegerValueField(.eventTargetUnixProcessID, value: targetPID)
    }

    private func setFlags(for type: MenuBarItemEventType) {
        flags = type.cgEventFlags
    }

    private func setUserData(_ bitPattern: ObjectIdentifier) {
        let userData = Int64(Int(bitPattern: bitPattern))
        setIntegerValueField(.eventSourceUserData, value: userData)
    }

    private func setWindowID(_ windowID: CGWindowID, for type: MenuBarItemEventType) {
        let windowID = Int64(windowID)

        setIntegerValueField(.mouseEventWindowUnderMousePointer, value: windowID)
        setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: windowID)

        if case .move = type {
            setIntegerValueField(.windowID, value: windowID)
        }
    }

    private func setClickState(for type: MenuBarItemEventType) {
        if case .click(let subtype) = type {
            setIntegerValueField(.mouseEventClickState, value: subtype.clickState)
        }
    }
}

// MARK: - Logger Helpers

nonisolated private extension Logger {
    /// Logger for posting menu bar item events.
    static let eventPoster = Logger(category: "MenuBarItemEventPoster")
}
