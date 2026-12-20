//
//  MenuBarItemManager.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Cocoa
import Observation
import os
import OSLog

/// Manager for menu bar items.
@MainActor
@Observable
final class MenuBarItemManager {
    /// The current cache of menu bar items.
    private(set) var itemCache = ItemCache(displayID: nil)

    /// Logger for the menu bar item manager.
    @ObservationIgnored private nonisolated let logger = Logger.menuBarItemManager

    /// Reads, moves and clicks the items the way the running macOS needs.
    @ObservationIgnored let backend: any MenuBarBackend = MenuBarBackends.current

    /// Actor for managing menu bar item cache operations.
    @ObservationIgnored private let cacheActor = CacheActor()

    /// Contexts for temporarily shown menu bar items.
    @ObservationIgnored private var temporarilyShownItemContexts = [TemporarilyShownItemContext]()

    /// A timer for rehiding temporarily shown menu bar items.
    @ObservationIgnored private var rehideTimer: Timer?

    /// Whether the "Hide opened items again after" delay runs: it starts when no shown
    /// item's menu is open any more.
    @ObservationIgnored private var isRehideDelayRunning = false

    /// Pauses automatic moves after repeated failures or a repeatedly moved item.
    @ObservationIgnored private var moveBackoff = MoveBackoff()

    /// The end of the pause of automatic moves that was last logged, so it is logged once.
    @ObservationIgnored private var loggedPauseEnd: ContinuousClock.Instant?

    /// Whether the last read had a divider right of the Clock (`DividerPlausibility`), so the
    /// notice is logged once per such stretch and not for every read.
    @ObservationIgnored private var loggedImplausibleDividers = false

    /// Whether the item cache comes from a read with a divider right of the Clock: it was empty,
    /// or had stood for the bar too long, so it was filled for the UI, but its sections are not
    /// believed (no snapshot, no rule decision).
    @ObservationIgnored private(set) var isCacheFromImplausibleRead = false

    /// Whether a restore was skipped, or a profile applied, on a read with a divider right of the
    /// Clock: the next plausible read runs one restore (`retryAfterBadRead`) and clears it.
    @ObservationIgnored var restoreSkippedForBadRead = false

    /// When the current stretch of reads with a divider right of the Clock began, `nil` after a
    /// plausible read.
    @ObservationIgnored private var implausibleReadsSince: ContinuousClock.Instant?

    /// Whether temporarily shown items wait to be rehidden until automatic moves may run
    /// again (on the next settle or user move) instead of retrying every 3 seconds.
    @ObservationIgnored private var isRehideWaitingForMoves = false

    /// The namespaces whose item titles change beyond their numbers (`ItemIdentity`).
    @ObservationIgnored private(set) var titleChangingOwners = ItemIdentity.knownTitleChangingOwners

    /// The bar as last read, for learning which apps change their item titles.
    @ObservationIgnored private var previousIdentityItems: [ItemIdentity.Item]?

    /// How often the bar was read, so a caller can tell whether a call to
    /// ``cacheItemsRegardless(_:)`` read it or skipped the read.
    @ObservationIgnored private var itemReadCount = 0

    /// The identity key of each cached item, by window.
    @ObservationIgnored private var identityKeysByWindow = [CGWindowID: String]()

    /// The identity keys of the previous plausible read, to tell which items came back. `nil`
    /// until the first read after launch, which only records the set.
    @ObservationIgnored private var previousIdentityKeys: Set<String>?

    /// The known items that came back since the last reconciliation handled them (Focus, Sound,
    /// an app that was quit and opened again): the next reconciliation of any trigger restores
    /// their saved section and place (see `SectionRestore.swift`).
    @ObservationIgnored var pendingReappearedKeys = Set<String>()

    /// Whether the sections are saved after the next item cache, because the user arranged
    /// items (see `SectionRestore.swift`).
    @ObservationIgnored var needsSectionSave = false

    /// When the user last arranged items where items cannot be moved, so the order is saved after
    /// a read that comes at least `ItemOrder.requestedSaveDelay` later (see `saveSectionsSoon()`
    /// in `SectionRestore.swift`). `nil` while nothing is requested.
    @ObservationIgnored var orderSaveRequestedAt: ContinuousClock.Instant?

    /// Whether the order of the items is saved after a later read.
    var needsOrderSave: Bool {
        orderSaveRequestedAt != nil
    }

    /// Whether the sections are being reconciled.
    @ObservationIgnored var isReconcilingSections = false

    /// Whether a repair after a move that pushed other items is scheduled or running (see
    /// `scheduleMoveRepair()` in `SectionRestore.swift`).
    @ObservationIgnored var isMoveRepairScheduled = false

    /// A reconciliation asked for while one was running; it runs once that one ends.
    @ObservationIgnored var pendingReconciliation: (wanted: [String: MenuBarSection.Name]?, trigger: SectionRestoreTrigger)?

    /// The restore after an application launched, with its one re-check.
    @ObservationIgnored var applicationLaunchRestoreTask: Task<Void, Never>?

    /// The cache that records the sections the user just arranged.
    @ObservationIgnored var sectionSaveTask: Task<Void, Never>?

    /// Tasks that observe the events that may change the item list.
    @ObservationIgnored private var observerTasks = [Task<Void, Never>]()

    /// Observes the running applications.
    @ObservationIgnored private var runningApplicationsObservation: NSKeyValueObservation?

    /// Observes whether the Settings window shows the Layout pane.
    @ObservationIgnored private var settingsPaneObserver: ObservationLoop?

    /// Reads the item list again 1 s after the last event that may have changed it.
    @ObservationIgnored private let itemListDebouncer = Debouncer(delay: .seconds(1))

    /// When the events that may have changed the item list force a read.
    @ObservationIgnored private var itemChangeCadence = ItemChangeCadence()

    /// How many times a read found the holzBar icon left of the hidden divider and moved it
    /// back (``ControlItemOrder``). For diagnostics.
    @ObservationIgnored private(set) var iconPutBack = 0

    /// How many reads of the item list the events forced. For diagnostics.
    var forcedItemReads: Int {
        itemChangeCadence.forcedReads
    }

    /// How many bursts of events had a forced read held back because their app forced one
    /// lately. For diagnostics.
    var heldBackItemReads: Int {
        itemChangeCadence.heldBack
    }

    /// Reads the item list again 1.5 s after the last application activation, where the
    /// backend asks for it.
    @ObservationIgnored private let activationDebouncer = Debouncer(delay: .milliseconds(1500))

    /// The processes of the applications activated since the debounced read, which it asks
    /// alone when the switches cannot have changed the whole bar.
    @ObservationIgnored private var activatedApps = ActivatedApps()

    /// The shared app state.
    @ObservationIgnored private(set) weak var appState: AppState?

    /// Records the events that arrive while the first read and the restore of the launch run.
    @ObservationIgnored private var launchGate = LaunchReadGate()

    /// The first read of the launch, which every other read follows instead of replacing it.
    @ObservationIgnored private let firstRead = LeadingRun()

    /// The callers that wait for the launch work, in the order they came.
    @ObservationIgnored private var launchWaiters = [CheckedContinuation<Void, Never>]()

    /// The callers that wait for the reconciliations to end (see `SectionRestore.swift`).
    @ObservationIgnored var reconciliationWaiters = [CheckedContinuation<Void, Never>]()

    /// Whether the first read and the restore of the launch ended. Observed, so what is decided
    /// from it is decided again then.
    private(set) var isLaunchWorkDone = false

    /// Takes the app state and registers the observers, before the first read: what they see
    /// while ``performLaunchRead()`` runs is recorded and read once afterwards.
    func prepare(with appState: AppState) {
        self.appState = appState
        titleChangingOwners = ItemIdentity.titleChangingOwners(
            learned: Set(Defaults.array(forKey: .titleChangingItemOwners) as? [String] ?? [])
        )
        configureObservers(with: appState)
    }

    /// Reads the items for the first time and restores their sections, then runs the one
    /// follow-up that the events recorded meanwhile ask for.
    func performLaunchRead() async {
        let firstReadSignpost = Signposts.begin("setup.firstRead")
        await firstRead.run {
            await self.replaceRunningRead()
        }
        Signposts.end(firstReadSignpost)
        let restoreSignpost = Signposts.begin("setup.restore")
        await reconcileSections(trigger: .launch)
        // The first read asks for a reconciliation of its own, behind which the restore of the
        // launch then waits: the launch work ends only once its moves ended too.
        await waitUntilReconciliationEnds()
        Signposts.end(restoreSignpost)
        finishLaunchWork()
    }

    /// Returns once the first read and the restore of the launch ended, at once afterwards.
    func waitUntilLaunchWorkEnds() async {
        guard !isLaunchWorkDone else {
            return
        }
        await withCheckedContinuation { continuation in
            launchWaiters.append(continuation)
        }
    }

    /// Returns once no reconciliation runs, at once when none does.
    private func waitUntilReconciliationEnds() async {
        guard isReconcilingSections else {
            return
        }
        await withCheckedContinuation { continuation in
            reconciliationWaiters.append(continuation)
        }
    }

