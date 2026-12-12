//
//  MenuBarItemProvider27.swift
//  holzBar
//
//  Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
//
//  SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: the macOS 27 approach, follows
//  Thaw by thaw-app (https://github.com/thaw-app/Thaw)
//

@preconcurrency import ApplicationServices
import Cocoa
import OSLog
import os

nonisolated extension Notification.Name {
    /// Posted on the main thread when a read changed where the run of items on a display
    /// starts (`MenuBarItemProvider27.leftEdge(for:)` and the frames behind it), so what is
    /// drawn from that edge follows even when the item cache compares equal.
    static let menuBarItemsAreaDidChange27 = Notification.Name("com.holzcloud.holzBar.MenuBarItemsAreaDidChange27")
}

nonisolated extension AgentLaunches27.Policy {
    /// The policy of a running application.
    init(_ policy: NSApplication.ActivationPolicy) {
        self = switch policy {
        case .regular: .regular
        case .accessory: .accessory
        case .prohibited: .prohibited
        @unknown default: .accessory
        }
    }
}

/// Reads menu bar items through Accessibility on macOS 27.
///
/// macOS 27 draws status items inside MenuBarAgent instead of giving each one a
/// WindowServer window, so the window list the original Ice used is empty. Every process still
/// publishes its items under `AXExtrasMenuBar`, with frames, for the display that
/// has the active menu bar.
@available(macOS 27.0, *)
nonisolated enum MenuBarItemProvider27 {
    /// The bundle identifier of the process that hosts the system items.
    static let menuBarAgentBundleID = "com.apple.MenuBarAgent"

    private struct Entry {
        let element: AXUIElement
        let bundleID: String
        let identifier: String
        let frame: CGRect
    }

    /// What the memory of folded items keeps per item.
    private struct Folded {
        let item: MenuBarItem
        let entry: Entry
    }

    private struct RawItem {
        let element: AXUIElement
        let bundleID: String
        let pid: pid_t
        let identifier: String
        let title: String?
        /// The Accessibility child index, which names an item without an identifier
        /// (`Item-<index>`, a stored key: see `tag(for:)`).
        let index: Int
        /// The item's occurrence among its owner's items with the same title, which its
        /// synthetic window identifier hashes instead of the child index.
        let occurrence: Int
        let frame: CGRect
    }

    /// One process a full read asks, decided before it is asked.
    private struct Request: Sendable {
        let app: NSRunningApplication
        let bundleID: String
        let pid: pid_t
        let timeout: Float
    }

    /// What one process answered when asked for its items.
    ///
    /// A side-by-side read hands it from the thread that asked to the read's queue. What it
    /// holds are values and Accessibility elements, which are immutable references that any
    /// thread may use, so it is sent without a Sendable check.
    private struct ProcessAnswer: @unchecked Sendable {
        /// How the request for the process's extras menu bar ended.
        let result: AXError
        let application: AXUIElement
        /// How many children the bar returned, `nil` when no bar with children was returned.
        let childCount: Int?
        /// The children of MenuBarAgent's bar, empty for every other process.
        let barChildren: [AXUIElement]
        /// The items of the children that have a frame.
        let items: [RawItem]
        /// The frame of the system overflow control, which only MenuBarAgent has.
        let chevronFrame: CGRect?
    }

    private static let logger = Logger(category: "MenuBarItemProvider27")

    /// How long holzBar's own process is waited for.
    private static let ownTimeout: Float = 0.25

    /// How many reads in a row a process's last answer stands in for one that timed out.
    private static let maximumCarriedReads = 4

    /// Accessibility calls block, so they run on their own queue, off the Swift
    /// concurrency pool (see `MenuBarItemImageCache.captureQueue`). It has no priority of its
    /// own, which would be the lowest any of its blocks runs at; ``dispatch(_:_:)`` gives each
    /// block its priority.
    private static let queue = DispatchQueue(label: "com.holzcloud.holzBar.MenuBarItemProvider27")

    /// Runs the block on `queue`: at user-initiated priority, or at utility priority when
    /// nobody waits for the read. Not the background class: such a block can be held back for
    /// minutes under load, and a read a user waits for would queue behind it.
    private static func dispatch(_ context: ItemReadContext, _ block: @escaping @Sendable () -> Void) {
        if context.inBackground {
            queue.async(qos: .utility, flags: .enforceQoS, execute: block)
        } else {
            queue.async(qos: .userInitiated, flags: .enforceQoS, execute: block)
        }
    }

    /// How many processes a full read asks at once, after MenuBarAgent.
    ///
    /// Asked one by one, a read takes the sum of the waits for every slow process: the first
    /// read at launch was measured at 12.7 s. Six at a time, it takes about a sixth of that sum,
    /// or as long as the slowest process when that is longer. A wider read would block more
    /// threads and send MenuBarAgent and the apps more requests at once.
    private static let askWidth = 6

    /// How long after a concealment change landed a read still asks one process after another.
    /// MenuBarAgent animates the bar for about 250 ms then, and several requests at once on top
    /// of that might make it stutter. Whether they do is still to be measured by recording the
    /// bar during reads; the result decides whether this rule stays, or the width shrinks.
    private static let settleWindow: TimeInterval = 0.4

    /// Where the requests of a side-by-side read run: at user-initiated priority, also for a
    /// read nobody waits for. A click or another read someone waits for queues behind it on
    /// `queue`, and waiting for workers there raises only the thread that waits, not them.
    private static let askQueue = DispatchQueue(
        label: "com.holzcloud.holzBar.MenuBarItemProvider27.asks",
        qos: .userInitiated,
        attributes: .concurrent
    )

    /// The provider's mutable state, read from any thread and written on `queue`.
    private struct State {
        var entries = [CGWindowID: Entry]()
        var lastOverflowButtonFrame: CGRect?
        var lastSystemItemFrames = [CGRect]()
        /// System item frames per display. MenuBarAgent describes the bars of both displays in its
        /// windows, unlike other applications, whose items only have frames on the active one.
        var lastSystemFramesByDisplay = [CGDirectDisplayID: [CGRect]]()
        /// Every frame MenuBarAgent draws on each display whose bar is not active: there it
        /// draws the apps' items too, which have no Accessibility frames of their own.
        var lastDrawnFramesByDisplay = [CGDirectDisplayID: [CGRect]]()
        /// The leftmost item drawn on each display, from the last read while that display's
        /// menu bar was active. Hover hit-testing needs it for the display that is not active,
        /// where Accessibility reports no frames at all.
        var lastLeftEdges = [CGDirectDisplayID: CGFloat]()
        /// Processes whose items are concealed. Accessibility keeps reporting their frames where
        /// they were last drawn, so without this they would pass for drawn items.
        var concealedPIDs = Set<pid_t>()
        /// The items macOS folds behind its overflow control, which Accessibility stops reporting
        /// while it is collapsed (macOS 27.2). See `FoldedItemMemory27`.
        var foldedMemory = FoldedItemMemory27<Folded>()
        /// Only used on `queue`.
        var scanSchedule = AccessibilityScanSchedule27()
        /// The processes a read may leave out. Only used on `queue`.
        var roster = ItemScanRoster()
        /// What MenuBarAgent listed for the bar at the last full read. Only used on `queue`.
        var barElements = BarElementMemory<AXUIElement>()
        /// What each process reported at its last read, and how many reads in a row its answer
        /// has been carried over since. Only used on `queue`.
        var lastRawByPID = [pid_t: [RawItem]]()
        var carriedReads = [pid_t: Int]()
        /// Processes whose answer a full read found changed since the item list's signature was
        /// last read, so no owner check takes a change another read saw first for none.
        var unseenChangePIDs = Set<pid_t>()
        var lastItems: [MenuBarItem]?
        var lastReadAt: TimeInterval = 0
        /// When the last concealment change landed on the bar (``noteBarChange()``).
        var lastBarChangeAt = -TimeInterval.infinity
        /// The display with the active menu bar at the last full read and whether the overflow
        /// control was on it, `nil` before the first one (``activationSnapshot()``).
        var lastFullRead: (displayID: CGDirectDisplayID?, controlPresent: Bool)?

        /// Everything the edge of the items area is built from, besides the item cache.
        var itemsAreaInputs: ItemsAreaInputs27 {
            ItemsAreaInputs27(
                leftEdges: lastLeftEdges,
                drawnFramesByDisplay: lastDrawnFramesByDisplay,
                systemItemFrames: lastSystemItemFrames,
                overflowButtonFrame: lastOverflowButtonFrame
            )
        }
    }

    // The state holds Accessibility elements, which are immutable references that any
    // thread may use, so it is guarded by the lock without a Sendable check.
    private static let state = OSAllocatedUnfairLock(uncheckedState: State())

    private static func withState<R>(_ body: (inout State) -> R) -> R {
        state.withLockUnchecked(body)
    }

    /// How far left of the clock's own left edge the other system items reach (measured on
    /// macOS 27.0: 122 points on both displays — battery, Wi-Fi and Control Centre).
    private static let systemItemsSpan: CGFloat = 130

    /// Returns the items on the active menu bar, ordered left to right.
    ///
    /// A caller that asks while another read is under way, or in the moment after one
    /// finished, is answered from that read. holzBar ran one Accessibility sweep per caller
    /// before, and they arrive in bursts: revealing the hidden items set six of them going
    /// in little over a second (measured 2026-09-16), each asking every running process,
    /// while MenuBarAgent was animating the bar. The window is short on purpose — the
    /// before-and-after reads that decide which items sat still for a capture are further
    /// apart than this, so they still see the bar twice.
    ///
    /// Whom a new read asks and at which priority follows ``ItemReadContext/current``. A read
    /// that has to ask everyone is never answered from the one just finished, which may have
    /// left processes out.
    ///
    /// - Parameter markingChangesSeen: Whether the caller reads the item list's signature, so
    ///   the changes the full reads found reach the item cache.
    static func items(markingChangesSeen: Bool = false) async -> [MenuBarItem] {
        // Read here: a task-local value does not follow a block to the queue.
        let context = ItemReadContext.current
        // Read on the main actor, where AppKit changes the list: read on the queue, it races
        // an app launching or quitting, which crashed holzBar's macOS 26 lookup (SourcePIDCache).
        let runningApplications = await MainActor.run {
            NSWorkspace.shared.runningApplications
        }
        return await withCheckedContinuation { continuation in
            dispatch(context) {
                let fresh: [MenuBarItem]? = withState { state in
                    guard
                        !context.asksEveryone,
                        let items = state.lastItems,
                        ProcessInfo.processInfo.systemUptime - state.lastReadAt < freshInterval
                    else {
                        return nil
                    }
                    return items
                }
                if let fresh {
                    if markingChangesSeen {
                        withState { $0.unseenChangePIDs.removeAll() }
                    }
                    logger.debug("Item scan: answered from the read just finished")
                    Signposts.event("itemScan.reused")
                    continuation.resume(returning: fresh)
                    return
                }
                let inputsBefore = withState { $0.itemsAreaInputs }
                let items = readItems(runningApplications: runningApplications, context: context)
                let areaChanged = withState { state in
                    state.lastItems = items
                    state.lastReadAt = ProcessInfo.processInfo.systemUptime
                    if markingChangesSeen {
                        state.unseenChangePIDs.removeAll()
                    }
                    return state.itemsAreaInputs != inputsBefore
                }
                // A concealed item keeps reporting its old frame and the items right of it do
                // not move, so the item cache can compare equal while the edge moved.
                if areaChanged {
                    Task { @MainActor in
                        NotificationCenter.default.post(name: .menuBarItemsAreaDidChange27, object: nil)
                    }
                }
                continuation.resume(returning: items)
            }
        }
    }

    /// How long a finished read stands in for the next one.
    private static let freshInterval: TimeInterval = 0.12

    /// Tells the provider that a concealment change just moved the bar, so a read that starts
    /// in the next moments asks one process after another.
    static func noteBarChange() {
        let now = ProcessInfo.processInfo.systemUptime
        withState { $0.lastBarChangeAt = now }
    }

    /// What the last full read held of the things an application switch can disturb, `nil`
    /// before the first one (``ActivationReadCheck``).
    static func activationSnapshot() -> ActivationReadCheck.LastRead? {
        withState { state in
            guard let read = state.lastFullRead else {
                return nil
            }
            return ActivationReadCheck.LastRead(
                displayID: read.displayID,
                showedOverflowControl: read.controlPresent,
                foldedCount: state.foldedMemory.folded.count,
                itemsLeftEdge: read.displayID.flatMap { state.lastLeftEdges[$0] }.map { Double($0) }
            )
        }
    }

    /// Returns the current frame of the item with the given synthetic identifier.
    ///
    /// holzBar's own items are answered from the last read: asking our own process
    /// from the main thread would wait for the main thread itself. So is every item when
    /// asked on the main thread: holzBar's event monitors and the click tap wait on that
    /// thread, and an application that hangs would hold up every click on the Mac. Off
    /// the main thread the frame is read live. No shorter messaging timeout is set on the
    /// element there: `ItemClicker27` presses the same element, and a press may wait for
    /// the item's menu to open.
    static func currentBounds(for windowID: CGWindowID) -> CGRect? {
        guard let entry = withState({ $0.entries[windowID] }) else {
            return nil
        }
        if entry.bundleID == Constants.bundleIdentifier || Thread.isMainThread {
            return entry.frame
        }
        return frame(of: entry.element) ?? entry.frame
    }

    /// Frames of the system items hosted by MenuBarAgent, from the last read.
    static func systemItemFrames() -> [CGRect] {
        withState { $0.lastSystemItemFrames }
    }

    /// The Accessibility element of the system item drawn at the given point, from the last
    /// read. Control Centre opens from a press on it without lifting concealment.
    static func systemItem(at point: CGPoint) -> (element: AXUIElement, identifier: String)? {
        withState { state in
            state.entries.values
                .first { $0.bundleID == menuBarAgentBundleID && $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
                .map { ($0.element, $0.identifier) }
        }
    }

    /// The frame of the system item with the given Accessibility identifier (such as
    /// `com.apple.menuextra.clock`), from the last read. `nil` before the item was read.
    static func systemItemFrame(identifier: String) -> CGRect? {
        withState { state in
            state.entries.values
                .first { $0.bundleID == menuBarAgentBundleID && $0.identifier == identifier }?.frame
        }
    }

    /// The frame the given item has right now, asked of its process. The call can block, so it
    /// is never made on the main thread.
    static func liveFrame(of element: AXUIElement) -> CGRect? {
        frame(of: element)
    }

    /// The Accessibility element of the system item with the given identifier, from the last
    /// read, for a press when no frame is known.
    static func systemItemElement(identifier: String) -> AXUIElement? {
        withState { state in
            state.entries.values
                .first { $0.bundleID == menuBarAgentBundleID && $0.identifier == identifier }?.element
        }
    }

    /// How many timeouts of young processes that may own an item were asked again at the next
    /// read instead of being paused (``AccessibilityScanSchedule27/youngAge``). For diagnostics.
    static var youngRetries: Int {
        withState { $0.scanSchedule.youngRetries }
    }

    /// The concealed processes that no read has ever shown an item of.
    ///
    /// A concealed process may report no items, so one that was concealed before its first read
    /// (holzBar relaunched while it ran) has nothing to fall back on and drops out of the list.
    static func unreadConcealedPIDs() -> Set<pid_t> {
        withState { state in
            state.concealedPIDs.filter { state.lastRawByPID[$0]?.isEmpty ?? true }
        }
    }

    /// Tells the provider which processes are concealed right now.
    static func setConcealedPIDs(_ pids: Set<pid_t>) {
        withState { $0.concealedPIDs = pids }
    }

    /// The leftmost item drawn on the given display, from the last read while its menu bar
    /// was active.
    static func leftEdge(for displayID: CGDirectDisplayID) -> CGFloat? {
        withState { $0.lastLeftEdges[displayID] }
    }

    /// Frames of the system items drawn on the given display, from the last read.
    ///
    /// A click on the clock of the display whose menu bar is not active has to be recognised
    /// too, or it reaches MenuBarAgent while the assertion still stands and is ignored — which
    /// is why that clock used to need two or three clicks.
    static func systemItemFrames(for displayID: CGDirectDisplayID) -> [CGRect] {
        withState { $0.lastSystemFramesByDisplay[displayID] ?? [] }
    }

    /// Every frame MenuBarAgent draws on the given display, from the last read, when that
    /// display's bar is not active (none for the active display).
    static func drawnFrames(for displayID: CGDirectDisplayID) -> [CGRect] {
        withState { $0.lastDrawnFramesByDisplay[displayID] ?? [] }
    }

    /// Frame of the system overflow button ("<<" / ">>"), from the last read.
    static func overflowButtonFrame() -> CGRect? {
        withState { $0.lastOverflowButtonFrame }
    }

    /// The Accessibility element of the item with the given synthetic identifier, from the
    /// last read. Items drawn on another display are included (see `ItemDrawing27`).
    static func element(forWindowID windowID: CGWindowID) -> AXUIElement? {
        withState { state in
            state.entries[windowID]?.element
                ?? state.foldedMemory.folded.first { $0.windowID == windowID }?.payload.entry.element
        }
    }

    /// The items macOS folded behind its overflow control and Accessibility no longer
    /// reports, from the last read: not drawn, with the frame they were last read at.
    /// Empty without the control, and once an item's process quits or it is read again.
    static func foldedItems() -> [MenuBarItem] {
        withState { state in
            state.foldedMemory.folded.map { candidate in
                let item = candidate.payload.item
                return MenuBarItem(
                    tag: item.tag,
                    syntheticWindowID: item.windowID,
                    ownerPID: item.ownerPID,
                    bounds: item.bounds,
                    title: item.title,
                    isOnScreen: false
                )
            }
        }
    }

    // MARK: Reading

    /// Whether an application launched less than ``AccessibilityScanSchedule27/youngAge`` ago
    /// and may own an item (``AgentLaunches27/mayOwnItem(bundlePath:policy:)``). An application
    /// without a launch date is not young, as before.
    private static func isYoung(_ app: NSRunningApplication) -> Bool {
        guard
            let launchDate = app.launchDate,
            Date.now.timeIntervalSince(launchDate) < AccessibilityScanSchedule27.youngAge
        else {
            return false
        }
        return AgentLaunches27.mayOwnItem(
            bundlePath: app.bundleURL?.path(percentEncoded: false),
            policy: AgentLaunches27.Policy(app.activationPolicy)
        )
    }

    /// Whether the process may own an item by its bundle's place
    /// (``AgentLaunches27/mayOwnItem(bundlePath:policy:)``). A process without a bundle path
    /// counts: nothing tells it apart from an app that owns one.
    private static func mayOwnItem(_ app: NSRunningApplication) -> Bool {
        AgentLaunches27.anyMayOwnItem([
            (bundlePath: app.bundleURL?.path(percentEncoded: false), policy: AgentLaunches27.Policy(app.activationPolicy)),
        ])
    }

    private static func readItems(
        runningApplications: [NSRunningApplication],
        context: ItemReadContext,
        retryIfMenuBarMoves: Bool = true
    ) -> [MenuBarItem] {
        // Timed: a scan that runs while MenuBarAgent is animating the bar is a suspect for
        // the stutter of that animation.
        let started = ProcessInfo.processInfo.systemUptime
        logger.debug("Item scan: started")
        // A read that is repeated begins a second interval inside the first one.
        let scanSignpost = Signposts.begin("itemScan", runningApplications.count)
        defer {
            Signposts.end(scanSignpost)
            let milliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
            logger.debug("Item scan: took \(milliseconds, privacy: .public) ms")
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var rawItems = [RawItem]()
        var chevronFrame: CGRect?
        // A read that races a change of the active menu bar can mix displays, so it
        // is repeated once when the menu bar moves during the read.
        let activeDisplayID = Bridging.getActiveMenuBarDisplayID()
        let activeDisplayBounds = activeDisplayID.map(CGDisplayBounds)

        // MenuBarAgent comes first, alone, and its frames are published before the other
        // processes are asked: a click on the clock needs them, and right after launch
        // the whole read can take seconds (measured 12.7 s).
        let agents = runningApplications.filter { $0.bundleIdentifier == menuBarAgentBundleID }
        let others = runningApplications.filter { $0.bundleIdentifier != menuBarAgentBundleID }
        let applications = agents + others
        let now = ProcessInfo.processInfo.systemUptime
        // The schedule is only used on `queue`, so a copy is read here and written back below.
        var scanSchedule = withState { $0.scanSchedule }
        scanSchedule.retain(running: Set(applications.map(\.processIdentifier)))
        let previousRawByPID = withState { $0.lastRawByPID }
        var lastRawByPID = previousRawByPID
        var carriedReads = withState { $0.carriedReads }
        let runningPIDs = Set(runningApplications.map(\.processIdentifier))
        let concealedPIDs = withState { $0.concealedPIDs }
        lastRawByPID = lastRawByPID.filter { runningPIDs.contains($0.key) }
        carriedReads = carriedReads.filter { runningPIDs.contains($0.key) }
        var roster = withState { $0.roster }
        roster.retain(running: runningPIDs)
        var skipped = 0
        var asksEveryone = context.asksEveryone
        // What MenuBarAgent lists for the bar now, `nil` while it could not be read.
        var agentElements: Set<AXUIElement>?

        // Whether the process is asked and how long it is waited for, `nil` to leave it out.
        // Nothing of one process's answer changes this for another.
        func request(for app: NSRunningApplication) -> Request? {
            guard let bundleID = app.bundleIdentifier else {
                return nil
            }
            let pid = app.processIdentifier
            // Processes without an item that cannot own one are left out (``ItemScanRoster``).
            // holzBar and MenuBarAgent are always asked.
            if
                pid != ownPID,
                bundleID != menuBarAgentBundleID,
                roster.skips(pid: pid, asksEveryone: asksEveryone, isConcealed: concealedPIDs.contains(pid))
            {
                skipped += 1
                return nil
            }
            let timeout: Float
            if pid == ownPID {
                timeout = Self.ownTimeout
            } else if let scheduled = scanSchedule.timeout(for: pid, now: now) {
                timeout = scheduled
            } else {
                return nil
            }
            return Request(app: app, bundleID: bundleID, pid: pid, timeout: timeout)
        }

        // Takes one answer into what the read keeps. It runs on `queue` only, in the order of
        // `applications`, so a side-by-side read leaves what a read one by one would.
        func merge(_ request: Request, _ answer: ProcessAnswer) {
            let app = request.app
            let bundleID = request.bundleID
            let pid = request.pid
            let result = answer.result
            if pid != ownPID {
                let timedOut = result == .cannotComplete
                // Only a timeout asks whether the process is young; the path test is not run
                // for every process at every read.
                let isYoung = timedOut && Self.isYoung(app)
                scanSchedule.record(pid: pid, timedOut: timedOut, now: now, isYoung: isYoung)
            }
            // Only an answer says something about the process's items, not a timeout or an error,
            // and not a bar whose children could not be read.
            let isAnswer = result == .noValue || result == .attributeUnsupported
                || (result == .success && answer.childCount != nil)
            if isAnswer, pid != ownPID, bundleID != menuBarAgentBundleID {
                // An owner is not left out after one answer without items: its bar can be
                // missing from a read while it still runs.
                let hasItems = (answer.childCount ?? 0) > 0 || previousRawByPID[pid]?.isEmpty == false
                roster.noteAnswer(
                    pid: pid,
                    hasItems: hasItems,
                    // Only asked of the bundle when it has none.
                    mayOwnItem: !hasItems && Self.mayOwnItem(app),
                    isConcealed: concealedPIDs.contains(pid),
                    at: now
                )
            }
            guard let childCount = answer.childCount else {
                // macOS 27.2 can leave holzBar's own bar out of a read; holzBar still runs, so
                // its items of the last read stand in (`OwnItemsCarry27`).
                if
                    pid == ownPID,
                    let previous = lastRawByPID[pid],
                    OwnItemsCarry27.carriesLastRead(barReturned: false, lastReadItemCount: previous.count)
                {
                    logger.debug("Item scan: holzBar's own bar was missing; its last items stand in")
                    rawItems.append(contentsOf: previous)
                    return
                }
                // A busy process can miss the time limit for one read. Its items are still
                // there, so the last answer stands for a few reads instead of dropping them
                // from the Shelf and the layout until the next read.
                if
                    pid != ownPID,
                    bundleID != menuBarAgentBundleID,
                    let previous = lastRawByPID[pid],
                    (result == .cannotComplete && carriedReads[pid, default: 0] < Self.maximumCarriedReads)
                        || concealedPIDs.contains(pid)
                {
                    carriedReads[pid, default: 0] += 1
                    rawItems.append(contentsOf: previous)
                }
                return
            }
            // A concealed process may report no items at all (measured with Time Machine: it
            // is gone from the Shelf after it was opened from there and put away again). It
            // still has them, so its last answer stands until it draws them again or quits.
            if
                pid != ownPID,
                bundleID != menuBarAgentBundleID,
                childCount == 0,
                concealedPIDs.contains(pid),
                let previous = lastRawByPID[pid]
            {
                rawItems.append(contentsOf: previous)
                return
            }
            carriedReads[pid] = nil
            if pid != ownPID, childCount > 0 {
                scanSchedule.recordItems(pid: pid)
            }
            if bundleID == menuBarAgentBundleID {
                chevronFrame = answer.chevronFrame
            }
            rawItems.append(contentsOf: answer.items)
            // holzBar's own items are kept too, for a read that misses its bar.
            if bundleID != menuBarAgentBundleID {
                lastRawByPID[pid] = answer.items
            }
            if bundleID == menuBarAgentBundleID {
                // MenuBarAgent's window on the display whose bar is not active holds every item
                // drawn there, not only the system ones, so taking them all made holzBar treat any
                // click as a click on a system item and lift concealment for it. The system
                // items are the rightmost group, and the clock is the widest of them: keep the
                // items within the span they occupy (measured on macOS 27.0: 237 points from the
                // leftmost of them to the clock's right edge).
                var framesByDisplay = [CGDirectDisplayID: [CGRect]]()
                // The elements of the bar, from its own list and from the windows that draw it.
                let windows = elements(answer.application, kAXWindowsAttribute)
                var listed = Set(answer.barChildren)
                for window in windows ?? [] {
                    for child in elements(window, kAXChildrenAttribute) ?? [] {
                        let hosted = elements(child, kAXChildrenAttribute)?.first ?? child
                        listed.insert(child)
                        listed.insert(hosted)
                        guard let itemFrame = frame(of: hosted) else {
                            continue
                        }
                        var display = CGDirectDisplayID(0)
                        var matches: UInt32 = 0
                        CGGetDisplaysWithPoint(CGPoint(x: itemFrame.midX, y: itemFrame.midY), 1, &display, &matches)
                        guard matches > 0 else {
                            continue
                        }
                        framesByDisplay[display, default: []].append(itemFrame)
                    }
                }
                agentElements = windows == nil ? nil : listed
                let perDisplay = framesByDisplay.compactMapValues { frames -> [CGRect]? in
                    guard let clock = frames.max(by: { $0.width < $1.width }), clock.width > 80 else {
                        return nil
                    }
                    return frames.filter { $0.minX >= clock.minX - systemItemsSpan }
                }
                // Every frame on the displays whose bar is not active, for hit tests there.
                let drawnByDisplay = framesByDisplay.filter { $0.key != activeDisplayID }
                withState { state in
                    state.lastSystemFramesByDisplay = perDisplay
                    state.lastDrawnFramesByDisplay = drawnByDisplay
                }
                let systemFrames = rawItems
                    .filter { $0.bundleID == menuBarAgentBundleID && (activeDisplayBounds?.intersects($0.frame) ?? true) }
                    .map(\.frame)
                withState { state in
                    state.lastSystemItemFrames = systemFrames
                    state.lastOverflowButtonFrame = chevronFrame
                }
            }
        }

        // One process: asked, then merged.
        func askAndMerge(_ request: Request) {
            let processSignpost = Signposts.begin("itemScan.process", Int(request.pid))
            let answer = ask(pid: request.pid, bundleID: request.bundleID, timeout: request.timeout)
            defer { Signposts.end(processSignpost, Int(answer.result.rawValue)) }
            merge(request, answer)
        }

        agents.compactMap(request(for:)).forEach(askAndMerge)
        // An element that came to the bar or left it may be the item of a process that reads
        // leave out, so this read asks everyone (``BarElementMemory``).
        var barElements = withState { $0.barElements }
        if barElements.note(agentElements) {
            asksEveryone = true
        }
        let requests = others.compactMap(request(for:))
        // While MenuBarAgent moves the bar the others are asked one by one. A change that
        // landed after this read began, such as during MenuBarAgent's answer, counts too.
        let isSettling = started - withState { $0.lastBarChangeAt } < Self.settleWindow
        if requests.count > 1, !isSettling {
            // The workers only ask; what they answer is merged here, in order.
            let answers = SideBySide.map(count: requests.count, width: Self.askWidth, on: Self.askQueue) { index in
                let request = requests[index]
                let processSignpost = Signposts.begin("itemScan.process", Int(request.pid))
                let answer = ask(pid: request.pid, bundleID: request.bundleID, timeout: request.timeout)
                Signposts.end(processSignpost, Int(answer.result.rawValue))
                return answer
            }
            for (request, answer) in zip(requests, answers) {
                merge(request, answer)
            }
        } else {
            requests.forEach(askAndMerge)
        }

        let changedPIDs = lastRawByPID.filter { pid, items in
            hasChanged(previous: previousRawByPID[pid], answer: .items(comparable(items)), isConcealed: false)
        }.keys
        withState {
            $0.scanSchedule = scanSchedule
            $0.roster = roster
            $0.barElements = barElements
            $0.lastRawByPID = lastRawByPID
            $0.carriedReads = carriedReads
            $0.unseenChangePIDs.formUnion(changedPIDs)
        }

        if retryIfMenuBarMoves, Bridging.getActiveMenuBarDisplayID() != activeDisplayID {
            return readItems(runningApplications: runningApplications, context: context, retryIfMenuBarMoves: false)
        }
        Signposts.event("itemScan.skipped", skipped)
        logger.debug("Item scan: skipped \(skipped, privacy: .public) processes without items")
        let (items, newEntries) = build(
            rawItems.sorted { $0.frame.minX < $1.frame.minX },
            ownPID: ownPID,
            activeDisplayBounds: activeDisplayBounds,
            chevronFrame: chevronFrame
        )
        // Where the items' own run of the bar begins, for hover hit-testing. Only what is
        // drawn counts: a concealed item keeps a stale frame further left, which would make
        // holzBar treat the freed part of the bar as occupied.
        let concealed = withState { $0.concealedPIDs }
        let leftEdge = items
            .filter { item in
                guard !concealed.contains(item.ownerPID) else {
                    return false
                }
                // holzBar's own items are collapsed to nothing on macOS 27 and report a frame at
                // the origin, which would drag the edge to the left of the whole bar and make
                // every spot count as occupied, so hovering would never reveal anything again.
                // A widget counts like any application's item, with the same width test: a
                // collapsed one is 2 points wide and never moves the edge.
                let isOwnItem = item.ownerPID == ownPID && !item.isOwnArrangedItem
                return item.isOnScreen && !isOwnItem && !item.isControlItem && item.bounds.width > 4
            }
            .map(\.bounds.minX)
            .min()
        // The control and the processes that run decide which missing items count as folded.
        let controlPresent = chevronFrame.map { activeDisplayBounds?.intersects($0) ?? true } ?? false
        let running = Set(runningApplications.map(\.processIdentifier))
        let seen = items.compactMap { item -> FoldedItemMemory27<Folded>.Candidate? in
            // holzBar's own items and the system's are never folded away.
            guard
                item.ownerPID != ownPID,
                !item.isControlItem,
                let entry = newEntries[item.windowID],
                entry.bundleID != menuBarAgentBundleID
            else {
                return nil
            }
            return FoldedItemMemory27<Folded>.Candidate(
                windowID: item.windowID,
                ownerPID: item.ownerPID,
                frame: item.bounds,
                payload: Folded(item: item, entry: entry)
            )
        }
        withState { state in
            state.foldedMemory.update(
                seen: seen,
                controlPresent: controlPresent,
                running: running,
                displayID: activeDisplayID,
                displayBounds: activeDisplayBounds
            )
            state.entries = newEntries
            state.lastOverflowButtonFrame = chevronFrame
            state.lastSystemItemFrames = newEntries.values
                .filter { $0.bundleID == menuBarAgentBundleID && (activeDisplayBounds?.intersects($0.frame) ?? true) }
                .map(\.frame)
            if let activeDisplayID, let leftEdge {
                state.lastLeftEdges[activeDisplayID] = leftEdge
            }
            state.lastFullRead = (activeDisplayID, controlPresent)
        }
        return items
    }

    /// Asks one process for its items. The call blocks, so it is only made on `queue`.
    private static func ask(pid: pid_t, bundleID: String, timeout: Float) -> ProcessAnswer {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, timeout)
        var barValue: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(application, kAXExtrasMenuBarAttribute as CFString, &barValue)
        guard
            result == .success,
            let barValue,
            CFGetTypeID(barValue) == AXUIElementGetTypeID(),
            let children = elements(barValue as! AXUIElement, kAXChildrenAttribute) // swiftlint:disable:this force_cast
        else {
            return ProcessAnswer(
                result: result,
                application: application,
                childCount: nil,
                barChildren: [],
                items: [],
                chevronFrame: nil
            )
        }
        var chevronFrame: CGRect?
        var ownerItems = [(element: AXUIElement, identifier: String, index: Int)]()
        for (index, child) in children.enumerated() {
            if bundleID == menuBarAgentBundleID, string(child, kAXRoleAttribute) == kAXButtonRole {
                // The system overflow control ("<<" / ">>").
                chevronFrame = frame(of: child)
                continue
            }
            // MenuBarAgent wraps each system item in a hosting group; the identifier
            // and the drawn frame belong to the item inside it.
            let element = bundleID == menuBarAgentBundleID
                ? (elements(child, kAXChildrenAttribute)?.first ?? child)
                : child
            ownerItems.append((element, string(element, kAXIdentifierAttribute) ?? "", index))
        }
        // Counted over the owner's items without the overflow button, by the title the
        // synthetic window identifier is made from (`tag(for:)`: the identifier, or
        // `Item-<index>` without one), so the button coming or going moves no system item.
        let occurrences = SyntheticWindowID27.occurrences(
            identifiers: ownerItems.map { $0.identifier.isEmpty ? "Item-\($0.index)" : $0.identifier }
        )
        var items = [RawItem]()
        for (child, occurrence) in zip(ownerItems, occurrences) {
            // Items whose frames are on another display stay in the list, marked as not
            // drawn, so a concealed item keeps its section (see `ItemDrawing27`).
            guard let frame = frame(of: child.element) else {
                continue
            }
            items.append(RawItem(
                element: child.element,
                bundleID: bundleID,
                pid: pid,
                identifier: child.identifier,
                title: string(child.element, kAXDescriptionAttribute) ?? string(child.element, kAXTitleAttribute),
                index: child.index,
                occurrence: occurrence,
                frame: frame
            ))
        }
        return ProcessAnswer(
            result: result,
            application: application,
            childCount: children.count,
            barChildren: bundleID == menuBarAgentBundleID ? children : [],
            items: items,
            chevronFrame: chevronFrame
        )
    }

    /// Makes holzBar's items and their entries from what the processes answered, in the order
    /// given. Every read goes through here, so an item has the same synthetic window identifier
    /// and the same drawn state however it was read.
    private static func build(
        _ rawItems: [RawItem],
        ownPID: pid_t,
        activeDisplayBounds: CGRect?,
        chevronFrame: CGRect?
    ) -> (items: [MenuBarItem], entries: [CGWindowID: Entry]) {
        var entries = [CGWindowID: Entry]()
        var items = [MenuBarItem]()
        for raw in rawItems {
            guard let tag = tag(for: raw, ownPID: ownPID) else {
                continue
            }
            let windowID = SyntheticWindowID27.make(bundleID: raw.bundleID, identifier: tag.title, occurrence: raw.occurrence)
            entries[windowID] = Entry(element: raw.element, bundleID: raw.bundleID, identifier: raw.identifier, frame: raw.frame)
            items.append(MenuBarItem(
                tag: tag,
                syntheticWindowID: windowID,
                ownerPID: raw.pid,
                bounds: raw.frame,
                title: raw.title,
                isOnScreen: ItemDrawing27.isDrawn(itemFrame: raw.frame, activeDisplayBounds: activeDisplayBounds, chevronFrame: chevronFrame)
            ))
        }
        return (items, entries)
    }

    // MARK: Reading One Owner

    /// The timeout the scan schedule gives the process now, `nil` while it is skipped. Nothing
    /// is recorded: only the full reads write the schedule. Only used on `queue`.
    private static func currentTimeout(for pid: pid_t, ownPID: pid_t) -> Float? {
        if pid == ownPID {
            return ownTimeout
        }
        return withState { $0.scanSchedule.timeout(for: pid, now: ProcessInfo.processInfo.systemUptime) }
    }

    /// Returns the item with the given synthetic identifier, asking only its owner and
    /// MenuBarAgent, or `nil` when the owner did not answer or does not list it. When the owner
    /// is no longer running, the whole bar is read instead: the identifier stays the same for
    /// the process that took its place, such as after a relaunch.
    ///
    /// The two are all a click needs: the item's frame comes from its owner, and whether it is
    /// drawn from MenuBarAgent's overflow control. Only the returned item's entry is stored, so
    /// that a press and ``currentBounds(for:)`` use this read's element and frame. Everything
    /// else the full reads keep stays as they left it.
    static func drawnItem(windowID: CGWindowID, ownerPID: pid_t) async -> MenuBarItem? {
        let context = ItemReadContext.current
        // Read on the main actor, as in `items()`.
        let runningApplications = await MainActor.run {
            NSWorkspace.shared.runningApplications
        }
        guard runningApplications.contains(where: { $0.processIdentifier == ownerPID }) else {
            // Never answered from the read just finished, which may still hold the old process.
            let items = await ItemReadContext.$current.withValue(.everyone) {
                await items()
            }
            return items.first { $0.windowID == windowID }
        }
        return await withCheckedContinuation { continuation in
            dispatch(context) {
                let item = readItem(windowID: windowID, ownerPID: ownerPID, runningApplications: runningApplications)
                continuation.resume(returning: item)
            }
        }
    }

    private static func readItem(
        windowID: CGWindowID,
        ownerPID: pid_t,
        runningApplications: [NSRunningApplication],
        retryIfMenuBarMoves: Bool = true
    ) -> MenuBarItem? {
        guard
            let owner = runningApplications.first(where: { $0.processIdentifier == ownerPID }),
            let ownerBundleID = owner.bundleIdentifier
        else {
            return nil
        }
        // MenuBarAgent comes first, as in the full read.
        let agents = ownerBundleID == menuBarAgentBundleID
            ? []
            : runningApplications.filter { $0.bundleIdentifier == menuBarAgentBundleID }
        let applications = agents + [owner]
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let activeDisplayID = Bridging.getActiveMenuBarDisplayID()
        let activeDisplayBounds = activeDisplayID.map(CGDisplayBounds)
        let ownerSignpost = Signposts.begin("itemScan.owner", applications.count)
        var chevronFrame: CGRect?
        var rawItems = [RawItem]()
        for app in applications {
            guard let bundleID = app.bundleIdentifier else {
                continue
            }
            let pid = app.processIdentifier
            // A process the schedule skips right now is still asked: a click waits for it.
            let timeout = currentTimeout(for: pid, ownPID: ownPID) ?? AccessibilityScanSchedule27.normalTimeout
            let answer = ask(pid: pid, bundleID: bundleID, timeout: timeout)
            if bundleID == menuBarAgentBundleID {
                chevronFrame = answer.chevronFrame
            }
            if pid == ownerPID {
                rawItems = answer.items
            }
        }
        // As in the full read, a read that races a change of the active menu bar is repeated once.
        if retryIfMenuBarMoves, Bridging.getActiveMenuBarDisplayID() != activeDisplayID {
            Signposts.end(ownerSignpost, 0)
            return readItem(
                windowID: windowID,
                ownerPID: ownerPID,
                runningApplications: runningApplications,
                retryIfMenuBarMoves: false
            )
        }
        let built = build(rawItems, ownPID: ownPID, activeDisplayBounds: activeDisplayBounds, chevronFrame: chevronFrame)
        guard
            let item = built.items.first(where: { $0.windowID == windowID }),
            let entry = built.entries[windowID]
        else {
            Signposts.end(ownerSignpost, 0)
            return nil
        }
        withState { $0.entries[windowID] = entry }
        Signposts.end(ownerSignpost, 1)
        return item
    }

    // MARK: Checking Owners

    /// Whether the items of these processes may have changed since the last full read, asking
    /// only them.
    ///
    /// `true` leaves it to a full read: also when one of them cannot be asked alone (holzBar's
    /// own process, MenuBarAgent, one that quit, has no bundle identifier or is skipped by the
    /// scan schedule), or when another full read found the items of any process changed and the
    /// item list has not caught up. The full reads stay the only writers of what they keep; on a change the
    /// processes are only taken off the list of those a read may leave out, so that read asks them,
    /// and the read just finished no longer stands in for it: it may predate the change.
    static func ownersChanged(_ pids: Set<pid_t>) async -> Bool {
        let context = ItemReadContext.current
        // Read on the main actor, as in `items()`.
        let runningApplications = await MainActor.run {
            NSWorkspace.shared.runningApplications
        }
        return await withCheckedContinuation { continuation in
            dispatch(context) {
                let ownerSignpost = Signposts.begin("itemScan.owner", pids.count)
                let changed = askedOwnersChanged(pids, runningApplications: runningApplications)
                if changed {
                    withState { state in
                        state.lastItems = nil
                        for pid in pids {
                            state.roster.forget(pid: pid)
                        }
                    }
                }
                Signposts.end(ownerSignpost, changed ? 1 : 0)
                logger.debug("Owner check: \(pids.count, privacy: .public) processes, changed: \(changed, privacy: .public)")
                continuation.resume(returning: changed)
            }
        }
    }

    private static func askedOwnersChanged(_ pids: Set<pid_t>, runningApplications: [NSRunningApplication]) -> Bool {
        let (unseen, lastRawByPID, concealedPIDs) = withState {
            ($0.unseenChangePIDs, $0.lastRawByPID, $0.concealedPIDs)
        }
        // Also a change of another process: the answer "unchanged" would leave it out of the cache.
        guard unseen.isEmpty else {
            return true
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Every process has to be one that can be asked alone before any of them is asked.
        var owners = [(pid: pid_t, bundleID: String, timeout: Float)]()
        for pid in pids {
            guard
                pid != ownPID,
                let app = runningApplications.first(where: { $0.processIdentifier == pid }),
                let bundleID = app.bundleIdentifier,
                bundleID != menuBarAgentBundleID,
                let timeout = currentTimeout(for: pid, ownPID: ownPID)
            else {
                return true
            }
            owners.append((pid, bundleID, timeout))
        }
        return owners.contains { owner in
            let answer = ask(pid: owner.pid, bundleID: owner.bundleID, timeout: owner.timeout)
            let compared: OwnerReadCheck.Answer<AXUIElement> = switch answer.result {
            case .success: .items(comparable(answer.items))
            case .cannotComplete: .failed(timedOut: true)
            default: .failed(timedOut: false)
            }
            return hasChanged(previous: lastRawByPID[owner.pid], answer: compared, isConcealed: concealedPIDs.contains(owner.pid))
        }
    }

    private static func comparable(_ items: [RawItem]) -> [OwnerReadCheck.Item<AXUIElement>] {
        items.map { item in
            OwnerReadCheck.Item(
                element: item.element,
                identifier: item.identifier,
                index: item.index,
                minX: item.frame.minX,
                minY: item.frame.minY,
                width: item.frame.width,
                height: item.frame.height
            )
        }
    }

    /// ``OwnerReadCheck`` for what one process answered before, `nil` when it was not read.
    private static func hasChanged(
        previous: [RawItem]?,
        answer: OwnerReadCheck.Answer<AXUIElement>,
        isConcealed: Bool
    ) -> Bool {
        OwnerReadCheck.hasChanged(
            previous: previous.map(comparable),
            answer: answer,
            isConcealed: isConcealed,
            sameElement: { CFEqual($0, $1) }
        )
    }

    private static func tag(for raw: RawItem, ownPID: pid_t) -> MenuBarItemTag? {
        if raw.pid == ownPID {
            // holzBar's control items, identified by `ControlItem`, and its widgets and Dock
            // badges items, whose button carries the autosave name as its identifier. Such an
            // item has the tag the other backends give it, so the layout editor, the Shelf and
            // the search treat it like any item. Another application's item with such an
            // identifier never gets here: it is not holzBar's process.
            if let controlItem = MenuBarItemTag.controlItems.first(where: { $0.title == raw.identifier }) {
                return controlItem
            }
            if OwnArrangedItem.isAutosaveName(raw.identifier) {
                return MenuBarItemTag(namespace: .holzBar, title: raw.identifier)
            }
            return nil
        }
        // The title of an item without an identifier stays `Item-<index>`, although the index
        // can move: it is a stored key of hotkeys, groups, rules and replacement items, and
        // changing it would orphan every one of them, which is worse than the rare re-order it
        // would fix. Its synthetic window identifier follows the index for that reason.
        let title = raw.identifier.isEmpty ? "Item-\(raw.index)" : raw.identifier
        return MenuBarItemTag(namespace: .string(raw.bundleID), title: title)
    }

    // MARK: Accessibility Helpers

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let string = value(element, attribute) as? String, !string.isEmpty else {
            return nil
        }
        return string
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement) // swiftlint:disable:this force_cast
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        value(element, attribute) as? [AXUIElement]
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard
            let positionValue = value(element, kAXPositionAttribute),
            CFGetTypeID(positionValue) == AXValueGetTypeID(),
            let sizeValue = value(element, kAXSizeAttribute),
            CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else {
            return nil
        }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard
            AXValueGetValue(positionValue as! AXValue, .cgPoint, &position), // swiftlint:disable:this force_cast
            AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) // swiftlint:disable:this force_cast
        else {
            return nil
        }
        // The owning process reports these values, so a NaN or a huge one is turned away here.
        return ItemFrame27.validated(origin: position, size: size)
    }
}

@available(macOS 27.0, *)
nonisolated extension MenuBarItem {
    /// Creates an item read through Accessibility on macOS 27.
    init(
        tag: MenuBarItemTag,
        syntheticWindowID: CGWindowID,
        ownerPID: pid_t,
        bounds: CGRect,
        title: String?,
        isOnScreen: Bool
    ) {
        self.tag = tag
        self.windowID = syntheticWindowID
        self.ownerPID = ownerPID
        self.sourcePID = ownerPID
        self.bounds = bounds
        self.title = title
        self.isOnScreen = isOnScreen
    }
}
