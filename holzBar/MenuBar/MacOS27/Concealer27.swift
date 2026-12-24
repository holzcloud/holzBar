//
//  Concealer27.swift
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

import Cocoa
import Observation
import OSLog

/// Hides menu bar items on macOS 27, where holzBar's expanding dividers no longer work.
///
/// On macOS 27 the section of each application comes from a saved layout, first
/// taken from the user's holzBar layout: MenuBarAgent reorders items on its own, so their
/// order on the bar no longer says which section they belong to. The concealer hides
/// applications through `MenuBarVisibilityRestriction27`, following that layout and the
/// state of holzBar's sections.
@available(macOS 27.0, *)
@MainActor
@Observable
final class Concealer27 {
    @ObservationIgnored private let controller = ConcealmentController27(backend: MenuBarVisibilityRestriction27())
    @ObservationIgnored private let logger = Logger(category: "Concealer27")
    @ObservationIgnored private weak var appState: AppState?
    /// Tasks that observe display changes; cancelled with the concealer.
    @ObservationIgnored private var observerTasks = [Task<Void, Never>]()

    /// Observes the running applications, so a menu bar agent that launches or quits is
    /// noticed: NSWorkspace's launch and quit notifications reach regular apps only.
    @ObservationIgnored private var runningApplicationsObservation: NSKeyValueObservation?

    /// The bundle identifiers running at the last change of the running applications.
    @ObservationIgnored private var runningBundleIDs = Set<String>()
    /// The last apply or release queued; its value says whether the bar may have changed.
    @ObservationIgnored private var applyTask: Task<Bool, Never>?

    /// Tells which updates need no read of the bar and checks after them.
    @ObservationIgnored private var followUp = ConcealmentFollowUp27()

    @ObservationIgnored private var suspendedUntil: ContinuousClock.Instant?

    /// Counts the suspensions begun, so only the timer of the one that owns ``suspendedUntil``
    /// puts concealment back.
    @ObservationIgnored private var suspensionOwner = 0

    /// Releases of ``suspendReleased(for:)`` queued and not yet done; see ``isReleasePending``.
    @ObservationIgnored private var pendingReleases = 0

    /// Whether a release for a bridged click is still on its way. Updates wait for it like
    /// for a running suspension: one queued behind the release would conceal again before the
    /// click is replayed, and MenuBarAgent ignores a click on a concealed bar.
    private var isReleasePending: Bool {
        pendingReleases > 0
    }

    /// Notes MenuBarAgent's process, to tell when it restarted (``MenuBarAgentWatch27``).
    @ObservationIgnored private var agentWatch = MenuBarAgentWatch27()

    /// How many times MenuBarAgent restarted while holzBar ran, each answered by applying the
    /// concealment again. For diagnostics.
    @ObservationIgnored private(set) var agentRestarts = 0

    /// Stops the re-apply after too many MenuBarAgent restarts in a row (``AgentRestartBreaker``).
    @ObservationIgnored private var restartBreaker = AgentRestartBreaker()

    /// Ends a trip of ``restartBreaker`` by updating once more; one at a time.
    @ObservationIgnored private var breakerEndTask: Task<Void, Never>?

    /// The state of ``restartBreaker`` for Copy Diagnostics, one of the fixed words `ok` and
    /// `tripped`.
    var restartBreakerWord: String {
        restartBreaker.isTripped(at: .now) ? "tripped" : "ok"
    }

    /// Whether the user paused holzBar (the "Pause holzBar" command): every item is shown until
    /// it is resumed. Not persisted, so a relaunch resumes. Observed, so the menu follows.
    private(set) var pause = PauseState()

    /// Pauses holzBar, or resumes it and ends a tripped breaker, as the user wants hiding back.
    func togglePause() {
        let isPaused = pause.toggle()
        if !isPaused {
            endBreakerTrip()
        }
        logger.notice("holzBar \(isPaused ? "paused" : "resumed", privacy: .public)")
        update()
    }

    /// Ends a trip of ``restartBreaker`` and drops the task that was to end it, so a later trip
    /// arms its own end instead of waiting for a task armed for the earlier one.
    private func endBreakerTrip() {
        restartBreaker.reset()
        breakerEndTask?.cancel()
        breakerEndTask = nil
    }

    /// Prepares holzBar's own "Restart Menu Bar": the breaker expects the restart, which is not
    /// counted. Nothing else changes until ``manualRestartDidAsk(succeeded:)`` says whether
    /// macOS took the request.
    ///
    /// - Returns: `false` when the last restart was asked for less than five seconds ago.
    func prepareForManualRestart() -> Bool {
        restartBreaker.expectRestart(at: .now)
    }

    /// Settles a manual restart after the request to quit MenuBarAgent: when macOS took it, a
    /// tripped breaker ends, as the user wants hiding back; when it did not, the expectation is
    /// taken back, so the next real restart is counted and the user can try again at once.
    func manualRestartDidAsk(succeeded: Bool) {
        guard succeeded else {
            restartBreaker.cancelExpectation()
            return
        }
        endBreakerTrip()
        logger.notice("Restarting MenuBarAgent at the user's request")
    }

    /// How many times a read found new applications while concealing and the allowlist was
    /// worked out again for them, though they went to the visible section. For diagnostics.
    @ObservationIgnored private(set) var lateAllowlistRefreshes = 0

    /// Visible applications whose items MenuBarAgent hides anyway (``HiddenAnyway27``), from the
    /// last settled reads while concealing. It feeds ``unnameableVisible`` (and so Copy
    /// Diagnostics) and is never written to the layout.
    @ObservationIgnored private(set) var hiddenAnyway = Set<String>()

    /// The suspects of the last settled read, which the next read confirms or drops.
    @ObservationIgnored private var hiddenAnywaySuspects = Set<String>()

    /// Applications HiddenAnyway27 confirmed, kept while they run, so an application found by
    /// its overlap stays unnameable even when a read, with its frame moved, no longer finds
    /// the overlap; a few settled reads in a row that draw its item clear of every other drop
    /// it again (``HiddenAnyway27/Confirmed``), so a false positive does not stay for good.
    @ObservationIgnored private var confirmedUnnameable = HiddenAnyway27.Confirmed()

    /// Process identifiers of visible applications MenuBarAgent cannot name by their install
    /// location (``UnnameableApps27``). It hides their items while anything is concealed, though
    /// they are visible, and keeps their frames where they were last drawn, so while concealing
    /// they count as concealed for the hit test, image capture and the notch cover. Never the
    /// ones ``HiddenAnyway27`` confirmed: it skips concealed processes, so counting them would
    /// undo their own detection.
    @ObservationIgnored private var unnameablePIDs = Set<pid_t>()

    /// Bundle identifiers of the visible applications MenuBarAgent cannot name, found by the
    /// install location or confirmed by ``HiddenAnyway27``, in the order of the bar.
    private(set) var unnameableVisible = [String]()

    /// Owners whose every item is a system Live Activity: they are never concealed
    /// (``LiveActivityItem/unconcealableOwners(items:knownSystemIdentifiers:)``).
    @ObservationIgnored private(set) var liveActivityOwners = Set<String>()

    /// Stores the owners the last read found to be pure hosts of Live Activities and queues an
    /// update only when the set changed, so a changed allowlist reaches the bar.
    func noteLiveActivityOwners(_ owners: Set<String>) {
        guard owners != liveActivityOwners else {
            return
        }
        liveActivityOwners = owners
        logger.debug("Live Activity owners: \(owners.count, privacy: .public)")
        update()
    }

    /// The release-all holds live; see ``holdReleased()``.
    @ObservationIgnored private var releaseHold = ReleaseHold27()

    /// Whether a release-all hold is live: every hidden item is drawn meanwhile.
    private(set) var isHoldingRelease = false

    /// When the last concealment change landed on the bar, which is when the bar last started
    /// moving. The item provider is told of each, so a read that starts meanwhile asks one
    /// process after another.
    @ObservationIgnored private var lastChangeAt = ContinuousClock.now {
        didSet {
            MenuBarItemProvider27.noteBarChange()
        }
    }

    /// The applies queued, and whoever waits for one to land.
    @ObservationIgnored private var applyLedger = ApplyLedger27<CheckedContinuation<Bool, Never>>()

    /// How long a show is waited for. MenuBarAgent answers an activation within milliseconds,
    /// and `MenuBarVisibilityRestriction27` gives up on one after 2 s, so a show that has not
    /// landed by then is not waited for.
    private static let applyWaitLimit = Duration.seconds(3)

    /// How long MenuBarAgent animates the bar after items are concealed or released
    /// (measured on macOS 27.0: about 250 ms, with a margin here).
    private static let settleAfterChange = Duration.milliseconds(400)

    /// Failed applies in a row, each answered by one more try a moment later.
    @ObservationIgnored private var failedApplies = 0

    /// Counts the changes of `isConcealing` and `concealedPIDs`, so an apply that fails for
    /// good corrects them only while they still describe its own target.
    @ObservationIgnored private var stateGeneration = 0

    /// How many times in a row a failed apply is tried again.
    private static let maximumApplyRetries = 3

    /// Applications shown for a moment, with the number of callers showing each.
    @ObservationIgnored private var temporarilyShown = [String: Int]()
    /// Observers of the active space and the Settings pane.
    @ObservationIgnored private var observers = [ObservationLoop]()

    /// Whether any application is meant to be concealed right now.
    private(set) var isConcealing = false

    /// Whether a suspension under way lifted concealment; see ``concealsThroughSuspensions``.
    private(set) var suspendedConcealment = SuspendedConcealment()