    /// Ends the launch work: resumes who waited for it and runs the follow-up.
    private func finishLaunchWork() {
        let followUp = launchGate.finishLaunch()
        isLaunchWorkDone = true
        let waiters = launchWaiters
        launchWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
        Signposts.event("launch.followUpRead", followUp.readsItems ? 1 : 0)
        if followUp.readsItems {
            Task {
                // Layout lists every item, so every process is asked when it was shown.
                let context: ItemReadContext = followUp.asksEveryone ? .everyone : .standard
                await ItemReadContext.$current.withValue(context) {
                    _ = await cacheItemsRegardless()
                }
            }
        }
        if followUp.restoresLaunchedApps {
            applicationDidLaunch()
        }
    }

    /// Configures the internal observers for the manager.
    private func configureObservers(with appState: AppState) {
        // The item list is read again on events: an application launches or quits, the
        // active space or the screens change, or (on macOS 27) a process that owns items
        // creates or destroys an Accessibility element. A slow, tolerant fallback catches
        // an item that appears without any of these; it replaced a 5 s timer that read
        // the window list (on macOS 27, every process through Accessibility) at idle.
        // The events are debounced by 1 s, as the Combine pipeline was, but wait 5 s at
        // most, and an item owner that keeps changing its elements forces a read at most
        // every 30 s (ItemChangeCadence); the fallback reads at once, so events that never
        // pause cannot hold it up. A helper's launch or quit reads nothing (unless the one
        // that quit had an item), an app whose elements changed is asked alone first, and
        // everything else reads the whole bar.
        runningApplicationsObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.old, .new]) { [weak self] _, change in
            // Reads only properties of the changed applications, which NSRunningApplication
            // returns atomically, and keeps no reference to them.
            let source = Self.itemChangeSource(launchedOrQuit: (change.newValue ?? []) + (change.oldValue ?? []))
            let quit = Set((change.oldValue ?? []).map(\.processIdentifier))
            Task { @MainActor in
                // A launched application needs a moment to add its items.
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else {
                    return
                }
                let itemOwners = Set(self.itemCache.managedItems.map(\.ownerPID))
                self.itemListMayHaveChanged(source: source.counting(quit: quit, itemOwners: itemOwners))
            }
        }
        let notifications: [(NotificationCenter, Notification.Name)] = [
            (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification),
            (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
        ] + backend.itemChangeNotifications
        observerTasks = notifications.map { center, name in
            Task { [weak self] in
                for await notification in center.notifications(named: name) {
                    var pid: pid_t?
                    if name == .menuBarItemsMayHaveChanged27 {
                        pid = notification.userInfo?["pid"] as? pid_t
                        self?.logItemChangeNotification(pid: pid)
                    }
                    self?.itemListMayHaveChanged(source: pid.map(ItemChangeCadence.Source.app) ?? .system)
                }
            }
        }
        // The fallback asks nobody who has no item and cannot own one, except every 10th round,
        // and runs at utility priority (``ItemScanRoster``, ``ItemReadContext``).
        observerTasks.append(Task { [weak self] in
            var round = 0
            while true {
                do {
                    try await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
                } catch {
                    return
                }
                guard let self else {
                    return
                }
                if self.appState?.systemActivityMonitor.isPaused != true, self.launchGate.note(.items) {
                    round += 1
                    let context: ItemReadContext = ItemScanRoster.fallbackAsksEveryone(round: round)
                        ? .everyoneInBackground
                        : .background
                    await ItemReadContext.$current.withValue(context) {
                        await cacheItemsIfNeeded()
                    }
                }
            }
        })

        let navigationState = appState.navigationState
        // Whether the pane is on screen, not which one is chosen: closing the window keeps the
        // choice, so opening it again on Layout changes only the visibility.
        settingsPaneObserver = ObservationLoop.observe {
            navigationState.isSettingsPresented && navigationState.settingsNavigationIdentifier == .menuBarLayout
        } onChange: { [weak self] isLayoutShown in
            guard let self, isLayoutShown, launchGate.note(.layoutShown) else {
                return
            }
            Task {
                // Layout lists every item, so every process is asked.
                await ItemReadContext.$current.withValue(.everyone) {
                    _ = await self.cacheItemsRegardless()
                }
            }
        }

        if backend.canMoveItems {
            // An application that launches may put its items anywhere; they go back to their
            // sections (see `SectionRestore.swift`).
            observerTasks.append(Task { [weak self] in
                let center = NSWorkspace.shared.notificationCenter
                for await _ in center.notifications(named: NSWorkspace.didLaunchApplicationNotification) {
                    guard let self, launchGate.note(.applicationLaunch) else {
                        continue
                    }
                    applicationDidLaunch()
                }
            })
        }

        if backend.refreshesAfterApplicationActivation {
            // Accessibility reports frames only for the active menu bar, and a wide application
            // menu crowds the bar, so the items are read again soon after such a switch. Any
            // other switch can only have changed the activated apps' items (an app may add its
            // item as it comes to the front), so those apps are asked alone, and the bar is read
            // when their items differ (``ActivationReadCheck``).
            observerTasks.append(Task { [weak self] in
                let center = NSWorkspace.shared.notificationCenter
                for await notification in center.notifications(named: NSWorkspace.didActivateApplicationNotification) {
                    let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    self?.activatedApps.note(application?.processIdentifier)
                    // The menu bar takes about a second to move (measured).
                    self?.activationDebouncer.schedule { [weak self] in
                        guard let self else {
                            return
                        }
                        Task {
                            await self.readItemsAfterActivation()
                            // On another display the notch cover and the relayout for a roomier
                            // bar are worked out at once, not at the next concealment change.
                            if #available(macOS 27.0, *) {
                                self.appState?.concealer27.activeMenuBarMayHaveMoved()
                            }
                        }
                    }
                }
            })
        }
    }

    /// Reads the item list again once the events that may have changed it pause for 1 s,
    /// or 5 s after the first of them while they keep coming; an item owner whose elements
    /// change every moment (on macOS 27) forces such a read at most every 30 s
    /// (``ItemChangeCadence``). The launch or quit of a process that cannot own an item reads
    /// nothing, unless it had one on the bar and quit. Apps whose elements changed are asked alone first; any other event reads the
    /// whole bar.
    ///
    /// Nothing is read while the screen is locked, the Mac sleeps or the session is away;
    /// the list is read once the bar has settled afterwards.
    ///
    /// - Parameter source: The item owner whose elements changed, or the kind of other event.
    private func itemListMayHaveChanged(source: ItemChangeCadence.Source) {
        if appState?.systemActivityMonitor.isPaused == true {
            return
        }
        // A helper's event reads nothing (the cadence ignores it), so it asks for no follow-up.
        guard source == .helper || launchGate.note(.items) else {
            return
        }
        switch itemChangeCadence.noteEvent(source, at: ProcessInfo.processInfo.systemUptime) {
        case .ignore:
            break
        case .readNow(let scope):
            itemListDebouncer.cancel()
            Task {
                await readItemList(for: scope)
            }
        case .waitForQuiet:
            itemListDebouncer.schedule { [weak self] in
                guard let self else {
                    return
                }
                let scope = itemChangeCadence.didRead()
                Task {
                    await self.readItemList(for: scope)
                }
            }
        }
    }

    /// Reads the items again after applications became active, as far as the switches can have
    /// changed them: the whole bar when the backend says so or an activated app is unknown,
    /// otherwise only when the items of one of them differ from the last full read.
    private func readItemsAfterActivation() async {
        // Taken before the first wait: a later activation belongs to the next read.
        let pids = activatedApps.take()
        guard launchGate.note(.items) else {
            return
        }
        if
            let appState,
            !backend.needsReadAfterActivation(appState: appState),
            let pids,
            await !backend.ownersChanged(pids)
        {
            backend.itemListRefreshSkipped()
        } else {
            await cacheItemsIfNeeded()
        }
    }

    /// Reads the item list again as far as the events behind the read call for. Apps whose
    /// elements changed are asked alone, and the bar is read only when their items differ
    /// from the last full read. Nobody waits for such a read, so it runs at utility priority.
    private func readItemList(for scope: ItemChangeCadence.Scope) async {
        await ItemReadContext.$current.withValue(.background) {
            switch scope {
            case .owners(let pids):
                if await backend.ownersChanged(pids) {
                    await cacheItemsIfNeeded()
                } else {
                    // Failed observer registrations are retried as after an unchanged full read.
                    backend.itemListRefreshSkipped()
                }
            case .everything:
                await cacheItemsIfNeeded()
            }
        }
    }

    /// What a launch or quit of the given processes is to the item list's cadence.
    ///
    /// On macOS 27 a process that cannot own an item itself (``AgentLaunches27/mayOwnItem(bundlePath:policy:)``:
    /// a browser's or an Electron app's renderer and service helpers, which come and go with its
    /// tabs and windows) is a helper: its launch or quit reads nothing. Every other launch or
    /// quit, a process without a bundle included, and every change before macOS 27, where a
    /// read costs little, keeps the 5 s rule.
    nonisolated private static func itemChangeSource(launchedOrQuit applications: [NSRunningApplication]) -> ItemChangeCadence.Source {
        guard #available(macOS 27.0, *), !applications.isEmpty else {
            return .system
        }
        let mayChangeItems = applications.contains { application in
            guard let bundleURL = application.bundleURL else {
                return true
            }
            return AgentLaunches27.mayOwnItem(
                bundlePath: bundleURL.path(percentEncoded: false),
                policy: AgentLaunches27.Policy(application.activationPolicy)
            )
        }
        return mayChangeItems ? .system : .helper
    }

    /// Logs that an Accessibility notification of an item owner asks for a refresh.
    private func logItemChangeNotification(pid: pid_t?) {
        guard let pid else {
            return
        }
        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "unknown"
        logger.debug("Item owner \(bundleID, privacy: .private(mask: .hash)) changed its elements, refreshing the item list")
    }

    /// Returns a Boolean value that indicates whether the most recent
    /// menu bar item move operation occurred within the given duration.
    func lastMoveOperationOccurred(within duration: Duration) -> Bool {
        guard let timestamp = backend.lastMoveOperationTimestamp else {
            return false
        }
        return timestamp.duration(to: .now) <= duration
    }
}

// MARK: - Item Cache

extension MenuBarItemManager {
    /// An actor that manages menu bar item cache operations.
    private final actor CacheActor {
        /// Stored task for the current cache operation.
        private var cacheTask: Task<Void, Never>?

        /// A list of the menu bar item window identifiers at the time
        /// of the previous cache.
        private(set) var cachedItemWindowIDs = [CGWindowID]()

        /// Runs the given async closure as a task and waits for it to
        /// complete before returning.
        ///
        /// If a task from a previous call to this method is currently
        /// running, that task is cancelled and replaced.
        func runCacheTask(_ operation: @escaping @MainActor @Sendable () async -> Void) async {
            cacheTask.take()?.cancel()
            let task = Task(operation: operation)
            cacheTask = task
            await task.value
        }

        /// Updates the list of cached menu bar item window identifiers.
        func updateCachedItemWindowIDs(_ itemWindowIDs: [CGWindowID]) {
            cachedItemWindowIDs = itemWindowIDs
        }

        /// Clears the list of cached menu bar item window identifiers.
        func clearCachedItemWindowIDs() {
            cachedItemWindowIDs.removeAll()
        }
    }

    /// Cache for menu bar items.
    struct ItemCache: Hashable {
        /// Storage for cached menu bar items, keyed by section.
        private var storage = [MenuBarSection.Name: [MenuBarItem]]()

        /// The identifier of the display with the active menu bar at
        /// the time this cache was created.
        let displayID: CGDirectDisplayID?

        /// The cached menu bar items as an array.
        var managedItems: [MenuBarItem] {
            MenuBarSection.Name.allCases.reduce(into: []) { result, section in
                guard let items = storage[section] else {
                    return
                }
                result.append(contentsOf: items)
            }
        }

        /// Creates a cache with the given display identifier.
        init(displayID: CGDirectDisplayID?) {
            self.displayID = displayID
        }

        /// Returns the address for the menu bar item with the given tag,
        /// if it exists in the cache.
        func address(for tag: MenuBarItemTag) -> (section: MenuBarSection.Name, index: Int)? {
            for (section, items) in storage {
                guard let index = items.firstIndex(matching: tag) else {
                    continue
                }
                return (section, index)
            }
            return nil
        }

        /// Inserts the given menu bar item into the cache at the specified
        /// destination, or at the edge of `fallbackSection` next to holzBar's divider when
        /// the destination's target item is gone.
        mutating func insert(_ item: MenuBarItem, at destination: MoveDestination, orIn fallbackSection: MenuBarSection.Name) {
            let targetTag = destination.targetItem.tag

            if targetTag == .hiddenControlItem {
                switch destination {
                case .leftOfItem:
                    self[.hidden].append(item)
                case .rightOfItem:
                    self[.visible].insert(item, at: 0)
                }
                return
            }

            if targetTag == .alwaysHiddenControlItem {
                switch destination {
                case .leftOfItem:
                    self[.alwaysHidden].append(item)
                case .rightOfItem:
                    self[.hidden].insert(item, at: 0)
                }
                return
            }

            guard case (let section, var index)? = address(for: targetTag) else {
                if fallbackSection == .visible {
                    self[.visible].insert(item, at: 0)
                } else {
                    self[fallbackSection].append(item)
                }
                return
            }

            if case .rightOfItem = destination {
                let range = self[section].startIndex...self[section].endIndex
                index = (index + 1).clamped(to: range)
            }

            self[section].insert(item, at: index)
        }

        /// Accesses the items in the given section.
        subscript(section: MenuBarSection.Name) -> [MenuBarItem] {
            get { storage[section, default: []] }
            set { storage[section] = newValue }
        }
    }

    /// A pair of control items, taken from a list of menu bar items
    /// during a menu bar item cache operation.
    struct ControlItemPair {
        let hidden: MenuBarItem
        let alwaysHidden: MenuBarItem?

        init?(items: inout [MenuBarItem]) {
            guard let hidden = items.removeFirst(matching: .hiddenControlItem) else {
                return nil
            }
            self.hidden = hidden
            self.alwaysHidden = items.removeFirst(matching: .alwaysHiddenControlItem)
        }
    }

    /// Context maintained during a menu bar item cache operation.
    private struct CacheContext {
        let controlItems: ControlItemPair

        var cache: ItemCache
        var temporarilyShownItems = [(MenuBarItem, MoveDestination, MenuBarSection.Name)]()
        var shouldClearCachedItemWindowIDs = false

        private(set) lazy var hiddenControlItemBounds = bestBounds(for: controlItems.hidden)
        private(set) lazy var alwaysHiddenControlItemBounds = controlItems.alwaysHidden.map { bestBounds(for: $0) }

        init(controlItems: ControlItemPair, displayID: CGDirectDisplayID?) {
            self.controlItems = controlItems
            self.cache = ItemCache(displayID: displayID)
        }

        func bestBounds(for item: MenuBarItem) -> CGRect {
            Bridging.getWindowBounds(for: item.windowID) ?? item.bounds
        }

        func isValidForCaching(_ item: MenuBarItem) -> Bool {
            if !item.canBeHidden {
                return false
            }
            if item.isSystemClone {
                return false
            }
            if item.isControlItem, item.tag != .visibleControlItem {
                return false
            }
            return true
        }

        mutating func findSection(for item: MenuBarItem) -> MenuBarSection.Name? {
            lazy var itemBounds = bestBounds(for: item)
            return MenuBarSection.Name.allCases.first { section in
                switch section {
                case .visible:
                    return itemBounds.minX >= hiddenControlItemBounds.maxX
                case .hidden:
                    if let alwaysHiddenControlItemBounds {
                        return itemBounds.maxX <= hiddenControlItemBounds.minX &&
                        itemBounds.minX >= alwaysHiddenControlItemBounds.maxX
                    } else {
                        return itemBounds.maxX <= hiddenControlItemBounds.minX
                    }
                case .alwaysHidden:
                    if let alwaysHiddenControlItemBounds {
                        return itemBounds.maxX <= alwaysHiddenControlItemBounds.minX
                    } else {
                        return false
                    }
                }
            }
        }
    }

    /// Caches the given menu bar items, without ensuring that the provided
    /// control items are correctly ordered.
    private func uncheckedCacheItems(
        items: [MenuBarItem],
        controlItems: ControlItemPair,
        displayID: CGDirectDisplayID?
    ) async {
        var context = CacheContext(controlItems: controlItems, displayID: displayID)

        for item in items where context.isValidForCaching(item) {
            if item.sourcePID == nil {
                // On macOS 26 no app claimed the window (yet). The backend tells whether a
                // read could still find its app (`hasPendingItemLookups`): reading the bar
                // again for a window that no app claims repeated the whole lookup every minute.
                logger.debug("Missing sourcePID for \(item.logString, privacy: .private(mask: .hash))")
            }

            if let temp = temporarilyShownItemContexts.first(where: { $0.matches(item) }) {
                // Cache temporarily shown items as if they were in their original locations.
                // Keep track of them separately and use their return destinations to insert
                // them into the cache once all other items have been handled.
                context.temporarilyShownItems.append((item, temp.returnDestination, temp.returnSection))
                continue
            }

            if let section = context.findSection(for: item) {
                context.cache[section].append(item)
                continue
            }

            logger.warning("Couldn't find section for caching \(item.logString, privacy: .private(mask: .hash))")
            context.shouldClearCachedItemWindowIDs = true
        }

        for (item, destination, section) in context.temporarilyShownItems {
            context.cache.insert(item, at: destination, orIn: section)
        }

        if context.shouldClearCachedItemWindowIDs {
            logger.info("Clearing cached menu bar item windowIDs")
            await cacheActor.clearCachedItemWindowIDs() // Ensure next cache isn't skipped.
        }

        // A newer cache replaced this one; its items are the current ones.
        guard !Task.isCancelled else {
            return
        }

        guard itemCache != context.cache else {
            logger.debug("Not updating menu bar item cache, as items haven't changed")
            return
        }

        itemCache = context.cache
        logger.debug("Updated menu bar item cache")
    }