    /// Whether any application is meant to be concealed, counting the ones a suspension
    /// releases for a moment (a bridged click, a relayout for the notch).
    ///
    /// `isConcealing` turns `false` for every suspension. What follows concealment as a state,
    /// such as the capture badge on holzBar's icon, reads this instead, so it does not flicker
    /// with every click on a system item.
    var concealsThroughSuspensions: Bool {
        suspendedConcealment.conceals(isConcealing: isConcealing)
    }

    /// Whether every concealment is released right now, so MenuBarAgent draws every hidden
    /// item: a release-all hold (``holdReleased()``) or a suspension that lifted concealment
    /// (`suspend`, `suspendReleased`). What draws a copy of a real item, a stand-in, must wait
    /// for the end of either, or the icon is doubled.
    var isReleasedForAnyReason: Bool {
        isHoldingRelease || suspendedConcealment.liftsConcealment
    }

    /// Process identifiers of the applications meant to be concealed right now.
    private(set) var concealedPIDs = Set<pid_t>()

    /// Visible applications concealed for the moment so holzBar's icon clears the notch
    /// (`NotchCover27`). Never part of the saved layout; cleared when the active display
    /// changes, an application that may own items launches or quits, or what the sections
    /// conceal changes.
    @ObservationIgnored private var notchConcealed = Set<String>()

    /// The applications the sections concealed when `update()` last ran, to tell when
    /// `notchConcealed` is worth working out again.
    @ObservationIgnored private var notchCoverBasis: Set<String>?

    /// The display whose notch `notchConcealed` was worked out for.
    @ObservationIgnored private var notchCoverDisplayID: CGDirectDisplayID?

    /// The display whose bar was active at the last settled read, and its width.
    @ObservationIgnored private var lastActiveDisplay: (id: CGDirectDisplayID, width: CGFloat, hasNotch: Bool)?

    /// Whether the last settled read showed items folded behind the overflow button.
    @ObservationIgnored private var lastReadHadFoldedItems = false

    /// Applications that launched while their section is concealed, shown until their item
    /// exists (jordanbaird/Ice#1007). Observed, so the Layout banner learns when a grace ends.
    private var launchGrace = LaunchGrace27()

    /// The applications in their launch grace now; empty almost always. The Layout banner stays
    /// away while it is not.
    var launchGraceBundleIDs: Set<String> {
        launchGrace.allowed
    }

    /// The one task that sleeps until the earliest launch grace ends at its cap
    /// (``scheduleGraceExpiry()``).
    @ObservationIgnored private var graceExpiryTask: Task<Void, Never>?

    /// The applications concealed at the last change, to tell a change of concealment.
    @ObservationIgnored private var lastConcealed = Set<String>()

    /// Settled reads in a row, while concealing, without holzBar's icon among the items.
    @ObservationIgnored private var readsWithoutIcon = 0

    /// Whether holzBar's icon was put back since concealment last changed.
    @ObservationIgnored private var didReinsertIcon = false

    /// The section of each application. Applications missing from it are visible.
    ///
    /// holzBar's own bundle is never in it, whatever the stored layout says: an entry for it
    /// would conceal holzBar's own icon and dividers. A widget is keyed by its autosave name.
    private var savedLayout: [String: MacOS27Section] {
        let stored = Defaults.dictionary(forKey: .macOS27Layout) as? [String: Int] ?? [:]
        return OwnBundle.removing(
            from: stored.compactMapValues(MacOS27Section.init(rawValue:)),
            bundleIdentifier: Constants.bundleIdentifier
        )
    }

    /// Writes the layout, without holzBar's own bundle (see ``savedLayout``).
    ///
    /// Every application that has or had an entry becomes known, so one moved to Visible (its
    /// entry removed) is never placed again as new.
    private func store(_ layout: [String: MacOS27Section]) {
        recordKnownApplications(Set(savedLayout.keys).union(layout.keys))
        let guarded = OwnBundle.removing(from: layout, bundleIdentifier: Constants.bundleIdentifier)
        Defaults.set(guarded.mapValues(\.rawValue), forKey: .macOS27Layout)
    }

    /// Whether a key may be recorded as a known application: holzBar's own bundle never is (it
    /// has no section), and an own item's autosave name is no application.
    private func isApplicationKey(_ key: String) -> Bool {
        !OwnBundle.matches(key, bundleIdentifier: Constants.bundleIdentifier) && !OwnArrangedItem.isAutosaveName(key)
    }

    /// Adds applications to the ones holzBar knows on macOS 27 (`Defaults.Key.knownApplications27`),
    /// the record that tells a new application from one the user has already placed.
    ///
    /// Every path that writes the layout records the applications it names (the layout writer,
    /// a read of the bar, an applied profile), so an application with a layout history is never
    /// taken for new. Before the first read has recorded the bar there is no list, and none is
    /// started here: that read records what is there without placing it, and a list begun earlier
    /// would make it place every application on the bar as new.
    func recordKnownApplications(_ keys: some Sequence<String>) {
        guard let stored = Defaults.array(forKey: .knownApplications27) as? [String] else {
            return
        }
        let previous = Set(stored)
        let applications = Set(keys.filter(isApplicationKey))
        guard let known = SectionLayout27.knownAfterRead(bundleIDs: applications, known: previous) else {
            return
        }
        Defaults.set(known.sorted(), forKey: .knownApplications27)
        logger.debug("Recorded \(known.count - previous.count, privacy: .public) more known applications")
    }