    /// Whether a read of the bar can be believed: neither divider ends right of the Clock
    /// (`DividerPlausibility`). A read without a Clock in `items` counts as plausible. `items` is
    /// the list without the control items, as left by `ControlItemPair.init(items:)`.
    func dividersArePlausible(items: [MenuBarItem], controlItems: ControlItemPair) -> Bool {
        func span(of item: MenuBarItem) -> DividerPlausibility.Span {
            let bounds = Bridging.getWindowBounds(for: item.windowID) ?? item.bounds
            return DividerPlausibility.Span(minX: bounds.minX, maxX: bounds.maxX)
        }
        return DividerPlausibility.isPlausible(
            hidden: span(of: controlItems.hidden),
            alwaysHidden: controlItems.alwaysHidden.map { span(of: $0) },
            clock: items.first(matching: .clock).map { span(of: $0) }
        )
    }

    /// Caches the current menu bar items, regardless of whether the
    /// items have changed since the previous cache.
    ///
    /// Before caching, this method ensures that the control items for
    /// the hidden and always-hidden sections are correctly ordered,
    /// arranging them into valid positions if needed.
    ///
    /// A read asked for while the first read of the launch runs follows it.
    ///
    /// - Returns: Whether the bar was read. It is not while the Mac is not in use or within a
    ///   second of a move, when a newer read replaced this one, or when a divider read right of
    ///   the Clock (`DividerPlausibility`); the cache is then as old as before the call, or comes
    ///   from that bad read for the UI only (``isCacheFromImplausibleRead``).
    @discardableResult
    func cacheItemsRegardless(_ currentItemWindowIDs: [CGWindowID]? = nil) async -> Bool {
        await firstRead.wait()
        return await replaceRunningRead(currentItemWindowIDs)
    }

    /// The read behind ``cacheItemsRegardless(_:)``: it cancels the one that runs.
    @discardableResult
    private func replaceRunningRead(_ currentItemWindowIDs: [CGWindowID]? = nil) async -> Bool {
        let readsBefore = itemReadCount
        await cacheActor.runCacheTask { [weak self] in
            guard let self else {
                return
            }

            guard appState?.systemActivityMonitor.isPaused != true else {
                logger.debug("Skipping menu bar item cache while the Mac is not in use")
                return
            }

            guard !lastMoveOperationOccurred(within: .seconds(1)) else {
                logger.debug("Skipping menu bar item cache due to recent item movement")
                return
            }

            let displayID = Bridging.getActiveMenuBarDisplayID()
            var items = await MenuBarItem.getMenuBarItems(option: .activeSpace)

            // A newer cache replaced this one while it waited (`runCacheTask`); a stale
            // read must not overwrite its result, so every wait is followed by a check.
            guard !Task.isCancelled else {
                return
            }
            itemReadCount += 1

            let itemWindowIDs = currentItemWindowIDs ?? items.reversed().map { $0.windowID }
            await cacheActor.updateCachedItemWindowIDs(itemWindowIDs)

            // From here a replaced cache clears the window list it recorded: the newer one
            // may have stopped before caching (a recent move, the Mac not in use), and the
            // next check must not skip the list this one never cached.
            guard !Task.isCancelled else {
                await cacheActor.clearCachedItemWindowIDs()
                return
            }

            // What reacts to the new cache, the concealer's follow-up reads among it, inherits
            // task-local values, so it must not take the priority of the read that led here.
            let isCachedFromLayout = ItemReadContext.$current.withValue(.standard) {
                cacheFromSavedLayout(items: items, displayID: displayID)
            }
            if isCachedFromLayout {
                // Where holzBar cannot move items the cache is built from the saved layout and the
                // read ends here, so the order the user arranged is saved here, from a settled bar
                // only. A request that is held back stays pending for the next read.
                if !Task.isCancelled,
                   allowsAutomaticLayoutWork,
                   ItemOrder.shouldSaveRequestedOrder(
                       sinceRequest: orderSaveRequestedAt.map { ContinuousClock.now - $0 },
                       isSettled: appState?.systemActivityMonitor.isSettled ?? true,
                       isDragging: appState?.isDraggingMenuBarItem ?? false
                   ) {
                    orderSaveRequestedAt = nil
                    saveOrderOnly()
                }
                // The restore of the saved order looks at the bar after the order is saved, so
                // an arrangement of the user is the saved order before it is compared.
                if #available(macOS 27.0, *), !Task.isCancelled {
                    appState?.existingOrderRestore27?.barWasRead(items: items)
                }
                return
            }

            // Not managed: no divider is in the bar, so the items are cached as they are and
            // nothing is moved, learned or saved from the read.
            guard allowsAutomaticLayoutWork else {
                cacheUnmanagedItems(items: items, displayID: displayID)
                await cacheActor.clearCachedItemWindowIDs()
                return
            }

            guard let controlItems = ControlItemPair(items: &items) else {
                // ???: Is clearing the cache the best thing to do here?
                logger.error(
                    """
                    Missing control item for hidden section, clearing menu bar item cache \
                    (\(items.count, privacy: .public) items: \
                    \(items.prefix(12).map(\.tag.description).joined(separator: ", "), privacy: .private(mask: .hash)))
                    """
                )
                itemCache = ItemCache(displayID: nil)
                // The window list may have been read while Control Center was still updating
                // the dividers' windows (macOS 26), so the next read of an unchanged list must
                // not be skipped. It comes with the next event, timer or Shelf, not from here.
                await cacheActor.clearCachedItemWindowIDs()
                return
            }

            // A divider read right of the Clock is a bad read (macOS 14 to 26, right after a display
            // change, wake or unlock). Nothing is moved, learned or saved from it, and the cache
            // keeps the previous read, which snapshots and profiles take their sections from. Only
            // an empty cache (the first read), or one that stood for the bar for
            // `DividerPlausibility.staleCacheLimit`, is filled from it, for the UI, and marked so
            // that no snapshot is taken from it. Such a read does not count as a read of the bar.
            // The cleared window list makes the next event or the 60 s fallback read the bar again.
            if backend.canMoveItems {
                if dividersArePlausible(items: items, controlItems: controlItems) {
                    loggedImplausibleDividers = false
                    implausibleReadsSince = nil
                } else {
                    // Not a read of the bar for the callers (automation rules, the settle check):
                    // nothing may be decided on it.
                    itemReadCount -= 1
                    if !loggedImplausibleDividers {
                        loggedImplausibleDividers = true
                        logger.notice(
                            "A divider reads right of the Clock, so nothing is moved or saved until the next read"
                        )
                    }
                    let now = ContinuousClock.now
                    let since = implausibleReadsSince ?? now
                    implausibleReadsSince = since
                    if DividerPlausibility.cachesBadRead(
                        cacheIsEmpty: itemCache.managedItems.isEmpty,
                        cacheIsFromBadRead: isCacheFromImplausibleRead,
                        badReadsFor: since.duration(to: now)
                    ) {
                        await uncheckedCacheItems(items: items, controlItems: controlItems, displayID: displayID)
                        isCacheFromImplausibleRead = true
                    }
                    await cacheActor.clearCachedItemWindowIDs()
                    return
                }
            }

            // Where items cannot be moved, the dividers stay where macOS placed them.
            if backend.canMoveItems {
                await enforceControlItemOrder(
                    controlItems: controlItems,
                    icon: items.first { $0.tag == .visibleControlItem }
                )
                guard !Task.isCancelled else {
                    await cacheActor.clearCachedItemWindowIDs()
                    return
                }
                // Forget the UUIDs of item windows that are gone (on every space).
                pruneUUIDCache(keeping: Bridging.getMenuBarWindowList(option: .itemsOnly))
                updateIdentities(with: items)
            }
            await uncheckedCacheItems(items: items, controlItems: controlItems, displayID: displayID)
            isCacheFromImplausibleRead = false

            guard !Task.isCancelled else {
                await cacheActor.clearCachedItemWindowIDs()
                return
            }

            if backend.canMoveItems {
                // The sections the user arranged, or of the first run, are recorded, only from a
                // settled bar: while the Mac rests or the bar rearranges after a wake or a display
                // change, the order is not the user's (never persist the order of an unsettled
                // bar). A save asked for meanwhile stays pending for the read of the settle.
                if appState?.systemActivityMonitor.isSettled ?? true,
                   needsSectionSave || Defaults.dictionary(forKey: .itemSections) == nil {
                    needsSectionSave = false
                    saveSections()
                }
                // A restore that a bad read skipped runs once on this plausible read; otherwise
                // only new and reappeared items are placed.
                let trigger: SectionRestoreTrigger = restoreSkippedForBadRead ? .retryAfterBadRead : .itemListChange
                restoreSkippedForBadRead = false
                // Moving runs outside the cache task, which it would otherwise hold up.
                Task {
                    await self.reconcileSections(trigger: trigger, items: items, controlItems: controlItems)
                }
            }
        }
        return itemReadCount != readsBefore
    }

    /// Whether holzBar may move an item by itself or write a section, order or layout now: not
    /// while the menu bar is not managed (`ManagerSwitch`).
    var allowsAutomaticLayoutWork: Bool {
        ManagerSwitch.allowsAutomaticLayoutWork(isOn: appState?.settings.general.managesMenuBar ?? true)
    }

    /// Caches the items of a bar that holzBar does not manage: there are no dividers, so every
    /// item the user could arrange is where it sits, in the visible section.
    private func cacheUnmanagedItems(items: [MenuBarItem], displayID: CGDirectDisplayID?) {
        var cache = ItemCache(displayID: displayID)
        for item in items
        where item.canBeHidden && !item.isSystemClone && (!item.isControlItem || item.tag == .visibleControlItem) {
            cache[.visible].append(item)
        }
        guard itemCache != cache else {
            return
        }
        itemCache = cache
        logger.debug("Updated menu bar item cache without dividers")
    }

    /// Builds the cache from the saved layout where the backend does that (macOS 27), and
    /// returns whether it did.
    private func cacheFromSavedLayout(items: [MenuBarItem], displayID: CGDirectDisplayID?) -> Bool {
        guard let appState, let cache = backend.cacheFromLayout(items: items, displayID: displayID, appState: appState) else {
            return false
        }
        // On macOS 27 the saved layout, not the order on the bar, places items in sections
        // (see `AccessibilityBackend27`). The items are keyed together, so several
        // items of one app keep apart (`ItemIdentity`); titles are not learned here.
        identityKeysByWindow = identityKeys(for: items)
        if itemCache != cache {
            itemCache = cache
            logger.info(
                """
                macOS 27 cache: \
                visible=\(cache[.visible].map(\.tag.namespace.description).joined(separator: ","), privacy: .private(mask: .hash)) \
                hidden=\(cache[.hidden].map(\.tag.namespace.description).joined(separator: ","), privacy: .private(mask: .hash)) \
                alwaysHidden=\(cache[.alwaysHidden].map(\.tag.namespace.description).joined(separator: ","), privacy: .private(mask: .hash))
                """
            )
        }
        return true
    }

    /// Caches the current menu bar items, if the items have changed
    /// since the previous cache.
    ///
    /// Before caching, this method ensures that the control items for
    /// the hidden and always-hidden sections are correctly ordered,
    /// arranging them into valid positions if needed.
    func cacheItemsIfNeeded() async {
        // Compared with what the first read of the launch recorded, not with nothing.
        await firstRead.wait()
        let signature = await backend.itemListSignature()
        if await cacheActor.cachedItemWindowIDs != signature {
            // The signature read has asked everyone this context asks. The read that fills the
            // cache takes its result, instead of asking everyone a second time.
            await ItemReadContext.$current.withValue(ItemReadContext.current.following) {
                _ = await cacheItemsRegardless(signature)
            }
        } else if await backend.hasPendingItemLookups(in: signature) {
            logger.debug("Reading the unchanged menu bar items again for pending lookups")
            await cacheItemsRegardless(signature)
        } else {
            backend.itemListRefreshSkipped()
        }
    }
}

// MARK: - Event Helpers

extension MenuBarItemManager {
    /// An error that can occur during menu bar item event operations.
    nonisolated enum EventError: CustomStringConvertible, LocalizedError {
        /// A generic indication of a failure.
        case cannotComplete
        /// An event source cannot be created or is otherwise invalid.
        case invalidEventSource
        /// The location of the mouse cannot be found.
        case missingMouseLocation
        /// A failure during the creation of an event.
        case eventCreationFailure(MenuBarItem)
        /// A timeout during an event operation.
        case eventOperationTimeout(MenuBarItem)
        /// A menu bar item is not movable.
        case itemNotMovable(MenuBarItem)
        /// A menu bar item cannot get past an item that cannot be moved.
        case itemBlockedByFixedItem(MenuBarItem)
        /// A timeout waiting for a menu bar item to respond to an event.
        case itemResponseTimeout(MenuBarItem)
        /// A menu bar item's bounds cannot be found.
        case missingItemBounds(MenuBarItem)
        /// Automatic moves are paused (see `MoveBackoff` and `SystemActivityMonitor`).
        case automaticMovesPaused
        /// The user kept holding a modifier key or a mouse button, or moving or scrolling,
        /// so the event operation gave up waiting for a pause in input.
        case userInputNotPaused

        var description: String {
            switch self {
            case .cannotComplete:
                "\(Self.self).cannotComplete"
            case .invalidEventSource:
                "\(Self.self).invalidEventSource"
            case .missingMouseLocation:
                "\(Self.self).missingMouseLocation"
            case .eventCreationFailure(let item):
                "\(Self.self).eventCreationFailure(item: \(item.tag))"
            case .eventOperationTimeout(let item):
                "\(Self.self).eventOperationTimeout(item: \(item.tag))"
            case .itemNotMovable(let item):
                "\(Self.self).itemNotMovable(item: \(item.tag))"
            case .itemBlockedByFixedItem(let item):
                "\(Self.self).itemBlockedByFixedItem(item: \(item.tag))"
            case .itemResponseTimeout(let item):
                "\(Self.self).itemResponseTimeout(item: \(item.tag))"
            case .missingItemBounds(let item):
                "\(Self.self).missingItemBounds(item: \(item.tag))"
            case .automaticMovesPaused:
                "\(Self.self).automaticMovesPaused"
            case .userInputNotPaused:
                "\(Self.self).userInputNotPaused"
            }
        }

        var errorDescription: String? {
            switch self {
            case .cannotComplete, .userInputNotPaused:
                String(localized: "Operation could not be completed")
            case .invalidEventSource:
                String(localized: "Invalid event source")
            case .missingMouseLocation:
                String(localized: "Missing mouse location")
            case .eventCreationFailure(let item):
                String(localized: "Could not create event for \u{201C}\(item.displayName)\u{201D}")
            case .eventOperationTimeout(let item):
                String(localized: "Event operation timed out for \u{201C}\(item.displayName)\u{201D}")
            case .itemNotMovable(let item):
                String(localized: "\u{201C}\(item.displayName)\u{201D} is not movable")
            case .itemBlockedByFixedItem(let item):
                String(localized: "\u{201C}\(item.displayName)\u{201D} can\u{2019}t be moved past a fixed item")
            case .itemResponseTimeout(let item):
                String(localized: "\u{201C}\(item.displayName)\u{201D} took too long to respond")
            case .missingItemBounds(let item):
                String(localized: "Missing bounds rectangle for \u{201C}\(item.displayName)\u{201D}")
            case .automaticMovesPaused:
                String(localized: "Automatic moves are paused")
            }
        }

        var recoverySuggestion: String? {
            switch self {
            case .itemNotMovable, .itemBlockedByFixedItem, .automaticMovesPaused, .userInputNotPaused:
                return nil
            default:
                return String(localized: "Please try again. If the error persists, please file a bug report.")
            }
        }
    }
}

// MARK: - Moving Items

extension MenuBarItemManager {
    /// Destinations for menu bar item move operations.
    nonisolated enum MoveDestination {
        /// The destination to the left of the given target item.
        case leftOfItem(MenuBarItem)
        /// The destination to the right of the given target item.
        case rightOfItem(MenuBarItem)

        /// The destination's target item.
        var targetItem: MenuBarItem {
            switch self {
            case .leftOfItem(let item), .rightOfItem(let item): item
            }
        }

        /// A string to use for logging purposes.
        var logString: String {
            switch self {
            case .leftOfItem(let item): "left of \(item.logString)"
            case .rightOfItem(let item): "right of \(item.logString)"
            }
        }
    }

    /// Who asked for a move.
    nonisolated enum MoveOrigin {
        /// The user, by dragging an item in the Layout pane or opening one from the Shelf,
        /// search or a group. Always allowed; it ends a pause of automatic moves.
        case user
        /// holzBar itself: placing new items, keeping Live Activities visible, rehiding,
        /// ordering the dividers or applying a profile. Paused by `MoveBackoff` and while
        /// the Mac is not in use.
        case automatic
    }