    func performSetup(with appState: AppState) {
        self.appState = appState
        guard MenuBarVisibilityRestriction27.isAvailable else {
            logger.error("MenuBarClientCore assertions are unavailable, so items will not be hidden")
            return
        }
        // Layouts saved by earlier versions hold applications that were never recorded as known.
        recordKnownApplications(savedLayout.keys)
        runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        _ = agentWatch.note(pid: Self.menuBarAgentPID(among: NSWorkspace.shared.runningApplications))
        // Reads only the bundle identifiers of the changed applications, keeps no reference to
        // them, takes no lock and never waits: the handler runs on the main thread.
        runningApplicationsObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.old, .new]) { [weak self] _, change in
            let changed = (change.newValue ?? []) + (change.oldValue ?? [])
            guard changed.contains(where: { $0.bundleIdentifier != nil }) else {
                return
            }
            Task { @MainActor in
                self?.runningApplicationsDidChange()
            }
        }
        observerTasks.append(Task { [weak self] in
            let center = NotificationCenter.default
            for await _ in center.notifications(named: NSApplication.didChangeScreenParametersNotification) {
                guard let self, !notchConcealed.isEmpty else {
                    continue
                }
                notchConcealed.removeAll()
                update()
            }
        })
        // The assertions are released at termination by `releaseAllForTermination()`,
        // which the app delegate calls synchronously.
        // Entering or leaving fullscreen swaps the menu bar the items are drawn in, and nothing
        // else here notices: the concealment was left exactly as the previous bar had it, so
        // holzBar's own item was missing from the bar that slides down over a fullscreen window and
        // there was nothing to click. `HIDEventManager` watches the same state, for the same
        // reason, on earlier versions of macOS.
        observers.append(
            ObservationLoop.observe { appState.activeSpace.isFullscreen } onChange: { [weak self] _ in
                self?.update()
            }
        )
        let navigation = appState.navigationState
        observers.append(
            ObservationLoop.observe { navigation.isSettingsPresented } onChange: { [weak self] _ in
                self?.updateForSettings()
            }
        )
        observers.append(
            ObservationLoop.observe { navigation.settingsNavigationIdentifier } onChange: { [weak self] _ in
                self?.updateForSettings()
            }
        )
        // The hidden system items follow the user's choice, the module switch and the Shelf
        // setting; nothing is polled.
        observers.append(
            ObservationLoop.observe { appState.appleItems.concealedSystemItems(in: appState) } onChange: { [weak self] _ in
                self?.update()
            }
        )
        // With the always-hidden section switched off nothing reveals it, so its applications
        // move to Hidden once, where the Shelf and holzBar's icon reach them. Switching the
        // section on again moves nothing back.
        let advanced = appState.settings.advanced
        observers.append(
            ObservationLoop.observe { advanced.enableAlwaysHiddenSection } onChange: { [weak self] isEnabled in
                guard let self, !isEnabled, foldAlwaysHiddenIntoHidden() else {
                    return
                }
                update()
            }
        )
        // A reveal is meant for the Shelf or for the bar, chosen when it is shown. Switching
        // the Shelf on or off hides the hidden section once, so a section shown in one mode is
        // never carried into the other.
        let general = appState.settings.general
        observers.append(
            ObservationLoop.observe { general.useShelf } onChange: { [weak self] _ in
                guard let self, let appState = self.appState else {
                    return
                }
                // The hidden section first, as before; then the always-hidden one, which the
                // Shelf may show on its own and which the hidden section's hide does not close
                // once the Shelf is off.
                for name: MenuBarSection.Name in [.hidden, .alwaysHidden] {
                    appState.menuBarManager.section(withName: name)?.hide(isUserRequest: true)
                }
                update()
            }
        )
        // Turning the manager off empties the target, which releases every item at once; turning
        // it on applies the saved layout again. Nothing is read or written differently.
        observers.append(
            ObservationLoop.observe { general.managesMenuBar } onChange: { [weak self] _ in
                self?.update()
            }
        )
        // The applications MenuBarAgent cannot name follow the items of every read; nothing is
        // polled.
        observers.append(
            ObservationLoop.observe { appState.itemManager.itemCache } onChange: { [weak self] _ in
                self?.refreshUnnameable()
            }
        )
        refreshUnnameable()
        // A layout saved while the section was on, also one a settings import brought (an import
        // relaunches holzBar), is folded the same way.
        if !advanced.enableAlwaysHiddenSection {
            foldAlwaysHiddenIntoHidden()
        }
        update()
    }

    /// Moves every always-hidden application of the saved layout to Hidden, writing the layout
    /// only when that changes it.
    ///
    /// - Returns: Whether the layout changed.
    @discardableResult
    private func foldAlwaysHiddenIntoHidden() -> Bool {
        let layout = savedLayout
        let folded = SectionLayout27.foldingAlwaysHidden(layout)
        guard folded != layout else {
            return false
        }
        let moved = layout.values.count { $0 == .alwaysHidden }
        store(folded)
        logger.notice("The always-hidden section is off, moved \(moved, privacy: .public) applications to Hidden")
        return true
    }

    deinit {
        for task in observerTasks {
            task.cancel()
        }
    }

    /// Answers a change of the running applications.
    ///
    /// Most changes leave the set of bundle identifiers as it was (a helper restarts, a second
    /// instance starts) and do nothing. Otherwise concealment is worked out again only when an
    /// application that may own items launched or quit (``AgentLaunches27``), at once: the
    /// allowlist has to land before a launching agent creates its status item.
    private func runningApplicationsDidChange() {
        let applications = NSWorkspace.shared.runningApplications
        // Before the bundle set is compared: a quit and relaunch of MenuBarAgent can arrive as
        // one change that leaves the set as it was.
        if agentWatch.note(pid: Self.menuBarAgentPID(among: applications)) {
            menuBarAgentDidRestart()
        }
        let running = Set(applications.compactMap(\.bundleIdentifier))
        guard running != runningBundleIDs else {
            return
        }
        let instances = applications.compactMap { application -> AgentLaunches27.Instance? in
            guard let bundleID = application.bundleIdentifier else {
                return nil
            }
            return (bundleID, application.bundleURL?.path(percentEncoded: false), AgentLaunches27.Policy(application.activationPolicy))
        }
        let layout = savedLayout
        let stored = Defaults.array(forKey: .knownApplications27) as? [String] ?? []
        let known = Set(layout.keys).union(stored)
        let concealedInLayout = Set(layout.filter { $0.value != .visible }.keys)
        let reaction = AgentLaunches27.reaction(
            previous: runningBundleIDs,
            instances: instances,
            known: known,
            concealedInLayout: concealedInLayout
        )
        runningBundleIDs = reaction.running
        guard reaction.updatesConcealment else {
            return
        }
        logger.debug("Applications that may own items launched or quit (\(reaction.graces.count, privacy: .public) in concealed sections)")
        applicationsDidChange(graces: reaction.graces)
    }

    /// MenuBarAgent's process identifier among the running applications, `nil` when it is not running.
    private static func menuBarAgentPID(among applications: [NSRunningApplication]) -> pid_t? {
        applications.first { $0.bundleIdentifier == MenuBarItemProvider27.menuBarAgentBundleID }?.processIdentifier
    }

    /// Applies the concealment again after MenuBarAgent restarted, unless it restarts too often.
    ///
    /// The assertions are taken to have died with the old MenuBarAgent, and an apply reuses a
    /// live token whose target is unchanged, so the stale tokens are dropped first (releasing a
    /// dead one fails softly), queued like a suspension's release but without one, and the
    /// update that follows takes fresh assertions. Happens once per restart.
    ///
    /// ``restartBreaker`` is asked first: when MenuBarAgent restarts a fourth time within ten
    /// minutes, holzBar stops hiding for 30 minutes instead of applying again in a loop (a bar
    /// that shows everything beats one that locks up).
    private func menuBarAgentDidRestart() {
        agentRestarts += 1
        let outcome = restartBreaker.record(at: .now)
        switch outcome {
        case .reapply:
            logger.notice("MenuBarAgent restarted (\(self.agentRestarts, privacy: .public) so far), applying concealment again")
        case .expected:
            logger.debug("MenuBarAgent restarted because holzBar asked for it, applying concealment again")
        case .tripped:
            // Logged once per trip: restarts that arrive while it stands add nothing. The end is
            // armed every time (it replaces the task, for the same deadline while the trip
            // stands), so a trip after a reset never waits on a task armed for an earlier one.
            if breakerEndTask == nil {
                logger.notice("MenuBarAgent restarted \(AgentRestartBreaker.restartLimit + 1, privacy: .public) times within ten minutes; hiding stops for 30 minutes")
            }
            scheduleBreakerEnd()
        }
        // Dead tokens go in every case: a later apply must not reuse them.
        let previous = applyTask
        applyTask = Task { [weak self, controller] in
            _ = await previous?.value
            controller.releaseAll()
            self?.lastChangeAt = .now
            return true
        }
        update()
    }

    /// Updates once the trip of ``restartBreaker`` has ended, so the hiding comes back by itself.
    private func scheduleBreakerEnd() {
        guard let until = restartBreaker.trippedUntil else {
            return
        }
        breakerEndTask?.cancel()
        breakerEndTask = Task { [weak self] in
            try? await Task.sleep(until: until, tolerance: .seconds(5), clock: .continuous)
            guard !Task.isCancelled, let self else {
                return
            }
            breakerEndTask = nil
            update()
        }
    }

    /// Answers applications that may own items launching or quitting, with exactly one update.
    ///
    /// An application whose saved section is hidden or always hidden is shown until its item
    /// exists, or for at most 45 s, then concealed: concealed before its status item exists,
    /// it gets an item of 3 points (jordanbaird/Ice#1007).
    ///
    /// - Parameter candidates: The launched applications whose saved section is concealed.
    private func applicationsDidChange(graces candidates: [String]) {
        // The bar is laid out anew, so the notch is worked out again.
        notchConcealed.removeAll()
        let now = SuspendingClock.now
        let begun = candidates.filter { launchGrace.begin($0, isConcealed: true, at: now) }
        guard !begun.isEmpty else {
            update()
            return
        }
        logger.debug("\(begun.count, privacy: .public) applications in concealed sections launched, showing them until their items exist")
        showTemporarily(bundleIDs: begun)
        scheduleGraceExpiry()
    }

    /// Sleeps until the earliest launch grace ends at its cap, then ends the ones that are due
    /// and schedules again. One task serves every grace; a new call replaces it. The suspending
    /// clock does not run while the Mac sleeps.
    private func scheduleGraceExpiry() {
        graceExpiryTask?.cancel()
        graceExpiryTask = nil
        guard let expiry = launchGrace.nextExpiry else {
            return
        }
        graceExpiryTask = Task { [weak self] in
            try? await Task.sleep(until: expiry, tolerance: .seconds(1), clock: .suspending)
            guard !Task.isCancelled, let self else {
                return
            }
            endGraces(launchGrace.expired(at: .now))
            scheduleGraceExpiry()
        }
    }

    /// Ends the launch graces of the applications whose items appeared in a read of the bar.
    func itemsAppeared(bundleIDs: Set<String>) {
        guard !launchGrace.allowed.isEmpty else {
            return
        }
        endGraces(launchGrace.itemsAppeared(bundleIDs))
        scheduleGraceExpiry()
    }

    /// Conceals the applications whose launch grace ended, balancing their allowance.
    private func endGraces(_ bundleIDs: [String]) {
        guard !bundleIDs.isEmpty else {
            return
        }
        endTemporaryShow(bundleIDs: bundleIDs)
    }

    /// Releases every assertion as holzBar quits, so no application stays hidden.
    func releaseAllForTermination() {
        controller.releaseAllForTermination()
    }

    /// Derives what to conceal from holzBar's sections and applies it.
    func update() {
        applyChanges()
    }

    /// Updates for Settings being shown, closed or switched to another pane.
    ///
    /// Settings never touches the bar, so this update reads the bar and runs its checks again
    /// only when it changes something (``ConcealmentFollowUp27``).
    private func updateForSettings() {
        applyChanges(onlySettingsChanged: true)
    }

    /// Takes the assertions anew once the bar has settled after the Mac woke, the screen
    /// unlocked, the session came back or a display changed.
    ///
    /// The renewal activates the new assertions before it releases the old ones, so no hidden
    /// item shows in between. The release hold, the breaker, the pause and the Live Activity
    /// owners apply as for every change; while the target is empty the renewal releases
    /// everything, which is what that state wants.
    func renewAfterSettle() {
        logger.debug("Renewing the concealment after a settle")
        applyChanges(renewing: true)
    }

    /// Derives what to conceal from holzBar's sections and queues the apply.
    ///
    /// - Parameters:
    ///   - renewing: Whether to take every assertion anew instead of keeping the live ones
    ///     whose target is unchanged.
    ///   - onlySettingsChanged: Whether Settings alone started the update, so its follow-up may
    ///     be left out (``ConcealmentFollowUp27``).
    /// - Returns: Whether the change is on its way: queued now, or at the end of the suspension
    ///   under way. `false` while concealment is paused or unavailable.
    @discardableResult
    private func applyChanges(renewing: Bool = false, onlySettingsChanged: Bool = false) -> Bool {
        guard let appState, MenuBarVisibilityRestriction27.isAvailable else {
            return false
        }
        // While the screen is locked, the Mac sleeps or the session is away, the assertions
        // stay as they are; the concealment is applied again once the bar has settled.
        guard !appState.systemActivityMonitor.isPaused else {
            return false
        }
        if let suspendedUntil, ContinuousClock.now < suspendedUntil {
            return true
        }
        // The release for a bridged click goes first; the suspension that follows it updates.
        if isReleasePending {
            return true
        }
        let applications = NSWorkspace.shared.runningApplications
        let running = Set(applications.compactMap(\.bundleIdentifier))
        let appLayout = SectionLayout27.effectiveLayout(observed: [:], saved: savedLayout, running: running)
        // A system item the user hid is an entry of the hidden section, like an application.
        let layout = appLayout.merging(
            SystemItems27.layoutEntries(for: appState.appleItems.concealedSystemItems(in: appState))
        ) { _, system in system }
        let state = revealState(appState)
        // What the sections conceal sets how crowded the bar is: once they conceal more (a
        // reveal that ends, a layout edit), the notch is worked out again from the next settled
        // read. When they conceal less, the bar is no roomier and the apps stay concealed; the
        // next settled read adds more if the icon is under the notch again.
        let sectionConcealed = ConcealmentPlanner27.effectivelyConcealed(
            sets: ConcealmentPlanner27.concealedSets(layout: layout, state: state)
        )
        if let notchCoverBasis, NotchCover27.sectionsMayFreeRoom(before: notchCoverBasis, after: sectionConcealed) {
            notchConcealed.removeAll()
        }
        notchCoverBasis = sectionConcealed
        // Applications concealed for the notch join whatever the sections conceal.
        // A release-all hold empties the target, whatever the sections conceal; so does a tripped
        // restart breaker (every item is shown until it ends) and a paused holzBar (until resumed).
        // The owners of Live Activities only stay on the allowlist, whatever the sections or the
        // notch conceal (``LiveActivityItem``); the release hold, breaker and pause rules follow.
        let planned = NotchCover27.adding(
            notchConcealed.subtracting(temporarilyShown.keys),
            to: ConcealmentPlanner27.concealedSets(
                layout: layout,
                state: state,
                temporarilyShown: Set(temporarilyShown.keys)
            )
        ).compactMap { concealed in
            // A set that conceals nothing needs no assertion, as in ``ConcealmentPlanner27``.
            // The measured hosts stay out whatever the read says: a concealed process
            // reports no items, so ``liveActivityOwners`` never learns of its Live Activity.
            let remaining = concealed.subtracting(liveActivityOwners).subtracting(LiveActivityItem.measuredHosts)
            return remaining.isEmpty ? nil : remaining
        }
        let target: [Set<String>] = ManagerSwitch.target(
            pause.target(restartBreaker.isTripped(at: .now) ? [] : releaseHold.target(planned)),
            isOn: appState.settings.general.managesMenuBar
        )
        // What the follow-up's checks would look at, to tell an update that changed nothing.
        let basis = ConcealmentFollowUp27.Basis(
            target: target,
            activeDisplayID: Bridging.getActiveMenuBarDisplayID(),
            displayFrames: Dictionary(NSScreen.screens.map { ($0.displayID, $0.frame) }) { first, _ in first },
            isFullscreen: appState.activeSpace.isFullscreen
        )
        let concealed = ConcealmentPlanner27.effectivelyConcealed(sets: target)
        if concealed != lastConcealed {
            lastConcealed = concealed
            readsWithoutIcon = 0
            didReinsertIcon = false
        }
        isConcealing = !target.isEmpty
        defer { MenuBarItemProvider27.setConcealedPIDs(concealedPIDs) }
        concealedPIDs = concealedProcessIdentifiers(of: concealed, among: applications)
        stateGeneration += 1
        let generation = stateGeneration
        let previous = applyTask
        let sequence = applyLedger.queue()
        let concealedCount = concealed.count
        let task = Task { [weak self, controller, logger, concealedCount] in
            _ = await previous?.value
            // Begun after the wait, so it times this change and not the ones queued before it.
            let applySignpost = Signposts.begin("concealment.apply", concealedCount)
            do {
                let changed: Bool
                if renewing {
                    changed = try await controller.renew(target: target, running: running)
                } else {
                    changed = try await controller.apply(target: target, running: running)
                }
                Signposts.end(applySignpost, 1)
                self?.failedApplies = 0
                self?.applyFinished(sequence, succeeded: true, barMayHaveChanged: renewing || changed)
                return renewing || changed
            } catch {
                Signposts.end(applySignpost, 0)
                logger.error("Could not apply concealment: \(error, privacy: .private)")
                self?.applyDidFail(generation: generation)
                self?.applyFinished(sequence, succeeded: false, barMayHaveChanged: true)
                return true
            }
        }
        applyTask = task
        // Concealing moves the remaining items, and hover hit-testing uses their cached
        // frames. The refresh stays out of `applyTask`, so a slow read never holds up the
        // next change. The bar animates for about 250 ms (measured).
        Task { [weak self, logger] in
            let barMayHaveChanged = await task.value
            // Asked for every update, so the basis of each follow-up that runs is kept.
            let isNeeded = self?.followUp.needsFollowUp(
                basis: basis,
                barMayHaveChanged: barMayHaveChanged,
                onlySettingsChanged: onlySettingsChanged
            )
            guard isNeeded == true else {
                logger.debug("Concealment: nothing changed, no follow-up read")
                return
            }
            try? await Task.sleep(for: .milliseconds(400))
            await self?.appState?.itemManager.cacheItemsIfNeeded()
            // The settled read derives the overflow state again, which also covers a click on
            // the overflow control that the click bridge lifted concealment for.
            await self?.refreshNativeOverflow()
            await self?.checkStuckOverflow()
            await self?.checkNotchCover()
            await self?.checkOwnIcon()
            await self?.checkHiddenAnyway(mayReadAgain: true)
            await self?.readUnreadConcealed()
        }
        return true
    }

    /// The processes whose concealed items were looked for once already. Processes that quit
    /// are forgotten at the next look, so a reused identifier is looked at again.
    @ObservationIgnored private var probedPIDs = Set<pid_t>()

    /// Shows the concealed applications that no read has ever listed an item of, for one read.
    ///
    /// holzBar relaunched while its hidden applications ran: concealment landed before the first
    /// read, a concealed process reports no items, and so those applications were missing from
    /// the Shelf until they were relaunched. Shown for a moment, they report their items; once
    /// read, the last answer stands while they are concealed again. Each process is tried once.
    private func readUnreadConcealed() async {
        let applications = NSWorkspace.shared.runningApplications
        probedPIDs.formIntersection(applications.map(\.processIdentifier))
        let unread = MenuBarItemProvider27.unreadConcealedPIDs().subtracting(probedPIDs)
        guard !unread.isEmpty, let appState else {
            return
        }
        probedPIDs.formUnion(unread)
        let unreadApplications = applications.filter { unread.contains($0.processIdentifier) }
        let bundleIDs = Set(unreadApplications.compactMap(\.bundleIdentifier))
        guard !bundleIDs.isEmpty else {
            return
        }
        // Allowing an application does not bring back the items of one MenuBarAgent cannot name
        // (``UnnameableApps27``): the whole pass is read with every concealment released.
        if unreadApplications.contains(where: { isUnnameable($0) }) {
            logger.debug("Releasing every concealment for a first read of \(unread.count, privacy: .public) concealed applications")
            await ReleaseHold27.withHold(
                begin: { await holdReleased() },
                end: { endHoldReleased() },
                body: { _ in
                    // The items are drawn 0.4–0.6 s after the change lands (measured).
                    try? await Task.sleep(for: .milliseconds(900))
                    await appState.itemManager.cacheItemsRegardless()
                }
            )
            return
        }
        logger.debug("Showing \(unread.count, privacy: .public) concealed applications for a first read of their items")
        showTemporarily(bundleIDs: bundleIDs)
        // The items are drawn 0.4–0.6 s after the change lands (measured).
        try? await Task.sleep(for: .milliseconds(900))
        await appState.itemManager.cacheItemsRegardless()
        endTemporaryShow(bundleIDs: bundleIDs)
    }

    /// Records that an apply landed and answers whoever waited for it.
    private func applyFinished(_ sequence: Int, succeeded: Bool, barMayHaveChanged: Bool) {
        // The bar starts moving when the change lands, not when it was queued. An apply that
        // took and released no assertion moves nothing.
        if barMayHaveChanged {
            lastChangeAt = .now
        }
        for waiter in applyLedger.finish(sequence, succeeded: succeeded) {
            waiter.resume(returning: succeeded)
        }
    }

    /// Waits for the given apply to land, for at most ``applyWaitLimit``.
    ///
    /// The apply and the time limit share the continuation, and the ledger hands it to only
    /// one of them. The shared timeout helpers do not fit: they wait for the operation to
    /// return, and nothing cancels an apply.
    ///
    /// - Returns: Whether the apply succeeded in time.
    private func waitForApply(_ apply: Int) async -> Bool {
        await withCheckedContinuation { continuation in
            guard let id = applyLedger.wait(for: apply, waiter: continuation) else {
                continuation.resume(returning: applyLedger.lastSucceeded)
                return
            }
            // Holds the concealer for at most the limit, so the continuation is always resumed.
            Task {
                try? await Task.sleep(for: Self.applyWaitLimit)
                self.applyLedger.abandon(id)?.resume(returning: false)
            }
        }
    }

    /// Waits until the concealment changes queued so far have landed, so a capture never
    /// photographs a bar whose change is still on its way.
    func waitForPendingApplies() async {
        guard applyLedger.hasPending else {
            return
        }
        _ = await waitForApply(applyLedger.lastQueued)
    }

    /// Tries a failed apply again a moment later, a few times in a row, then follows the
    /// assertions that are actually live.
    ///
    /// `isConcealing` and `concealedPIDs` already describe the concealment that failed, and
    /// hit-testing, captures and the click bridge rely on them; MenuBarAgent can reject an
    /// assertion or time out while it is busy, after login or wake.
    private func applyDidFail(generation: Int) {
        guard failedApplies < Self.maximumApplyRetries else {
            // The next failure, from whatever change comes next, gets its own tries.
            failedApplies = 0
            guard generation == stateGeneration else {
                return
            }
            logger.notice("Concealment could not be applied, keeping to the assertions still live")
            let concealed = controller.liveConcealed
            lastConcealed = concealed
            isConcealing = controller.isActive
            concealedPIDs = concealedProcessIdentifiers(of: concealed, among: NSWorkspace.shared.runningApplications)
            MenuBarItemProvider27.setConcealedPIDs(concealedPIDs)
            return
        }
        failedApplies += 1
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.update()
        }
    }

    /// The process identifiers to treat as concealed: those of the given applications that are
    /// running and, while concealing, the visible applications MenuBarAgent cannot name.
    private func concealedProcessIdentifiers(of bundleIDs: Set<String>, among applications: [NSRunningApplication]) -> Set<pid_t> {
        let identifiers = Self.processIdentifiers(of: bundleIDs, among: applications)
        return isConcealing ? identifiers.union(unnameablePIDs) : identifiers
    }

    /// Works out which visible applications MenuBarAgent cannot name, from the items of the last
    /// read: the rule of ``UnnameableApps27`` plus the applications ``HiddenAnyway27`` confirmed
    /// while they run. Reads one snapshot of the running applications; nothing is polled.
    ///
    /// An application without a bundle identifier is skipped: holzBar does not read its items.
    private func refreshUnnameable() {
        guard let appState else {
            return
        }
        let applications = NSWorkspace.shared.runningApplications
        confirmedUnnameable.keepOnly(running: applications.compactMap(\.bundleIdentifier))
        var byPID = [pid_t: NSRunningApplication]()
        for application in applications {
            byPID[application.processIdentifier] = application
        }
        var owners = [UnnameableApps27.Owner]()
        for item in appState.itemManager.itemCache[.visible] where !item.isControlItem && !item.isOwnArrangedItem {
            guard
                let pid = item.sourcePID,
                let application = byPID[pid],
                let bundleID = application.bundleIdentifier
            else {
                continue
            }
            owners.append(UnnameableApps27.Owner(bundleID: bundleID, bundlePath: UnnameableApps27.rulePath(of: application.bundleURL)))
        }
        let visible = UnnameableApps27.owners(owners, confirmed: confirmedUnnameable.bundleIDs)
        if visible != unnameableVisible {
            unnameableVisible = visible
        }
        // The pids of the applications the rule alone names.
        let byRule = Set(owners.filter { UnnameableApps27.isUnnameable(bundleID: $0.bundleID, bundlePath: $0.bundlePath) }.map(\.bundleID))
        let pids = Set(applications.compactMap { application in
            application.bundleIdentifier.flatMap { byRule.contains($0) ? application.processIdentifier : nil }
        })
        guard pids != unnameablePIDs else {
            return
        }
        unnameablePIDs = pids
        guard isConcealing else {
            return
        }
        concealedPIDs = concealedProcessIdentifiers(of: lastConcealed, among: applications)
        MenuBarItemProvider27.setConcealedPIDs(concealedPIDs)
    }

    /// The process identifiers of the given applications that are running.
    private static func processIdentifiers(of bundleIDs: Set<String>, among applications: [NSRunningApplication]) -> Set<pid_t> {
        Set(applications.compactMap { application in
            guard let bundleID = application.bundleIdentifier, bundleIDs.contains(bundleID) else {
                return nil
            }
            return application.processIdentifier
        })
    }

    /// Puts holzBar's icon back when MenuBarAgent dropped it while concealing.
    ///
    /// A known issue of the macOS 27 backend (jordanbaird/Ice#1001): MenuBarAgent can remove
    /// holzBar's own item while assertions are active, which leaves nothing to click. After
    /// two settled reads in a row without it, the icon is added again — once per change of
    /// concealment, so it never loops.
    private func checkOwnIcon() async {
        guard
            let appState,
            isConcealing,
            CaptureIndicator.showsHolzBarIcon(isIconEnabled: appState.settings.general.showHolzBarIcon, badge: appState.captureBadge27),
            !didReinsertIcon
        else {
            readsWithoutIcon = 0
            return
        }
        let items = await MenuBarItemProvider27.items()
        guard !items.contains(where: { $0.tag == .visibleControlItem }) else {
            readsWithoutIcon = 0
            return
        }
        readsWithoutIcon += 1
        guard readsWithoutIcon >= 2 else {
            return
        }
        logger.notice("holzBar's icon went missing while concealing, putting it back")
        readsWithoutIcon = 0
        didReinsertIcon = true
        appState.menuBarManager.controlItem(withName: .visible)?.reinsert()
    }

    /// Puts holzBar's icon back when a capture starts and MenuBarAgent dropped the icon.
    ///
    /// holzBar's icon carries the capture dot while concealing. ``checkOwnIcon()`` looks for the
    /// icon only after a concealment change, and a capture can start long after one
    /// (jordanbaird/Ice#1001). Two reads of the settled bar without the icon, 400 ms apart, put
    /// it back. Like ``checkOwnIcon()``, it puts the icon back at most once per change of
    /// concealment, so captures that start and stop again never make it loop.
    func checkOwnIconForCapture() async {
        guard let appState, isConcealing, !didReinsertIcon else {
            return
        }
        await waitForPendingApplies()
        if let remaining = timeUntilSettled() {
            try? await Task.sleep(for: remaining)
        }
        guard !Task.isCancelled, !(await MenuBarItemProvider27.items()).contains(where: { $0.tag == .visibleControlItem }) else {
            return
        }
        try? await Task.sleep(for: Self.settleAfterChange)
        guard
            !Task.isCancelled,
            isConcealing,
            !didReinsertIcon,
            !(await MenuBarItemProvider27.items()).contains(where: { $0.tag == .visibleControlItem })
        else {
            return
        }
        logger.notice("holzBar's icon was missing when a capture started, putting it back")
        didReinsertIcon = true
        appState.menuBarManager.controlItem(withName: .visible)?.reinsert()
    }

    /// Notes the visible applications whose items MenuBarAgent hides anyway, and logs each one
    /// once, when a second read confirms it.
    ///
    /// Runs after each settled read while concealing. MenuBarAgent hides an item whose
    /// application it could not tell, whatever the allowlist holds, and the assertion has no
    /// key that could keep it (``HiddenAnyway27``). Nothing acts on the answer: it goes to the
    /// log, with the application private, and its count to Copy Diagnostics. A suspect seen for
    /// the first time is read again a second later, once, so it is confirmed without waiting
    /// for the next change of concealment.
    ///
    /// - Parameter mayReadAgain: Whether a new suspect may start that one more read.
    private func checkHiddenAnyway(mayReadAgain: Bool) async {
        guard
            let appState,
            isConcealing,
            !applyLedger.hasPending,
            let screen = NSScreen.screenWithActiveMenuBar
        else {
            return
        }
        let displayBounds = CGDisplayBounds(screen.displayID)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // A system item the user hid is concealed like an application and may keep a stale
        // frame too, so the system items count as drawn only while none is hidden.
        let systemItemsDrawn = appState.appleItems.concealedSystemItems(in: appState).isEmpty
        let items = await MenuBarItemProvider27.items()
        // Concealment may have changed during the read; the next settled read looks again.
        guard isConcealing, !applyLedger.hasPending else {
            return
        }
        let drawn = items.compactMap { item -> HiddenAnyway27.DrawnItem? in
            guard item.isOnScreen, displayBounds.intersects(item.bounds), !concealedPIDs.contains(item.ownerPID) else {
                return nil
            }
            if item.ownerPID == ownPID {
                return HiddenAnyway27.DrawnItem(bundleID: nil, frame: item.bounds)
            }
            let owner = item.tag.namespace.description
            guard owner != MenuBarItemProvider27.menuBarAgentBundleID else {
                return systemItemsDrawn ? HiddenAnyway27.DrawnItem(bundleID: nil, frame: item.bounds) : nil
            }
            return HiddenAnyway27.DrawnItem(bundleID: owner, frame: item.bounds)
        }
        let suspects = HiddenAnyway27.suspects(among: drawn)
        let confirmed = HiddenAnyway27.confirmed(current: suspects, previous: hiddenAnywaySuspects)
        hiddenAnywaySuspects = suspects
        for bundleID in confirmed.subtracting(hiddenAnyway).sorted() {
            logger.notice("MenuBarAgent does not draw the item of visible application \(bundleID, privacy: .private(mask: .hash)), which the allowlist keeps; its frame lies on another item")
        }
        hiddenAnyway = confirmed
        let dropped = confirmedUnnameable.update(
            confirmed: confirmed,
            suspects: suspects,
            drawn: Set(drawn.compactMap(\.bundleID))
        )
        for bundleID in dropped.sorted() {
            logger.notice("Visible application \(bundleID, privacy: .private(mask: .hash)) is drawn clear of every other item again, so it counts as named")
        }
        refreshUnnameable()
        guard mayReadAgain, !suspects.subtracting(confirmed).isEmpty else {
            return
        }
        // Not awaited, so the rest of the settled read is not held up.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            await self?.checkHiddenAnyway(mayReadAgain: false)
        }
    }

    /// How many times an application's activation moved the active menu bar to another display
    /// and the notch cover was worked out at once. For diagnostics.
    @ObservationIgnored private(set) var notchRechecks = 0

    /// Works the notch cover out at once when the active menu bar moved to another display.
    ///
    /// Called after the item read that follows an application's activation (the menu bar
    /// moves with the active application). The notch cover and the relayout for a roomier
    /// display were otherwise worked out only after the next concealment change, which could
    /// be minutes later. Does nothing unless the display differs from the one of the last
    /// settled read: no timer, nothing at rest.
    func activeMenuBarMayHaveMoved() {
        guard
            let appState,
            !appState.systemActivityMonitor.isPaused,
            let lastActiveDisplay,
            let displayID = Bridging.getActiveMenuBarDisplayID(),
            displayID != lastActiveDisplay.id
        else {
            return
        }
        notchRechecks += 1
        logger.debug("The active menu bar moved to another display, checking the notch cover")
        Task { [weak self] in
            await self?.checkNotchCover()
        }
    }

    /// Keeps holzBar's icon out from under the notch, and lets MenuBarAgent lay the bar out
    /// again when it moves to a wider display with items folded.
    ///
    /// Runs after each settled read. While the icon lies under the notch of the active
    /// display, the nearest visible application right of it is concealed (one per read, until
    /// the icon is clear; Thaw #1195, #1153). When the active bar moves to a display without a
    /// notch or a wider one while the last read showed folded items, and the read there still
    /// shows items folded, concealment is released and applied again once, so the folded items
    /// come back (Thaw #1106).
    private func checkNotchCover() async {
        guard let screen = NSScreen.screenWithActiveMenuBar else {
            return
        }
        let displayID = screen.displayID
        let displayBounds = CGDisplayBounds(displayID)
        let items = await MenuBarItemProvider27.items()
        let chevronFrame = MenuBarItemProvider27.overflowButtonFrame()

        let previous = lastActiveDisplay
        lastActiveDisplay = (displayID, displayBounds.width, screen.hasNotch)
        let hadFoldedItems = lastReadHadFoldedItems
        lastReadHadFoldedItems = NotchCover27.showsFoldedItems(
            itemFrames: items.map(\.bounds),
            chevronFrame: chevronFrame,
            displayBounds: displayBounds
        )
        let change = NotchCover27.displayChange(
            previousID: previous?.id,
            currentID: displayID,
            previousWidth: previous?.width ?? 0,
            currentWidth: displayBounds.width,
            hasNotch: screen.hasNotch,
            notchConcealedEmpty: notchConcealed.isEmpty,
            hadFoldedItems: hadFoldedItems,
            hasFoldedItemsNow: lastReadHadFoldedItems,
            isConcealing: isConcealing
        )
        switch change {
        case .none:
            break
        case .recompute:
            notchConcealed.removeAll()
            update()
            return
        case .relayout:
            logger.notice("The bar moved to a roomier display with items folded, laying it out again")
            suspend(for: Self.settleAfterChange)
            return
        }

        guard
            screen.hasNotch,
            let notchSpan = StuckOverflow27.notchSpan(
                displayBounds: displayBounds,
                leftAreaWidth: screen.auxiliaryTopLeftArea?.width,
                rightAreaWidth: screen.auxiliaryTopRightArea?.width
            ),
            let icon = items.first(where: { $0.tag == .visibleControlItem && $0.bounds.width > 4 })
        else {
            return
        }
        if notchCoverDisplayID != displayID {
            notchConcealed.removeAll()
            notchCoverDisplayID = displayID
        }
        let concealedBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap { application -> String? in
            concealedPIDs.contains(application.processIdentifier) ? application.bundleIdentifier : nil
        })
        let visibleApps = items.compactMap { item -> NotchCover27.App? in
            guard item.isOnScreen, displayBounds.intersects(item.bounds), item.bounds.width > 4 else {
                return nil
            }
            return (bundleID: item.tag.namespace.description, frame: item.bounds)
        }
        let answer = NotchCover27.appsToConceal(
            iconFrame: icon.bounds,
            visibleApps: visibleApps,
            notchSpan: notchSpan,
            concealed: concealedBundleIDs.union(notchConcealed),
            ownBundleID: Constants.bundleIdentifier
        )
        guard let next = answer.first else {
            return
        }
        logger.notice("holzBar's icon is under the notch, concealing one more visible app for now")
        notchConcealed.insert(next)
        update()
    }

    /// Whether the notched bar looks stuck with items folded away and no way to reach them.
    ///
    /// Settings shows this; nothing acts on it. The cure measured so far is to relaunch the
    /// application whose item is missing, and which application that is cannot be told apart
    /// from the frames Accessibility keeps for items it no longer draws.
    private(set) var isOverflowStuck = false

    /// Notes whether concealment has left the notched bar's items folded with no overflow button.
    ///
    /// Seen twice on this machine (2026-09-29 and 2026-10-01), both times after holzBar restarted
    /// with the bar already crowded: macOS folds what does not fit beside the notch, concealing
    /// frees the room again, and the fold is not reconsidered — the "«" goes away with the items
    /// still behind it. Measured against that live state: neither a forced reflow
    /// nor restarting holzBar unfolds them, while relaunching the application whose item is missing
    /// does, at once.
    private func checkStuckOverflow() async {
        let items = await MenuBarItemProvider27.items()
        guard let screen = NSScreen.screenWithActiveMenuBar, screen.hasNotch else {
            isOverflowStuck = false
            return
        }
        let displayBounds = CGDisplayBounds(screen.displayID)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frames = items
            .filter { !concealedPIDs.contains($0.ownerPID) && $0.ownerPID != ownPID && displayBounds.intersects($0.bounds) }
            .map(\.bounds)
        let stuck = StuckOverflow27.isStuck(
            visibleItemFrames: frames,
            chevronFrame: MenuBarItemProvider27.overflowButtonFrame(),
            notchSpan: StuckOverflow27.notchSpan(
                displayBounds: displayBounds,
                leftAreaWidth: screen.auxiliaryTopLeftArea?.width,
                rightAreaWidth: screen.auxiliaryTopRightArea?.width
            )
        )
        guard stuck != isOverflowStuck else {
            return
        }
        isOverflowStuck = stuck
        if stuck {
            logger.notice("The notched bar looks stuck: items folded away with no overflow button")
        } else {
            logger.notice("The notched bar lays its items out again")
        }
    }

    /// What macOS 27's own overflow control does on the active bar, from the last read of the
    /// items. Read only: concealment never acts on it.
    private(set) var nativeOverflow = NativeOverflowReading27.unknown

    /// Works out the state of macOS 27's own overflow control from a read of the bar and keeps
    /// it, logging a change of the state.
    ///
    /// Makes no Accessibility call: the frames come from the read that is passed in and from
    /// the overflow button frame of the provider's last read.
    func noteNativeOverflow(items: [MenuBarItem], displayID: CGDirectDisplayID?) {
        guard
            let displayID,
            let screen = NSScreen.screens.first(where: { $0.displayID == displayID })
        else {
            store(nativeOverflow: .unknown)
            return
        }
        let displayBounds = CGDisplayBounds(displayID)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frames = items
            .filter { !concealedPIDs.contains($0.ownerPID) && $0.ownerPID != ownPID && displayBounds.intersects($0.bounds) }
            .map(\.bounds)
        let notchSpan = screen.hasNotch
            ? StuckOverflow27.notchSpan(
                displayBounds: displayBounds,
                leftAreaWidth: screen.auxiliaryTopLeftArea?.width,
                rightAreaWidth: screen.auxiliaryTopRightArea?.width
            )
            : nil
        let chevronFrame = MenuBarItemProvider27.overflowButtonFrame().flatMap { displayBounds.intersects($0) ? $0 : nil }
        store(nativeOverflow: NativeOverflowReading27(
            state: NativeOverflowState27.derive(chevronFrame: chevronFrame, itemFrames: frames, notchSpan: notchSpan),
            displayID: displayID,
            notchSpan: notchSpan
        ))
    }

    /// Derives the state again from a fresh read, for the places that show or use it, at their
    /// own event (Copy Diagnostics and the Shelf opening, the concealer's settled read). The
    /// provider answers from a read finished under 120 ms ago or reads the bar on its own
    /// queue. No timer and no delay.
    func refreshNativeOverflow() async {
        let displayID = Bridging.getActiveMenuBarDisplayID()
        noteNativeOverflow(items: await MenuBarItemProvider27.items(), displayID: displayID)
    }

    /// Keeps a reading when it differs from the current one, and logs a change of the state.
    private func store(nativeOverflow reading: NativeOverflowReading27) {
        guard reading != nativeOverflow else {
            return
        }
        let changed = reading.state != nativeOverflow.state
        nativeOverflow = reading
        if changed {
            logger.info("macOS 27 overflow: \(reading.state.rawValue, privacy: .public)")
        }
    }

    /// Releases every assertion for a moment, so a click can reach a system item.
    func suspend(for duration: Duration) {
        let deadline = suspensionDeadline(for: duration)
        let owner = beginSuspension(until: deadline)
        isConcealing = false
        concealedPIDs.removeAll()
        stateGeneration += 1
        let previous = applyTask
        applyTask = Task { [weak self, controller] in
            _ = await previous?.value
            controller.releaseAll()
            self?.lastChangeAt = .now
            return true
        }
        scheduleEndOfSuspension(at: deadline, owner: owner)
    }

    /// Releases every assertion and returns once that has actually happened.
    ///
    /// Releasing goes through MenuBarAgent and queues behind whatever concealment change came
    /// before it. A click replayed on a timer could therefore arrive while the assertion was
    /// still live, and MenuBarAgent ignores those — which is why a click on the clock sometimes
    /// did nothing and worked on the second try.
    func suspendReleased(for duration: Duration) async {
        let owner = beginSuspension(until: suspensionDeadline(for: duration))
        isConcealing = false
        concealedPIDs.removeAll()
        stateGeneration += 1
        // Until the release is done no update may queue behind it, also once the deadline above
        // has passed while the release waited for the change before it.
        pendingReleases += 1
        let previous = applyTask
        let release = Task { [controller] in
            _ = await previous?.value
            controller.releaseAll()
            return true
        }
        applyTask = release
        _ = await release.value
        pendingReleases -= 1
        lastChangeAt = .now
        // The duration counts from the release, which can queue behind a change before it. A
        // suspension begun meanwhile, or an early end, owns the deadline now.
        guard suspensionOwner == owner else {
            // An early end asked for an update while the release was pending; no suspension
            // is left to make it.
            if suspendedUntil == nil, !isReleasePending {
                update()
            }
            return
        }
        let deadline = suspensionDeadline(for: duration)
        suspendedUntil = deadline
        scheduleEndOfSuspension(at: deadline, owner: owner)
    }

    /// When a suspension for the given duration ends: never before the one under way, so a
    /// short suspension (a bridged click's) cannot cut a longer one (a relayout's) short.
    private func suspensionDeadline(for duration: Duration) -> ContinuousClock.Instant {
        let deadline = ContinuousClock.now + duration
        guard let suspendedUntil else {
            return deadline
        }
        return max(suspendedUntil, deadline)
    }

    /// Makes a new suspension the owner of the deadline, which it never brings forward.
    private func beginSuspension(until deadline: ContinuousClock.Instant) -> Int {
        suspensionOwner += 1
        suspendedUntil = deadline
        updateSuspendedConcealment { $0.begin(isConcealing: isConcealing) }
        return suspensionOwner
    }

    /// Changes ``suspendedConcealment``; an unchanged value is not assigned, so nothing
    /// observes it.
    private func updateSuspendedConcealment(_ change: (inout SuspendedConcealment) -> Void) {
        var updated = suspendedConcealment
        change(&updated)
        if updated != suspendedConcealment {
            suspendedConcealment = updated
        }
    }

    /// Puts concealment back at the deadline, unless a later suspension or an early end owns it.
    private func scheduleEndOfSuspension(at deadline: ContinuousClock.Instant, owner: Int) {
        Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard let self, suspensionOwner == owner else {
                return
            }
            suspendedUntil = nil
            // Within the same turn as the update, so observers see concealment go on again
            // without a gap.
            updateSuspendedConcealment { $0.end() }
            update()
        }
    }

    /// Puts concealment back before the suspension would have run out.
    func endSuspension() {
        guard suspendedUntil != nil else {
            return
        }
        suspensionOwner += 1
        suspendedUntil = nil
        updateSuspendedConcealment { $0.end() }
        update()
    }

    /// How much of the bar's movement is still to come after the last concealment change
    /// landed. A change still on its way is waited for with ``waitForPendingApplies()`` first.
    ///
    /// Work that runs while MenuBarAgent animates the bar lands on top of that animation:
    /// revealing the hidden items set off four overlapping display captures of 260–290 ms
    /// each and six Accessibility sweeps in little over a second (measured 2026-09-16), and
    /// the animation stuttered. Heavy work waits this out.
    func timeUntilSettled() -> Duration? {
        let settleAt = lastChangeAt + Self.settleAfterChange
        let now = ContinuousClock.now
        return now < settleAt ? settleAt - now : nil
    }

    /// Shows applications for a moment, to click or photograph their items.
    /// Every call must be balanced by ``endTemporaryShow(bundleIDs:)``.
    ///
    /// The whole set is shown in one change. Shown one at a time, each call re-applied
    /// concealment and MenuBarAgent animated the bar again, so photographing ten items meant
    /// ten reflows in a row and the capture caught the items in mid-fade: a faint glyph in a
    /// wide haze of bar that the background removal could not account for (measured
    /// 2026-09-17: those tiles held 1.6–2.3 % opaque pixels against 21–26 % faint ones, where
    /// an item photographed while it stood still holds 5–20 % against 3–9 %).
    func showTemporarily(bundleIDs: some Collection<String>) {
        guard !bundleIDs.isEmpty else {
            return
        }
        for bundleID in bundleIDs {
            temporarilyShown[bundleID, default: 0] += 1
        }
        update()
    }

    /// Ends one ``showTemporarily(bundleIDs:)``.
    func endTemporaryShow(bundleIDs: some Collection<String>) {
        guard !bundleIDs.isEmpty else {
            return
        }
        for bundleID in bundleIDs {
            guard let count = temporarilyShown[bundleID] else {
                continue
            }
            temporarilyShown[bundleID] = count > 1 ? count - 1 : nil
        }
        update()
    }

    /// Shows an application for a moment, to click or photograph its item.
    /// Every call must be balanced by ``endTemporaryShow(bundleID:)``.
    func showTemporarily(bundleID: String) {
        showTemporarily(bundleIDs: CollectionOfOne(bundleID))
    }

    /// Shows an application for a moment and returns once MenuBarAgent applied the change that
    /// shows it, to click or photograph its item where it is drawn.
    /// Every call must be balanced by ``endTemporaryShow(bundleID:)``, whatever it returns.
    ///
    /// The item's frame is where it was last drawn until the change lands, and another item or
    /// the clock may stand there by then.
    ///
    /// - Returns: Whether the change landed: `false` when concealment is paused or unavailable,
    ///   the apply failed, or it took longer than 3 s.
    func showTemporarily(bundleID: String) async -> Bool {
        temporarilyShown[bundleID, default: 0] += 1
        let carrying = applyLedger.nextApply
        guard applyChanges() else {
            return false
        }
        return await waitForApply(carrying)
    }

    /// Ends one ``showTemporarily(bundleID:)``.
    func endTemporaryShow(bundleID: String) {
        endTemporaryShow(bundleIDs: CollectionOfOne(bundleID))
    }

    /// Releases every concealment and returns once MenuBarAgent applied the change, so the items
    /// of applications it cannot name (``UnnameableApps27``) are drawn where they can be clicked
    /// or photographed.
    ///
    /// Use it only through ``ReleaseHold27/withHold(begin:end:body:)``, which ends the hold on
    /// every path. While a hold lasts every hidden item is drawn, which is the accepted cost; it
    /// is kept as short as the menu stays open. Holds nest: concealment returns when the last
    /// one ends.
    ///
    /// - Returns: Whether the change landed: `false` when concealment is paused or unavailable,
    ///   the apply failed, or it took longer than 3 s. The hold is taken either way.
    func holdReleased() async -> Bool {
        releaseHold.begin()
        isHoldingRelease = true
        let carrying = applyLedger.nextApply
        guard applyChanges() else {
            return false
        }
        return await waitForApply(carrying)
    }

    /// Ends one ``holdReleased()``; concealment returns with the last one.
    func endHoldReleased() {
        guard releaseHold.end() else {
            logger.fault("A release-all hold was ended that was never taken")
            return
        }
        isHoldingRelease = releaseHold.isHeld
        update()
    }

    /// Whether MenuBarAgent cannot name the application's items (``UnnameableApps27``): it runs
    /// from outside `/Applications` and `/System`, or ``HiddenAnyway27`` confirmed it.
    /// An application without a bundle identifier never is: holzBar does not read its items.
    func isUnnameable(_ app: NSRunningApplication?) -> Bool {
        guard let app, let bundleID = app.bundleIdentifier else {
            return false
        }
        return confirmedUnnameable.bundleIDs.contains(bundleID)
            || UnnameableApps27.isUnnameable(bundleID: bundleID, bundlePath: UnnameableApps27.rulePath(of: app.bundleURL))
    }

    /// Puts applications that holzBar has not seen before into the section chosen
    /// in the settings (jordanbaird/Ice#6, jordanbaird/Ice#767).
    ///
    /// An application missing from the saved layout is visible. holzBar remembers
    /// every application it has seen on the bar or in the layout, so only new ones are
    /// placed, and the first run only records what is there.
    func placeNewApplications(items: [MenuBarItem]) {
        // Nothing is placed, recorded or asked while the menu bar is not managed.
        guard let appState, appState.settings.general.managesMenuBar else {
            return
        }
        let bundleIDs = Set(items.compactMap { item -> String? in
            // A widget has no bundle to place (its key is ``MenuBarItem/layoutKey27``): a new
            // one has no entry in the layout and is therefore visible. holzBar's own bundle has
            // no section either.
            guard
                item.canBeHidden,
                !item.isSystemClone,
                !item.isControlItem,
                !item.isOwnArrangedItem,
                let bundleID = item.sourceApplication?.bundleIdentifier,
                isApplicationKey(bundleID)
            else {
                return nil
            }
            return bundleID
        })
        let saved = savedLayout
        guard let stored = Defaults.array(forKey: .knownApplications27) as? [String] else {
            // The first run records what is there, on the bar and in the layout, and places nothing.
            let known = bundleIDs.union(saved.keys.filter(isApplicationKey))
            Defaults.set(known.sorted(), forKey: .knownApplications27)
            return
        }
        let newBundleIDs = SectionLayout27.newApplications(bundleIDs: bundleIDs, known: Set(stored), saved: saved)
        // Every application read becomes known, also one with a layout entry, which is not new
        // now but would be once it is moved to Visible.
        recordKnownApplications(bundleIDs)

        guard !newBundleIDs.isEmpty else {
            return
        }
        // The question is asked later; the placement below applies at once.
        if appState.settings.advanced.asksWhereNewAppGoes {
            appState.newAppQuestions27.noteNewApplications(newBundleIDs)
        }
        guard
            var name = appState.settings.advanced.newItemsPlacement.section,
            name != .visible
        else {
            // The live allowlist was built before the new application ran, so its item is
            // concealed from birth while anything is hidden. One update allows it.
            if isConcealing {
                lateAllowlistRefreshes += 1
                logger.debug("New applications read while concealing, refreshing the allowlist (\(self.lateAllowlistRefreshes, privacy: .public) so far)")
                update()
            }
            return
        }
        if name == .alwaysHidden && !appState.settings.advanced.enableAlwaysHiddenSection {
            name = .hidden
        }
        var layout = saved
        for bundleID in newBundleIDs {
            layout = SectionLayout27.settingSection(MacOS27Section(name), for: bundleID, in: layout)
            logger.notice("Placed new application \(bundleID, privacy: .private(mask: .hash)) in \(name.logString, privacy: .public)")
        }
        store(layout)
        update()
    }

    /// Whether the bar draws the items of a section right now: the visible section always, the
    /// hidden one while it is revealed, the always-hidden one while everything is.
    ///
    /// It is the state the concealment follows (`revealState`), so a widget, which holzBar hides
    /// itself because it cannot conceal its own items, is drawn exactly when the items beside it
    /// are. It reads only observable state, so a loop can observe it.
    func reveals(_ section: MacOS27Section) -> Bool {
        guard let appState else {
            return true
        }
        let state = revealState(appState)
        switch section {
        case .visible: return true
        case .hidden: return state != .allHidden
        case .alwaysHidden: return state == .allRevealed
        }
    }

    /// Takes a key out of the saved layout, for a widget that is deleted: its key is no
    /// application's, so nothing else would ever remove it.
    func removeSection(forKey key: String) {
        guard savedLayout[key] != nil else {
            return
        }
        setSection(.visible, for: key)
    }

    /// The section of an application in the saved layout; visible when it has none.
    func section(forKey key: String) -> MacOS27Section {
        savedLayout[key] ?? .visible
    }

    /// Moves an application to a section of the saved layout and applies it.
    func setSection(_ section: MacOS27Section, for bundleID: String) {
        setSections([bundleID: section])
    }

    /// Moves applications to sections of the saved layout in one pass: the layout is stored
    /// once and applied once, however many applications move.
    func setSections(_ sections: [String: MacOS27Section]) {
        var updated = savedLayout
        var changed = false
        for (bundleID, section) in sections.sorted(by: { $0.key < $1.key }) {
            // holzBar's own bundle has no section: it would conceal holzBar's own icon and dividers.
            guard !OwnBundle.matches(bundleID, bundleIdentifier: Constants.bundleIdentifier) else {
                continue
            }
            updated = SectionLayout27.settingSection(section, for: bundleID, in: updated)
            changed = true
        }
        guard changed else {
            return
        }
        store(updated)
        update()
        Task { [weak self] in
            await self?.appState?.itemManager.cacheItemsRegardless()
        }
    }

    /// Writes the sections the bar still holds from before macOS 27 into the saved layout, once.
    ///
    /// Nothing recorded them before: an item's section was where it sat between holzBar's dividers.
    /// On 27 that order no longer means anything, and an application missing from the layout is
    /// visible, so without this an upgrade left holzBar hiding nothing until the whole layout was
    /// rebuilt by hand — reported on jordanbaird/Ice#1006, and the likeliest reading of several
    /// of the original Ice's "hides nothing on 27" issues.
    ///
    /// The bar is read once, the first time it can be: a user who has arranged a layout of their
    /// own keeps it, and a bar whose order macOS 27 has already rearranged is left alone (see
    /// ``SectionLayout27/seededLayout(items:hiddenControlItem:alwaysHiddenControlItem:)``).
    func seedLayoutIfNeeded(items: [MenuBarItem]) {
        // The sections saved by identity before macOS 27 come first: they do not depend on what
        // macOS 27 did to the bar, so an upgrade keeps hiding what it hid.
        if
            !Defaults.bool(forKey: .macOS27LayoutSeeded),
            savedLayout.isEmpty,
            let saved = SectionLayout27.seededLayout(
                itemSections: Defaults.dictionary(forKey: .itemSections) as? [String: Int] ?? [:]
            )
        {
            Defaults.set(true, forKey: .macOS27LayoutSeeded)
            store(saved)
            logger.notice("Took the macOS 27 layout from the sections saved before macOS 27")
            update()
            return
        }
        guard
            !Defaults.bool(forKey: .macOS27LayoutSeeded),
            savedLayout.isEmpty,
            !isConcealing,
            let hiddenControlItem = items.first(where: { $0.tag == .hiddenControlItem })
        else {
            return
        }
        // Once the bar can be read, this runs whatever it says: a bar that says nothing is still
        // an answer, and asking it again later would risk reading one holzBar itself had concealed.
        Defaults.set(true, forKey: .macOS27LayoutSeeded)
        let alwaysHiddenControlItem = items.first { $0.tag == .alwaysHiddenControlItem }
        let managed = items.compactMap { item -> (bundleID: String, bounds: CGRect)? in
            guard
                item.canBeHidden,
                !item.isSystemClone,
                !item.isControlItem,
                !item.isOwnArrangedItem,
                let bundleID = item.sourceApplication?.bundleIdentifier
            else {
                return nil
            }
            return (bundleID, item.bounds)
        }
        guard let seeded = SectionLayout27.seededLayout(
            items: managed,
            hiddenControlItem: hiddenControlItem.bounds,
            alwaysHiddenControlItem: alwaysHiddenControlItem?.bounds
        ) else {
            logger.notice("The bar's order says nothing about sections, so the macOS 27 layout stays empty")
            return
        }
        store(seeded)
        let described = seeded
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.rawValue)" }
            .joined(separator: " ")
        logger.notice("Took the macOS 27 layout from the order on the bar: \(described, privacy: .private(mask: .hash))")
        update()
    }

    /// Builds the item cache from the saved layout rather than the order on the bar.
    func cacheFromSavedLayout(items: [MenuBarItem], displayID: CGDirectDisplayID?) -> MenuBarItemManager.ItemCache {
        var cache = MenuBarItemManager.ItemCache(displayID: displayID)
        let layout = savedLayout
        for item in items.sorted(by: { $0.bounds.minX < $1.bounds.minX }) where item.canBeHidden && !item.isSystemClone {
            if item.isControlItem {
                if item.tag == .visibleControlItem {
                    cache[.visible].append(item)
                }
                continue
            }
            // A widget is looked up under its own key, an application under its bundle.
            switch layout[item.layoutKey27 ?? ""] ?? .visible {
            case .visible: cache[.visible].append(item)
            case .hidden: cache[.hidden].append(item)
            case .alwaysHidden: cache[.alwaysHidden].append(item)
            }
        }
        return cache
    }

    // MARK: Private

    /// What the concealment follows: everything while Menu Bar Layout is open, otherwise the
    /// sections' states on the bar (``RevealState27/decide(layoutPaneOpen:hiddenShownOnBar:alwaysHiddenShownOnBar:alwaysHiddenEnabled:)``).
    /// ``ItemReorderer27`` runs only while this is ``RevealState27/allRevealed``.
    ///
    /// While the holzBar Shelf shows the hidden items, their control items hide the sections, so
    /// the bar stays concealed wherever the pointer is. Neither the Shelf setting nor
    /// `MenuBarSection.isHidden` is read here: both depend on the display under the pointer.
    /// Reads only observable state, so ``reveals(_:)`` can be observed.
    func revealState(_ appState: AppState) -> RevealState27 {
        let navigation = appState.navigationState
        // Everything is drawn while the layout window is open, so every item can be photographed.
        let layoutPaneOpen = navigation.isSettingsPresented && navigation.settingsNavigationIdentifier == .menuBarLayout
        let manager = appState.menuBarManager
        let hidden = manager.section(withName: .hidden)
        let alwaysHidden = manager.section(withName: .alwaysHidden)
        return RevealState27.decide(
            layoutPaneOpen: layoutPaneOpen,
            hiddenShownOnBar: hidden?.controlItem.state == .showSection,
            alwaysHiddenShownOnBar: alwaysHidden?.controlItem.state == .showSection,
            alwaysHiddenEnabled: alwaysHidden?.isEnabled ?? false
        )
    }
}

extension MacOS27Section {
    init(_ name: MenuBarSection.Name) {
        switch name {
        case .visible: self = .visible
        case .hidden: self = .hidden
        case .alwaysHidden: self = .alwaysHidden
        }
    }
}

extension UnnameableApps27 {
    /// The path of a bundle for ``isUnnameable(bundleID:bundlePath:)``, with symlinks resolved:
    /// an application reached through `/Applications/Agent.app -> /opt/vendor/Agent.app` runs
    /// from where the link points. Reads the disk, so it stays out of the pure rule.
    nonisolated static func rulePath(of bundleURL: URL?) -> String? {
        bundleURL?.resolvingSymlinksInPath().path(percentEncoded: false)
    }
}