    /// Moves a menu bar item to the given destination.
    ///
    /// An automatic move throws ``EventError/automaticMovesPaused`` while automatic moves
    /// are paused: after repeated failures or a repeatedly moved item (`MoveBackoff`), and
    /// while the screen is locked, the Mac sleeps or the session is away.
    ///
    /// - Parameters:
    ///   - item: The menu bar item to move.
    ///   - destination: The destination to move the item to.
    ///   - origin: Who asked for the move.
    func move(item: MenuBarItem, to destination: MoveDestination, origin: MoveOrigin = .automatic) async throws {
        guard item.isMovable else {
            throw EventError.itemNotMovable(item)
        }
        guard let appState else {
            throw EventError.cannotComplete
        }
        switch origin {
        case .user:
            moveBackoff.recordUserMove()
            loggedPauseEnd = nil
            if #available(macOS 27.0, *) {
                appState.existingOrderRestore27?.noteUserArrangement()
            }
        case .automatic:
            try checkAutomaticMove(of: item, appState: appState)
        }
        let neighboursBefore = backend.canMoveItems ? neighbourSnapshot() : nil
        do {
            try await backend.move(item: item, to: destination, appState: appState)
        } catch EventError.userInputNotPaused {
            // The user was busy, the bar did not refuse the move: not a failure for the
            // back-off.
            throw EventError.userInputNotPaused
        } catch {
            // A cancelled task stops waiting and fails the move; the bar did not refuse it, so
            // it is not a failure for the back-off.
            if origin == .automatic, !Task.isCancelled, moveBackoff.recordFailure(at: .now) {
                logPausedMoves()
            }
            throw error
        }
        if let neighboursBefore {
            checkNeighbours(after: item, before: neighboursBefore, managed: managedWindowIDs(), origin: origin)
        }
        if origin == .user, isRehideWaitingForMoves {
            // The user's move ended the pause; the waiting items are rehidden after the
            // usual interval (not at once: this may be an item the user is opening).
            isRehideWaitingForMoves = false
            runRehideTimer()
        }
    }

    /// The windows of the items and dividers of the bar with their left edges, for the check
    /// that a move left the other items in their places. Windows without bounds are left out.
    private func neighbourSnapshot() -> [MoveNeighbourCheck.Entry] {
        Bridging.getMenuBarWindowList(option: [.activeSpace, .itemsOnly]).compactMap { windowID in
            Bridging.getWindowBounds(for: windowID).map {
                MoveNeighbourCheck.Entry(id: windowID, minX: Double($0.minX))
            }
        }
    }

    /// The windows the neighbour check protects: the cached items of the active menu bar (no
    /// system clones, no items that cannot be hidden) and holzBar's dividers. Any other window in
    /// the window list is ignored.
    private func managedWindowIDs() -> Set<UInt32> {
        var windowIDs = Set(itemCache.managedItems.map(\.windowID))
        for name in MenuBarSection.Name.allCases {
            if let number = appState?.menuBarManager.controlItem(withName: name)?.window?.windowNumber, number > 0 {
                windowIDs.insert(CGWindowID(number))
            }
        }
        return windowIDs
    }

    /// Compares the bar after a move with the one before it. When the move pushed other items out
    /// of their places, an automatic move outside a pass or in a restore schedules one repair
    /// (`MoveNeighbourCheck.schedulesRepair`); a move by the user, of a profile or the Layout pane
    /// (the user's arrangement is what gets saved) and of a repair is only logged. The pass is the
    /// one of the move's own task (``ReconciliationPass``), so a move of another task is never
    /// taken for one of a running pass. Only counts and the origin are logged, never item names.
    private func checkNeighbours(
        after item: MenuBarItem,
        before: [MoveNeighbourCheck.Entry],
        managed: Set<UInt32>,
        origin: MoveOrigin
    ) {
        let disturbed = MoveNeighbourCheck.disturbed(
            before: before,
            after: neighbourSnapshot(),
            moved: item.windowID,
            managed: managed
        )
        guard !disturbed.isEmpty else {
            return
        }
        let originName = origin == .user ? "user" : "automatic"
        logger.notice("A move disturbed \(disturbed.count, privacy: .public) other items (\(originName, privacy: .public) move)")
        if MoveNeighbourCheck.schedulesRepair(automatic: origin == .automatic, pass: ReconciliationPass.current) {
            scheduleMoveRepair()
        }
    }

    /// Throws when an automatic move of the given item may not run now, and counts it
    /// otherwise.
    private func checkAutomaticMove(of item: MenuBarItem, appState: AppState) throws {
        // Nothing moves by itself while the menu bar is not managed; the user's own moves do not
        // pass this check.
        guard allowsAutomaticLayoutWork else {
            throw EventError.automaticMovesPaused
        }
        guard !appState.systemActivityMonitor.isPaused else {
            throw EventError.automaticMovesPaused
        }
        let now = ContinuousClock.now
        guard moveBackoff.allowsAutomaticMove(at: now) else {
            logPausedMoves()
            throw EventError.automaticMovesPaused
        }
        if moveBackoff.recordAutomaticMove(identifier: item.tag.description, at: now) {
            logPausedMoves()
            throw EventError.automaticMovesPaused
        }
    }

    /// Logs the current pause of automatic moves, once per pause.
    private func logPausedMoves() {
        guard let pausedUntil = moveBackoff.pausedUntil, pausedUntil != loggedPauseEnd else {
            return
        }
        loggedPauseEnd = pausedUntil
        let seconds = Int(ContinuousClock.now.duration(to: pausedUntil).components.seconds)
        logger.warning("Automatic moves paused until \(seconds, privacy: .public) s from now")
    }

    /// Clicks a menu bar item with the given mouse button.
    ///
    /// - Parameters:
    ///   - item: The menu bar item to click.
    ///   - mouseButton: The mouse button to click the item with.
    func click(item: MenuBarItem, with mouseButton: CGMouseButton) async throws {
        guard let appState else {
            throw EventError.cannotComplete
        }
        try await backend.click(item: item, with: mouseButton, appState: appState)
    }
}

// MARK: - Temporarily Showing Items

extension MenuBarItemManager {
    /// Context for a temporarily shown menu bar item.
    private final class TemporarilyShownItemContext {
        /// The tag associated with the item.
        let tag: MenuBarItemTag

        /// The item's window.
        let windowID: CGWindowID

        /// The item's identity key (`ItemIdentity`).
        let identityKey: String

        /// The destination to return the item to, as it was when the item was shown.
        let returnDestination: MoveDestination

        /// The identity key of the destination's target item (`ItemIdentity`).
        let returnTargetIdentityKey: String

        /// The section the item was shown from, which it returns to when the destination's
        /// target item is gone.
        let returnSection: MenuBarSection.Name

        /// The window of the item's shown interface.
        var shownInterfaceWindow: WindowInfo?

        /// The number of attempts that have been made to rehide the item.
        var rehideAttempts = 0

        /// A Boolean value that indicates whether the menu bar item's
        /// interface is showing.
        ///
        /// Only a menu counts (`InterfaceWindowRule`): another window of the app, such as a
        /// small floating one, never kept the item from being hidden again (Thaw #1158).
        var isShowingInterface: Bool {
            guard
                let window = shownInterfaceWindow,
                let current = WindowInfo(windowID: window.windowID)
            else {
                // Window no longer exists, so assume closed.
                return false
            }
            // The window was recorded as a new window of the item's app after the click.
            return current.isOnScreen && InterfaceWindowRule.counts(
                layer: current.layer,
                isOwnersWindow: true,
                appearedAfterClick: true
            )
        }

        init(
            tag: MenuBarItemTag,
            windowID: CGWindowID,
            identityKey: String,
            returnDestination: MoveDestination,
            returnTargetIdentityKey: String,
            returnSection: MenuBarSection.Name
        ) {
            self.tag = tag
            self.windowID = windowID
            self.identityKey = identityKey
            self.returnDestination = returnDestination
            self.returnTargetIdentityKey = returnTargetIdentityKey
            self.returnSection = returnSection
        }

        /// Whether the context belongs to the given item: the same window, or the same tag.
        func matches(_ item: MenuBarItem) -> Bool {
            item.windowID == windowID || item.tag == tag
        }
    }

    /// Gets the destination to return the given item to after it is
    /// temporarily shown.
    private func getReturnDestination(for item: MenuBarItem, in items: [MenuBarItem]) -> MoveDestination? {
        // By window first: untitled items of one app share a tag.
        guard let index = items.firstIndex(where: { $0.windowID == item.windowID }) ?? items.firstIndex(matching: item.tag) else {
            return nil
        }
        if items.indices.contains(index + 1) {
            return .leftOfItem(items[index + 1])
        }
        if items.indices.contains(index - 1) {
            return .rightOfItem(items[index - 1])
        }
        return nil
    }

    /// Decides where a temporarily shown item goes back to, from a fresh read of the bar.
    ///
    /// While the item was shown, the bar may have changed: the stored neighbour's app may have
    /// made its status item again (a new window), the neighbour may be gone, or its tag may now
    /// match another item of the same app. So the neighbour is looked up again in `items`, by
    /// its window, else its tag, else its identity key. A match counts only if it is not the
    /// item itself and is either one of holzBar's dividers or in the section the item came
    /// from: a tag or key that several items of one app share must not send the item into
    /// another section. The item goes to the same side of the match as before. Without a match,
    /// it goes to the edge of its section next to the divider on the visible side.
    ///
    /// - Returns: The destination, or `nil` when holzBar's dividers are not in `items` (the
    ///   caller tries again with the next read).
    private func returnDestinationFromCurrentItems(
        for item: MenuBarItem,
        context: TemporarilyShownItemContext,
        in items: [MenuBarItem],
        keys: [CGWindowID: String]
    ) -> MoveDestination? {
        var others = items
        guard let controlItems = ControlItemPair(items: &others) else {
            return nil
        }
        let stored = context.returnDestination.targetItem
        func qualifies(_ candidate: MenuBarItem) -> Bool {
            candidate.windowID != item.windowID
                && (candidate.isControlItem || section(of: candidate, controlItems: controlItems) == context.returnSection)
        }
        let neighbour = items.first { $0.windowID == stored.windowID && qualifies($0) }
            ?? items.first { $0.tag == stored.tag && qualifies($0) }
            ?? items.first { keys[$0.windowID] == context.returnTargetIdentityKey && qualifies($0) }
        if let neighbour {
            switch context.returnDestination {
            case .leftOfItem: return .leftOfItem(neighbour)
            case .rightOfItem: return .rightOfItem(neighbour)
            }
        }
        // The visible side is to the right: the edge of each section borders the divider there.
        switch context.returnSection {
        case .visible:
            return .rightOfItem(controlItems.hidden)
        case .hidden:
            return .leftOfItem(controlItems.hidden)
        case .alwaysHidden:
            return .leftOfItem(controlItems.alwaysHidden ?? controlItems.hidden)
        }
    }

    /// Schedules a timer for the given interval that rehides the
    /// temporarily shown items when fired.
    private func runRehideTimer(for interval: TimeInterval? = nil) {
        guard let appState else {
            return
        }
        let interval = interval ?? appState.settings.advanced.tempShowInterval
        logger.debug("Running rehide timer for interval: \(interval, format: .fixed, privacy: .public)")
        rehideTimer?.invalidate()
        rehideTimer = .scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            logger.debug("Rehide timer fired")
            Task {
                await self.rehideTemporarilyShownItems()
            }
        }
    }

    /// Temporarily shows the given item.
    ///
    /// The item is cached and returned to its original location after the
    /// time interval specified by ``AdvancedSettings/tempShowInterval``.
    ///
    /// - Parameters:
    ///   - item: The item to temporarily show.
    ///   - mouseButton: The mouse button to click the item with.
    func temporarilyShow(item: MenuBarItem, clickingWith mouseButton: CGMouseButton) async {
        guard let appState else {
            logger.error("Missing AppState, so not showing \(item.logString, privacy: .private(mask: .hash))")
            return
        }
        guard let screen = NSScreen.screenWithActiveMenuBar else {
            logger.error("No active menu bar screen, so not showing \(item.logString, privacy: .private(mask: .hash))")
            return
        }

        guard let applicationMenuFrame = appState.applicationMenuFrames.frame(for: screen) else {
            logger.error("No application menu frame, so not showing \(item.logString, privacy: .private(mask: .hash))")
            return
        }

        var items = await MenuBarItem.getMenuBarItems(option: .activeSpace)

        guard let destination = getReturnDestination(for: item, in: items) else {
            logger.error("No return destination for \(item.logString, privacy: .private(mask: .hash))")
            return
        }
        // The section is read before the show move, from the item's own window: the cache
        // can already have it in the visible section, and untitled items of one app share
        // a tag.
        var dividers = items
        let returnSection = ControlItemPair(items: &dividers).map { section(of: item, controlItems: $0) } ?? .hidden

        // Remove all items up to and including the hidden control item.
        if let index = items.firstIndex(matching: .hiddenControlItem) {
            items.removeSubrange(...index)
        }

        let maxX: CGFloat = {
            var maxX = applicationMenuFrame.maxX
            if let frameOfNotch = screen.frameOfNotch {
                maxX = max(maxX, frameOfNotch.maxX + 30)
            }
            return maxX + item.bounds.width
        }()

        // Remove items until we have enough room to show this item.
        items.trimPrefix { item in
            if item.isOnScreen && item.canBeHidden {
                return item.bounds.minX <= maxX
            }
            return true
        }

        guard let targetItem = items.first else {
            logger.warning("Not enough room to show \(item.logString, privacy: .private(mask: .hash))")
            let alert = NSAlert()
            alert.messageText = String(localized: "Not enough room to show \u{201C}\(item.displayName)\u{201D}")
            await alert.present()
            return
        }

        appState.hidEventManager.stopAll()
        defer {
            appState.hidEventManager.startAll()
        }

        logger.debug("Temporarily showing \(item.logString, privacy: .private(mask: .hash))")

        do {
            try await move(item: item, to: .leftOfItem(targetItem), origin: .user)
        } catch {
            logger.error("Error showing item: \(error, privacy: .private)")
            return
        }

        let context = TemporarilyShownItemContext(
            tag: item.tag,
            windowID: item.windowID,
            identityKey: identityKey(for: item),
            returnDestination: destination,
            returnTargetIdentityKey: identityKey(for: destination.targetItem),
            returnSection: returnSection
        )
        temporarilyShownItemContexts.append(context)

        rehideTimer?.invalidate()
        isRehideDelayRunning = false
        defer {
            // The first check comes soon; the delay counts from when the menu closes.
            runRehideTimer(for: 1)
        }

        await MenuBarItemEventPoster.eventSleep(for: .milliseconds(100))
        let idsBeforeClick = Set(Bridging.getWindowList(option: .onScreen))

        do {
            try await click(item: item, with: mouseButton)
        } catch {
            logger.error("Error clicking item: \(error, privacy: .private)")
            return
        }

        await MenuBarItemEventPoster.eventSleep(for: .milliseconds(250))
        let windowsAfterClick = WindowInfo.createWindows(option: .onScreen)

        context.shownInterfaceWindow = windowsAfterClick.first { window in
            InterfaceWindowRule.counts(
                layer: window.layer,
                isOwnersWindow: window.ownerPID == item.sourcePID,
                appearedAfterClick: !idsBeforeClick.contains(window.windowID)
            )
        }
    }

    /// Rehides all temporarily shown items.
    ///
    /// If an item is currently showing its interface, this method waits
    /// for the interface to close before hiding the items.
    func rehideTemporarilyShownItems() async {
        guard let appState else {
            logger.error("Missing AppState, so not rehiding")
            return
        }
        guard !temporarilyShownItemContexts.isEmpty else {
            return
        }
        // While automatic moves are paused, the items wait for the next settle or user
        // move instead of retrying every few seconds.
        guard
            !appState.systemActivityMonitor.isPaused,
            moveBackoff.allowsAutomaticMove(at: .now)
        else {
            waitToRehide(appState: appState)
            return
        }
        isRehideWaitingForMoves = false
        guard !temporarilyShownItemContexts.contains(where: { $0.isShowingInterface }) else {
            logger.debug("Menu bar item interface is shown, so waiting to rehide")
            isRehideDelayRunning = false
            runRehideTimer(for: 3)
            return
        }
        // "Hide opened items again after" counts from when the menu was seen closed.
        if !isRehideDelayRunning {
            let delay = min(max(appState.settings.advanced.tempShowInterval, 0), 30)
            if delay > 0 {
                isRehideDelayRunning = true
                runRehideTimer(for: delay)
                return
            }
        }
        guard MenuBarItemEventPoster.hasUserPausedInput(for: .milliseconds(250)) else {
            logger.debug("Found recent user input, so waiting to rehide")
            runRehideTimer(for: 1)
            return
        }
        isRehideDelayRunning = false

        var currentContexts = temporarilyShownItemContexts
        temporarilyShownItemContexts.removeAll()

        let items = await MenuBarItem.getMenuBarItems(option: .activeSpace)
        var failedContexts = [TemporarilyShownItemContext]()

        appState.hidEventManager.stopAll()
        defer {
            appState.hidEventManager.startAll()
        }

        await MenuBarItemEventPoster.eventSleep(for: .milliseconds(250))

        logger.debug("Rehiding temporarily shown items")

        MouseHelpers.hideCursor()
        defer {
            MouseHelpers.showCursor()
        }

        let keys = identityKeys(for: items)
        while let context = currentContexts.popLast() {
            // The window first (it lasts while the app runs), then the identity, which
            // survives a title that changed while the item was shown.
            let item = items.first { $0.windowID == context.windowID }
                ?? items.first { keys[$0.windowID] == context.identityKey }
            guard let item else {
                // The item's window still exists, so the read was probably partial (a
                // full-screen Space, a display change): keep the context for the next
                // rehide, three times at most. Otherwise the item is gone.
                if WindowInfo(windowID: context.windowID) != nil, context.rehideAttempts < 3 {
                    context.rehideAttempts += 1
                    failedContexts.append(context)
                }
                continue
            }
            guard let destination = returnDestinationFromCurrentItems(for: item, context: context, in: items, keys: keys) else {
                // The dividers were not read; the next attempt reads the items again.
                logger.warning("No return destination for \(item.logString, privacy: .private(mask: .hash))")
                failedContexts.append(context)
                continue
            }
            do {
                try await move(item: item, to: destination)
            } catch EventError.automaticMovesPaused, EventError.userInputNotPaused {
                // Paused during the rehide: the rest waits for the next settle or user move.
                // The user did not pause input: the rest is tried again with the next rehide
                // timer, without waiting on each item or counting an attempt.
                failedContexts.append(context)
                failedContexts.append(contentsOf: currentContexts.reversed())
                currentContexts.removeAll()
            } catch {
                context.rehideAttempts += 1
                logger.warning(
                    """
                    Attempt \(context.rehideAttempts, privacy: .public) to rehide \
                    \(item.logString, privacy: .private(mask: .hash)) failed with error: \
                    \(error, privacy: .private)
                    """
                )
                if context.rehideAttempts < 3 {
                    currentContexts.append(context) // Try again.
                } else {
                    // Failed contexts are ultimately added back to the array
                    // and rehidden after a longer delay, so reset the count.
                    context.rehideAttempts = 0
                    failedContexts.append(context)
                }
            }
        }

        if failedContexts.isEmpty {
            logger.debug("All items were successfully rehidden")
        } else {
            logger.error(
                """
                Some items failed to rehide: \
                \(failedContexts.map { $0.tag }, privacy: .private(mask: .hash))
                """
            )
            temporarilyShownItemContexts.append(contentsOf: failedContexts.reversed())
            if appState.systemActivityMonitor.isPaused || !moveBackoff.allowsAutomaticMove(at: .now) {
                waitToRehide(appState: appState)
            } else {
                runRehideTimer(for: 3)
            }
        }
    }

    /// Lets the temporarily shown items wait while automatic moves are paused: they are
    /// rehidden on the next settle or user move, or once when the back-off's pause ends.
    private func waitToRehide(appState: AppState) {
        logger.debug("Automatic moves are paused, so waiting to rehide")
        isRehideWaitingForMoves = true
        rehideTimer?.invalidate()
        rehideTimer = nil
        // While the Mac is not in use the settle brings them back; otherwise one timer
        // fires as the pause ends.
        guard !appState.systemActivityMonitor.isPaused, let pausedUntil = moveBackoff.pausedUntil else {
            return
        }
        let remaining = ContinuousClock.now.duration(to: pausedUntil)
        let seconds = Double(remaining.components.seconds) + Double(remaining.components.attoseconds) / 1e18
        runRehideTimer(for: max(seconds, 0) + 1)
    }

    /// Rehides the temporarily shown items once, if they wait for automatic moves to be
    /// allowed again (after a settle or a user move).
    func retryPausedRehide() async {
        guard isRehideWaitingForMoves else {
            return
        }
        isRehideWaitingForMoves = false
        await rehideTemporarilyShownItems()
    }

    /// Whether the given item is shown for a moment and waits to be rehidden.
    func isTemporarilyShown(_ item: MenuBarItem) -> Bool {
        temporarilyShownItemContexts.contains { $0.matches(item) }
    }

    /// Removes a temporarily shown item from the cache, ensuring that
    /// the item is _not_ returned to its original location.
    func removeTemporarilyShownItemFromCache(with tag: MenuBarItemTag) {
        while let index = temporarilyShownItemContexts.firstIndex(where: { $0.tag == tag }) {
            logger.debug(
                """
                Removing temporarily shown item from cache: \
                \(tag, privacy: .private(mask: .hash))
                """
            )
            temporarilyShownItemContexts.remove(at: index)
        }
    }
}

// MARK: - Control Item Order

extension MenuBarItemManager {
    /// Puts holzBar's own items back in their order (``ControlItemOrder``): the holzBar icon
    /// right of the hidden section's divider, where a Command-drag may have dropped it,
    /// and the always-hidden section's divider left of it.
    ///
    /// Each move is automatic, so it waits while the system settles and `MoveBackoff` bounds it
    /// like every other; nothing is shown to the user. Before macOS 27 only (`canMoveItems`).
    ///
    /// - Parameters:
    ///   - controlItems: The dividers of this read.
    ///   - icon: The holzBar icon of this read, or `nil` when it is not in the bar.
    private func enforceControlItemOrder(controlItems: ControlItemPair, icon: MenuBarItem?) async {
        let hidden = controlItems.hidden
        let corrections = ControlItemOrder.corrections(
            icon: icon?.bounds,
            hidden: hidden.bounds,
            alwaysHidden: controlItems.alwaysHidden?.bounds
        )
        for correction in corrections {
            do {
                switch correction {
                case .iconRightOfHidden:
                    guard let icon else {
                        continue
                    }
                    logger.notice("The holzBar icon is left of the hidden divider, moving it back")
                    try await move(item: icon, to: .rightOfItem(hidden))
                    iconPutBack += 1
                    // This read still has the icon in the hidden section; the next event or the
                    // fallback reads the bar again instead of skipping an unchanged window list.
                    await cacheActor.clearCachedItemWindowIDs()
                case .alwaysHiddenLeftOfHidden:
                    guard let alwaysHidden = controlItems.alwaysHidden else {
                        continue
                    }
                    logger.debug("Control items have incorrect order")
                    try await move(item: alwaysHidden, to: .leftOfItem(hidden))
                }
            } catch {
                logger.error("Error enforcing control item order: \(error, privacy: .private)")
            }
        }
    }
}

// MARK: - Item Identity

extension MenuBarItemManager {
    /// The identity keys of the given items, by window, keyed in the bar's order (left to
    /// right) (`ItemIdentity`).
    func identityKeys(for items: [MenuBarItem]) -> [CGWindowID: String] {
        let ordered = items.sorted { $0.bounds.minX < $1.bounds.minX }
        let keys = ItemIdentity.keys(
            for: ordered.map { (namespace: $0.tag.namespace.description, title: $0.tag.title) },
            titleChangingOwners: titleChangingOwners
        )
        return Dictionary(zip(ordered.map(\.windowID), keys)) { first, _ in first }
    }

    /// The key under which the given item is stored in profiles, groups, the known items and
    /// the saved sections. It is the only way an item becomes a stored key.
    func identityKey(for item: MenuBarItem) -> String {
        if let key = identityKeysByWindow[item.windowID] {
            return key
        }
        let keys = ItemIdentity.keys(
            for: [(namespace: item.tag.namespace.description, title: item.tag.title)],
            titleChangingOwners: titleChangingOwners
        )
        return keys.first ?? item.tag.description
    }

    /// The key a stored key (of this or an earlier version) matches today.
    func storedIdentityKey(_ stored: String) -> String {
        ItemIdentity.storedKey(stored, titleChangingOwners: titleChangingOwners)
    }

    /// The keys a stored set of keys matches today, so that old keys of items that differ only
    /// after the first line of their titles stay apart (`ItemIdentity.storedKeyMap`).
    func storedIdentityKeys(_ stored: [String]) -> [String: String] {
        ItemIdentity.storedKeyMap(stored, titleChangingOwners: titleChangingOwners)
    }

    /// Learns which apps change their item titles from this and the previous read of the bar,
    /// and keys the items anew.
    private func updateIdentities(with items: [MenuBarItem]) {
        let current = items
            .sorted { $0.bounds.minX < $1.bounds.minX }
            .map { (namespace: $0.tag.namespace.description, title: $0.tag.title) }
        if let previousIdentityItems {
            let learned = ItemIdentity.learnTitleChangingOwners(
                previous: previousIdentityItems,
                current: current,
                excluding: [Constants.bundleIdentifier]
            )
            let newlyLearned = learned.subtracting(titleChangingOwners)
            if !newlyLearned.isEmpty {
                titleChangingOwners.formUnion(newlyLearned)
                Defaults.set(titleChangingOwners.sorted(), forKey: .titleChangingItemOwners)
                logger.info("Learned \(newlyLearned.count, privacy: .public) apps whose item titles change")
            }
        }
        previousIdentityItems = current
        identityKeysByWindow = identityKeys(for: items)

        // Known items that came back since the previous read go back to their saved section and
        // place. The first read after launch only records the set: the launch restore handles it.
        let currentKeys = Set(identityKeysByWindow.values)
        // A pending key that is not on the bar now cannot be restored; it is added again when
        // the item comes back.
        pendingReappearedKeys.formIntersection(currentKeys)
        if let previousIdentityKeys, !currentKeys.isSubset(of: previousIdentityKeys) {
            pendingReappearedKeys.formUnion(
                ItemOrder.reappeared(previous: previousIdentityKeys, current: Array(currentKeys), saved: savedSectionKeys())
            )
        }
        previousIdentityKeys = currentKeys
    }
}

// MARK: - Logger Helpers

nonisolated private extension Logger {
    /// Logger for the menu bar item manager.
    static let menuBarItemManager = Logger(category: "MenuBarItemManager")
}
