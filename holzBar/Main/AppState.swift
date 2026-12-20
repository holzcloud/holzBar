//
//  AppState.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Observation
import OSLog
import SwiftUI

/// The model for app-wide state.
@MainActor
@Observable
final class AppState {
    /// The app's state, for code macOS runs outside holzBar's views and delegate, such as
    /// the Shortcuts actions (`HolzBarIntents.swift`).
    ///
    /// SwiftUI's application delegate adaptor puts its own object in `NSApp.delegate`, so
    /// the app delegate cannot be reached from there.
    static weak var current: AppState?

    /// Information for the active space.
    private(set) var activeSpace = SpaceInfo.activeSpace()

    /// A Boolean value that indicates whether the user is dragging a menu bar item.
    var isDraggingMenuBarItem: Bool {
        hidEventManager.isDraggingMenuBarItem
    }

    /// Whether the arrangement may be changed from the Layout pane. Not while the first read and
    /// the restore of the launch run: the arrangement an undo goes back to is not read yet, and
    /// a move would race the restore.
    var canEditLayout: Bool {
        itemManager.isLaunchWorkDone
    }

    /// Model for the app's settings.
    let settings = AppSettings()

    /// Model for the app's permissions.
    let permissions = AppPermissions()

    /// Model for app-wide navigation.
    let navigationState = AppNavigationState()

    /// Manager for the state of the menu bar.
    let menuBarManager = MenuBarManager()

    /// Manager for the menu bar's appearance.
    let appearanceManager = MenuBarAppearanceManager()

    /// Manager for menu bar item spacing.
    let spacingManager = MenuBarItemSpacingManager()

    /// Manager for menu bar items.
    let itemManager = MenuBarItemManager()

    /// Global cache for menu bar item images.
    let imageCache = MenuBarItemImageCache()

    /// Images of the user's choice for items, and app icons where there is no picture.
    let itemIconStore = ItemIconStore()

    /// Manager for input events received by the app.
    let hidEventManager = HIDEventManager()

    /// The frame of the application menu on each display, read off the main thread.
    let applicationMenuFrames = ApplicationMenuFrames()

    /// Whether the Mac is in use (screen lock, sleep, session) and when the bar has settled.
    let systemActivityMonitor = SystemActivityMonitor()

    /// Saved layout profiles.
    let profiles = LayoutProfiles()

    /// The local connection of the access for AI assistants. It exists only while its switch is
    /// on (``localAccessSwitchDidChange()``).
    let localAccessServer = LocalAccessServer()

    /// Groups of menu bar items behind icons of their own.
    let itemGroups = MenuBarItemGroups()

    /// Empty menu bar items that add space between others.
    let spacers = MenuBarSpacers()

    /// Which optional modules the user has switched on.
    let modules = ModuleStore()

    /// The one shared monitor of the system readouts: it measures only for the consumers that
    /// are registered, and nothing while there are none.
    let systemMonitor = SystemMonitor()

    /// The connected devices and their battery levels for the Devices list and the hub's
    /// Accessories tab: one reader and one Bluetooth monitor, consumer-counted, and nothing
    /// while no surface shows them.
    let connectedDevices = ConnectedDevicesService()

    /// The System alerts module: the one background consumer of the shared monitor and the alerts
    /// it raises as live activities. It lives without the Notch hub and holds nothing while the
    /// module or every rule is off.
    let systemAlerts = ThresholdAlertsManager()

    /// Software dimming of external displays: one dark overlay window per dimmed display, kept
    /// only while the Notch hub and Display controls are on and a level is above 0.
    let softwareDimmer = SoftwareDimmer()

    /// The one DDC bus that Display controls and the brightness keys of the Indicators share, so
    /// that two transfers to a monitor can never interleave. It is held weakly:
    /// each user keeps its own strong reference while its part runs and drops it when the part
    /// goes off, and the bus is gone when the last one lets go.
    @ObservationIgnored private weak var sharedBus: DDCBus?

    /// Menu bar items of the user's own: text from built-in sources and Shortcut buttons.
    let widgets = MenuBarWidgets()

    /// The Apple Items module: hidden system items (macOS 27).
    let appleItems = AppleItems()

    /// The Dock badges module: the apps in the Dock to choose from (Preview).
    let dockBadges = DockBadges()

    /// The Notch hub: a panel at the notch for the modules the user switches on (Preview).
    let notchHub = NotchHubController()

    /// The lock that asks for Touch ID or the password before hidden items are shown.
    let hiddenItemsLock = HiddenItemsLock()

    /// The drawing behind the Menu Bar Layout pane: changes wait for Apply.
    let layoutEditor = LayoutEditor()

    /// The undo history of the layout: every change can be taken back.
    let layoutUndo = LayoutUndo()

    /// The history of the layout: snapshots to go back to.
    let snapshots = LayoutSnapshots()

    /// The automation rules: "when this is true, do that".
    let automation = AutomationManager()

    /// The counters of the usage suggestions, which run only when the user turns them on.
    let usage = UsageStore()

    /// What the search remembers of the items opened from it, so they come first.
    let searchOpens = SearchOpensStore()

    /// Shows the items marked "Show When It Changes" for a moment when they change.
    let itemChangeWatcher = ItemChangeWatcher()

    /// The action that opens holzBar's windows, handed over by its scenes.
    @ObservationIgnored private var openWindowAction: OpenWindowAction?

    /// The action that dismisses holzBar's windows, handed over by its scenes.
    @ObservationIgnored private var dismissWindowAction: DismissWindowAction?

    /// Window requests made before the scenes handed over their actions, in order.
    @ObservationIgnored private var pendingWindowRequests: [(id: HolzBarWindowIdentifier, opens: Bool)] = []

    /// Storage for ``concealer27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var concealer27Storage: AnyObject?

    /// Hides menu bar items on macOS 27.
    @available(macOS 27.0, *)
    var concealer27: Concealer27 {
        if let concealer = concealer27Storage as? Concealer27 {
            return concealer
        }
        let concealer = Concealer27()
        concealer27Storage = concealer
        return concealer
    }

    /// Storage for ``commandDragSection27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var commandDragSection27Storage: AnyObject?

    /// Sets an application's section from a Command-drag across holzBar's icon on macOS 27.
    @available(macOS 27.0, *)
    var commandDragSection27: CommandDragSection27 {
        if let section = commandDragSection27Storage as? CommandDragSection27 {
            return section
        }
        let section = CommandDragSection27(appState: self)
        commandDragSection27Storage = section
        return section
    }

    /// Storage for ``makeRoom27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var makeRoomStorage: AnyObject?

    /// Says when the apps in the Visible section do not fit the menu bar, and moves some to Hidden.
    @available(macOS 27.0, *)
    var makeRoom27: MakeRoom27 {
        if let makeRoom = makeRoomStorage as? MakeRoom27 {
            return makeRoom
        }
        let makeRoom = MakeRoom27(appState: self)
        makeRoomStorage = makeRoom
        return makeRoom
    }

    /// Storage for ``overflowAutoMove27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var overflowAutoMove27Storage: AnyObject?

    /// Whether the setup got far enough for Automatic and the restore of the saved order to start;
    /// the values loaded from the stored settings before that must not start them.
    @ObservationIgnored private var mayStartAutomaticMove = false

    /// Moves apps to Hidden by itself when macOS 27 folds them, in the mode Automatic; created on
    /// first use.
    @available(macOS 27.0, *)
    var overflowAutoMove27: OverflowAutoMove27 {
        if let automatic = overflowAutoMove27Storage as? OverflowAutoMove27 {
            return automatic
        }
        let automatic = OverflowAutoMove27(appState: self)
        overflowAutoMove27Storage = automatic
        return automatic
    }

    /// Automatic when it exists; reading it never creates it, so in Off and Ask there is none.
    @available(macOS 27.0, *)
    var existingOverflowAutoMove27: OverflowAutoMove27? {
        overflowAutoMove27Storage as? OverflowAutoMove27
    }

    /// "When the menu bar is full" changed, or the setup finished: Automatic runs only in the mode
    /// Automatic, and an existing one stops in any other.
    func makeRoomModeDidChange() {
        guard #available(macOS 27.0, *), mayStartAutomaticMove else {
            return
        }
        if settings.advanced.makeRoomMode == .automatic, settings.general.managesMenuBar {
            overflowAutoMove27.start()
        } else {
            existingOverflowAutoMove27?.stop()
        }
    }

    /// Storage for ``orderRestore27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var orderRestore27Storage: AnyObject?

    /// Puts the items back in the saved order; created when the setting turns on (or at the
    /// setup with it on) and the menu bar is managed.
    @available(macOS 27.0, *)
    var orderRestore27: OrderRestore27 {
        if let restore = orderRestore27Storage as? OrderRestore27 {
            return restore
        }
        let restore = OrderRestore27(appState: self)
        orderRestore27Storage = restore
        return restore
    }

    /// The restore of the saved order when it exists; reading it never creates it, so with the
    /// setting off there is none.
    @available(macOS 27.0, *)
    var existingOrderRestore27: OrderRestore27? {
        orderRestore27Storage as? OrderRestore27
    }

    /// The setting that puts items back in their saved order, or the switch of the menu bar
    /// management, changed, or the setup finished: the restore runs only with both on, and an
    /// existing one stops (and forgets its counts) otherwise.
    func orderRestoreDidChange() {
        guard #available(macOS 27.0, *), mayStartAutomaticMove else {
            return
        }
        if settings.general.restoresItemOrder, settings.general.managesMenuBar {
            orderRestore27.start()
        } else {
            existingOrderRestore27?.stop()
        }
    }

    /// Storage for ``notShownList27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var notShownList27Storage: AnyObject?

    /// The apps macOS 27 does not show in the menu bar; it runs only while Layout is open.
    @available(macOS 27.0, *)
    var notShownList27: NotShownList27 {
        if let list = notShownList27Storage as? NotShownList27 {
            return list
        }
        let list = NotShownList27(appState: self)
        notShownList27Storage = list
        return list
    }

    /// Storage for ``newAppQuestions27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var newAppQuestions27Storage: AnyObject?

    /// Asks where an app that macOS 27 shows for the first time should go; created on first use.
    /// Only an event creates it (the switch turning on, the launch with the switch on, a new app),
    /// never a view: views read ``existingNewAppQuestions27``.
    @available(macOS 27.0, *)
    var newAppQuestions27: NewAppQuestions27 {
        if let questions = newAppQuestions27Storage as? NewAppQuestions27 {
            return questions
        }
        let questions = NewAppQuestions27(appState: self)
        newAppQuestions27Storage = questions
        questions.restoreWaitingQuestions()
        return questions
    }

    /// The new-app question when it exists; reading it never creates it, so with the switch off
    /// there is none.
    @available(macOS 27.0, *)
    var existingNewAppQuestions27: NewAppQuestions27? {
        newAppQuestions27Storage as? NewAppQuestions27
    }

    /// Storage for ``standInItems27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var standInItems27Storage: AnyObject?

    /// Draws the stand-in icons of apps macOS 27 hides anyway.
    @available(macOS 27.0, *)
    var standInItems27: StandInItems27 {
        if let items = standInItems27Storage as? StandInItems27 {
            return items
        }
        let items = StandInItems27(appState: self)
        standInItems27Storage = items
        return items
    }

    /// The frames of the stand-in icons that are drawn, for the hit test of macOS 27. Nothing is
    /// created for it: empty before macOS 27 and until the stand-ins were set up.
    func standInFrames27() -> [CGRect] {
        guard #available(macOS 27.0, *) else {
            return []
        }
        return (standInItems27Storage as? StandInItems27)?.hitTestFrames ?? []
    }

    /// The shared DDC bus, created when the first user asks for it and while any user holds it.
    /// It carries no private API of its own: the bus is the existing
    /// ``DDCBus``, which calls ``IOAVServiceBridge`` only.
    func ddcBus() -> DDCBus {
        if let sharedBus {
            return sharedBus
        }
        let bus = DDCBus()
        sharedBus = bus
        return bus
    }

    /// Passes a mouse release on to a Command-drag that is armed. Nothing is created for it: a
    /// Command-drag exists only once a press was armed.
    func commandDragReleased(_ event: NSEvent) {
        guard #available(macOS 27.0, *) else {
            return
        }
        (commandDragSection27Storage as? CommandDragSection27)?.released(event)
    }

    /// Whether a Command-press is armed and waits for its release.
    var commandDragIsArmed: Bool {
        guard #available(macOS 27.0, *) else {
            return false
        }
        return (commandDragSection27Storage as? CommandDragSection27)?.hasArmedPress ?? false
    }

    /// Forgets an armed Command-drag and stops its settle task, when the monitors stop.
    func cancelCommandDrag() {
        guard #available(macOS 27.0, *) else {
            return
        }
        (commandDragSection27Storage as? CommandDragSection27)?.cancel()
    }

    /// Storage for ``captureActivityMonitor27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var captureActivityMonitor27Storage: AnyObject?

    /// Follows whether another app uses the microphone or a camera on macOS 27.
    @available(macOS 27.0, *)
    var captureActivityMonitor27: CaptureActivityMonitor27 {
        if let monitor = captureActivityMonitor27Storage as? CaptureActivityMonitor27 {
            return monitor
        }
        let monitor = CaptureActivityMonitor27()
        captureActivityMonitor27Storage = monitor
        return monitor
    }

    /// What holzBar's icon shows while another app records on macOS 27, where Control Centre's
    /// indicator is not drawn while holzBar hides items.
    ///
    /// Reads only observed state and has no early return, so an observation started before the
    /// monitor's setup still follows every input. Follows concealment through the suspensions
    /// of a bridged click, so the badge and the icon carrying it stay while a system item opens.
    @available(macOS 27.0, *)
    var captureBadge27: CaptureBadge? {
        let activity = captureActivityMonitor27.activity
        return CaptureIndicator.badge(
            isEnabled: settings.general.holzBarIconShowsCaptureDot,
            isConcealing: concealer27.concealsThroughSuspensions,
            isMicrophoneInUse: activity.isMicrophoneInUse,
            isCameraInUse: activity.isCameraInUse
        )
    }

    /// Storage for ``itemImageStore27``, typed loosely so the property exists on every macOS.
    @ObservationIgnored private var itemImageStore27Storage: AnyObject?

    /// Images of menu bar items on macOS 27.
    @available(macOS 27.0, *)
    var itemImageStore27: ItemImageStore27 {
        if let store = itemImageStore27Storage as? ItemImageStore27 {
            return store
        }
        let store = ItemImageStore27()
        itemImageStore27Storage = store
        return store
    }

    /// Observers of other models, kept for the app's lifetime.
    @ObservationIgnored private var observers = [ObservationLoop]()

    /// Tasks that observe notifications, kept for the app's lifetime.
    @ObservationIgnored private var observerTasks = [Task<Void, Never>]()

    /// The wait for Accessibility that turns the menu bar manager on once it is granted.
    @ObservationIgnored private var turnOnTask: Task<Void, Never>?

    /// Key-value observers, kept for the app's lifetime.
    @ObservationIgnored private var keyValueObservations = [NSKeyValueObservation]()

    /// The click monitor for the active space, while it is needed.
    @ObservationIgnored private var spaceClickMonitor: EventMonitor?

    /// Logger for the app state.
    @ObservationIgnored private let logger = Logger(category: "AppState")

    /// Whether this launch is the first one of a new install, read by the app delegate before
    /// the settings of Ice are imported. The What's New window stays closed then.
    @ObservationIgnored var isFreshInstall = false

    /// Whether this launch took over the settings of Ice. Only this launch knows it; the
    /// onboarding and the tidy-up suggestion are kept from such a Mac by their own flags.
    @ObservationIgnored var didImportPreviousSettings = false

    /// Whether the setup finished: before, the settings and items are not loaded yet.
    @ObservationIgnored private(set) var isSetUp = false

    /// The launch interval, begun by the app delegate and ended when the setup finished.
    @ObservationIgnored var launchSignpost: Signposts.Interval?

    /// The interval from a request for Settings until its window is visible.
    @ObservationIgnored var settingsSignpost: Signposts.Interval?

    /// Whether the setup was started: before, also after the permissions were granted
    /// until the user continues, the stored settings are not loaded.
    @ObservationIgnored private var hasStartedSetup = false

    /// Async setup actions, run once on first access.
    @ObservationIgnored private lazy var setupTask = Task { @MainActor in
        permissions.stopAllChecks()

        // What everything else stands on.
        Signposts.measure("setup.osUpgrade") { applyOSUpgrade() }
        Signposts.measure("setup.settings") { settings.performSetup(with: self) }
        Signposts.measure("setup.activityMonitor") { systemActivityMonitor.performSetup() }
        Signposts.measure("setup.applicationMenuFrames") { applicationMenuFrames.performSetup() }
        Signposts.measure("setup.menuBarManager") { menuBarManager.performSetup(with: self) }
        // Before anything that can show items: the screen lock and sleep end the lock's grace
        // period only once it observes them.
        Signposts.measure("setup.hiddenItemsLock") { hiddenItemsLock.performSetup(with: self) }

        // The source-PID cache on macOS 26, the synthetic bounds on macOS 27.
        let backendSignpost = Signposts.begin("setup.backend")
        await MenuBarBackends.current.performSetup()
        Signposts.end(backendSignpost)

        Signposts.measure("setup.appearance") { appearanceManager.performSetup(with: self) }
        Signposts.measure("setup.hidEvents") { hidEventManager.performSetup(with: self) }
        if #available(macOS 27.0, *) {
            // Hiding does not need the item cache, and the first read of the items can
            // take seconds (measured 9 s), so it starts before the item manager's setup.
            Signposts.measure("setup.concealer") { concealer27.performSetup(with: self) }
            // With the switch on the question model is created here, so a question kept from
            // before the last quit waits again and no view has to create it; with the switch off
            // nothing is created.
            if settings.advanced.asksWhereNewAppGoes, settings.general.managesMenuBar {
                _ = newAppQuestions27
            }
            // Automatic starts here when it is the stored mode; before this point it must not.
            mayStartAutomaticMove = true
            makeRoomModeDidChange()
            orderRestoreDidChange()
        }
        // The item manager watches for item changes from here on; what it sees while the first
        // read runs is read once afterwards.
        itemManager.prepare(with: self)

        // None of these needs the items read, so they work while the first read runs.
        Signposts.measure("setup.imageCache") { imageCache.performSetup(with: self) }
        Signposts.measure("setup.itemIconStore") { itemIconStore.performSetup(with: self) }
        // Automation reads the current profile's name; the profiles' observers, which may apply
        // a profile, wait for the restore.
        profiles.prepare(with: self)
        // An undo recorded before the snapshots are set up reads the arrangement through them.
        snapshots.prepare(with: self)
        Signposts.measure("setup.layoutEditor") { layoutEditor.performSetup(with: self) }
        Signposts.measure("setup.layoutUndo") { layoutUndo.performSetup(with: self) }
        // Before macOS 27 holzBar moves items, and a status item that appears while the launch
        // restore runs could change where holzBar's own items end up. There the modules that
        // create status items wait for the restore.
        if !MenuBarBackends.current.canMoveItems {
            setUpStatusItemModules()
        }
        Signposts.measure("setup.systemMonitor") { systemMonitor.performSetup(with: self) }
        Signposts.measure("setup.connectedDevices") { connectedDevices.performSetup(with: self) }
        Signposts.measure("setup.systemAlerts") { systemAlerts.performSetup(with: self) }
        Signposts.measure("setup.softwareDimmer") { softwareDimmer.performSetup(with: self) }
        if !MenuBarBackends.current.canMoveItems {
            Signposts.measure("setup.widgets") { widgets.performSetup(with: self) }
        }
        Signposts.measure("setup.notchHub") { notchHub.performSetup(with: self) }
        // Its item moves and profiles wait for the launch work by themselves.
        Signposts.measure("setup.automation") { automation.performSetup(with: self) }
        Signposts.measure("setup.usage") { usage.performSetup(with: self) }
        if #available(macOS 27.0, *) {
            // The dot on holzBar's icon while another app records.
            Signposts.measure("setup.captureMonitor") { captureActivityMonitor27.performSetup(with: self) }
        }
        Signposts.measure("setup.itemChangeWatcher") { itemChangeWatcher.performSetup(with: self) }

        // The first read of the items and the restore of their sections.
        let itemManagerSignpost = Signposts.begin("setup.itemManager")
        await itemManager.performLaunchRead()
        Signposts.end(itemManagerSignpost)

        // No wait may come between the read and the end of the setup: the follow-up read, which
        // may move items, starts only once this task is done.
        if MenuBarBackends.current.canMoveItems {
            setUpStatusItemModules()
            Signposts.measure("setup.widgets") { widgets.performSetup(with: self) }
        }
        // These follow the read: a bound profile moves items, and a snapshot compares with what
        // was read. The profiles observe the settled bar first, then the snapshots, then holzBar.
        Signposts.measure("setup.profiles") { profiles.performSetup(with: self) }
        Signposts.measure("setup.snapshots") { snapshots.performSetup(with: self) }
        if #available(macOS 27.0, *) {
            // The stand-ins of apps macOS hides anyway; after the items were read.
            Signposts.measure("setup.standIns") { standInItems27.performSetup() }
        }

        Signposts.measure("setup.observers") { configureObservers() }
        isSetUp = true
        // The switch was loaded with the settings; the connection follows it only now.
        localAccessSwitchDidChange()
        if let interval = launchSignpost {
            launchSignpost = nil
            Signposts.end(interval)
        }
        Task {
            await OnboardingOffer.offerIfPending(appState: self)
        }
        Task {
            await WhatsNewOffer.offerIfNeeded(appState: self)
        }
        Task {
            // Only after an import from another app restarted holzBar: its undo toast, once.
            await PreviousAppImporter.offerUndoAfterLaunch(appState: self)
        }
    }

    /// Sets up the modules that put status items of their own in the menu bar, but for the
    /// widgets, which follow the system monitor.
    private func setUpStatusItemModules() {
        Signposts.measure("setup.itemGroups") { itemGroups.performSetup(with: self) }
        Signposts.measure("setup.appleItems") { appleItems.performSetup(with: self) }
        Signposts.measure("setup.dockBadges") { dockBadges.performSetup(with: self) }
        Signposts.measure("setup.spacers") { spacers.performSetup() }
    }

    /// Brings holzBar up to date once the bar has settled after the screen was locked, the
    /// Mac slept, the session was away or the displays changed: the input monitors are
    /// checked, the items read again, the images refreshed where a view shows them, the
    /// concealment of macOS 27 renewed (new assertions first, then the old ones go) and the
    /// menu bar appearance restored.
    private func systemActivityDidSettle() {
        hidEventManager.healthCheck()
        if #available(macOS 27.0, *) {
            concealer27.renewAfterSettle()
        }
        appearanceManager.systemActivityDidSettle()
        Task {
            // Anything may have changed meanwhile, so every process is asked.
            await ItemReadContext.$current.withValue(.everyone) {
                _ = await itemManager.cacheItemsRegardless()
            }
            // The reshuffle of a wake or a display change is the main case of the restore of the
            // saved order; it asks its guard again now that the system has settled.
            if #available(macOS 27.0, *) {
                existingOrderRestore27?.evaluate()
            }
            // Items that macOS put elsewhere while the displays changed go back.
            await itemManager.reconcileSections(trigger: .settle)
            await itemManager.retryPausedRehide()
            await imageCache.updateCache()
        }
    }

    /// Carries the stored state over when macOS was updated since holzBar last ran
    /// (see ``OSUpgrade27``). It runs before anything reads the layout.
    private func applyOSUpgrade() {
        let current = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let recorded = Defaults.integer(forKey: .lastRunMacOSMajor)
        let layout = Defaults.dictionary(forKey: .macOS27Layout) as? [String: Int] ?? [:]
        let sections = Defaults.dictionary(forKey: .itemSections) as? [String: Int] ?? [:]
        let plan = OSUpgrade27.plan(
            previousMajor: recorded == 0 ? nil : recorded,
            currentMajor: current,
            layoutIsEmpty: layout.isEmpty,
            hasSavedSections: !sections.isEmpty
        )
        if plan.reseedsLayout {
            // The seeding runs once more and reads the sections saved before macOS 27.
            Defaults.set(false, forKey: .macOS27LayoutSeeded)
            logger.notice("macOS changed from \(recorded, privacy: .public) to \(current, privacy: .public): the layout is taken over from the sections saved before")
        }
        if plan.recordsVersion {
            Defaults.set(current, forKey: .lastRunMacOSMajor)
        }
    }

    /// Performs app state setup.
    ///
    /// - Parameter hasPermissions: If `true`, continues with setup normally.
    ///   If `false`, prompts the user to grant permissions.
    func performSetup(hasPermissions: Bool) {
        if hasPermissions {
            hasStartedSetup = true
            Task {
                logger.debug("Setting up app state")
                await setupTask.value
                logger.debug("Finished setting up app state")
            }
        } else {
            Task {
                // Delay to prevent conflicts with the app delegate.
                try? await Task.sleep(for: .milliseconds(100))
                activate(for: .permissions)
                dismissWindow(.settings) // Shouldn't be open anyway.
                openWindow(.permissions)
            }
        }
    }

    /// Opens the permissions window instead of Settings until the setup starts, while
    /// permissions are missing or granted but the user has not continued yet: the setup,
    /// which loads the stored settings and registers the hotkeys, has not run then, so
    /// Settings would show the defaults and write them.
    ///
    /// - Returns: Whether the permissions window opens instead.
    func openPermissionsWindowIfNeeded() -> Bool {
        guard !hasStartedSetup else {
            return false
        }
        activate(for: .permissions)
        openWindow(.permissions)
        return true
    }

    /// The switch of the access for AI assistants changed, or the setup finished: the local
    /// connection exists exactly while the switch is on, and never before the setup finished.
    func localAccessSwitchDidChange() {
        guard isSetUp else {
            return
        }
        if settings.advanced.localAccessServer {
            localAccessServer.start()
        } else {
            localAccessServer.stop()
        }
    }

    /// Switches the menu bar manager on. Without Accessibility the permissions window opens
    /// first and the switch stays off until the permission is granted, so the manager never
    /// runs, and never creates a tap or monitor, without the permission it needs.
    func turnOnMenuBarManager() {
        turnOnTask?.cancel()
        turnOnTask = nil
        guard !permissions.accessibility.hasPermission else {
            settings.general.managesMenuBar = true
            return
        }
        activate(for: .permissions)
        openWindow(.permissions)
        let accessibility = permissions.accessibility
        turnOnTask = Task { [weak self] in
            guard await accessibility.waitForPermission(), !Task.isCancelled, let self else {
                return
            }
            turnOnTask = nil
            settings.general.managesMenuBar = true
        }
    }

    /// The user chose to use the hub only: the wait for Accessibility that would turn the
    /// manager on ends, and so does the check that waited for it.
    func cancelTurningOnMenuBarManager() {
        guard turnOnTask != nil else {
            return
        }
        turnOnTask?.cancel()
        turnOnTask = nil
        permissions.accessibility.stopCheck()
    }

    /// The permissions window closed. Without the permission a pending turn-on ends and the
    /// check for it stops, so nothing keeps asking or polling for a switch the user did not
    /// finish.
    func permissionsWindowDidClose() {
        guard !permissions.accessibility.hasPermission else {
            return
        }
        cancelTurningOnMenuBarManager()
    }

    /// Configures the internal observers for the app state.
    private func configureObservers() {
        // Brings holzBar up to date once the bar has settled after the Mac was not in use.
        systemActivityMonitor.onSettled { [weak self] in
            self?.systemActivityDidSettle()
        }

        // Listen for changes to the active space. We need handle some special
        // cases that NSWorkspace.shared.notificationCenter seems to miss.
        //
        // Special cases:
        //
        // * Changes to the frontmost application -- may indicate that a space
        //   on another display was made active.
        // * Left mouse down -- user may have clicked into a fullscreen space.
        //   To account for variations in system timing, the space is read
        //   immediately upon receipt of the event, then again after a delay.
        //
        // The click monitor wakes holzBar on every click in the system and reads
        // the active space twice, so it runs only where a click can change the
        // space without a notification: in a fullscreen space or with more than
        // one display (`InputMonitors.needsSpaceClickMonitor`). It is re-evaluated
        // when the active space or the screens change.
        observerTasks.append(Task { [weak self] in
            let center = NSWorkspace.shared.notificationCenter
            for await _ in center.notifications(named: NSWorkspace.activeSpaceDidChangeNotification) {
                self?.updateActiveSpace()
            }
        })
        observerTasks.append(Task { [weak self] in
            let center = NotificationCenter.default
            for await _ in center.notifications(named: NSApplication.didChangeScreenParametersNotification) {
                self?.updateSpaceClickMonitor()
            }
        })
        keyValueObservations.append(
            NSWorkspace.shared.observe(\.frontmostApplication, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in
                    self?.frontmostApplicationDidChange()
                }
            }
        )
        updateSpaceClickMonitor()

        // No capture of every section at launch: images are taken when a view that
        // shows them opens (Settings here; the Shelf, search and groups on their own).
        // In Settings only the Layout pane shows item pictures (its sheets sit on that
        // pane), so the other panes capture nothing. The value turns true when the
        // Layout pane is entered, by opening Settings on it or by switching to it,
        // which gives the pane current pictures at once.
        // Combine throttled this by 0.1 s; the loop already reports a burst of changes
        // once, with the last value.
        observers.append(
            ObservationLoop.observe { [navigationState] in
                navigationState.isAppFrontmost
                    && navigationState.isSettingsPresented
                    && navigationState.settingsNavigationIdentifier == .menuBarLayout
            } onChange: { [weak self] shouldUpdate in
                guard let self, shouldUpdate else {
                    return
                }
                Task {
                    await self.imageCache.updateCacheWithoutChecks(sections: MenuBarSection.Name.allCases)
                }
            }
        )

        // The switch that turns the menu bar management off and on works at once.
        let general = settings.general
        observers.append(
            ObservationLoop.observe { general.managesMenuBar } onChange: { [weak self] isOn in
                self?.managesMenuBarDidChange(isOn: isOn)
            }
        )
        observers.append(
            ObservationLoop.observe { general.restoresItemOrder } onChange: { [weak self] isOn in
                self?.orderRestoreDidChange()
                guard isOn, let self else {
                    return
                }
                // Turning it on reads the bar once, so a displaced item is found at once.
                Task {
                    _ = await self.itemManager.cacheItemsRegardless()
                }
            }
        )
    }

    /// Starts or stops what moves or asks by itself when the menu bar management is switched on
    /// or off. The concealer and the dividers follow the switch through observers of their own.
    /// Switching on reads the bar again and puts the items back in their saved sections.
    private func managesMenuBarDidChange(isOn: Bool) {
        makeRoomModeDidChange()
        orderRestoreDidChange()
        if #available(macOS 27.0, *) {
            if isOn {
                if settings.advanced.asksWhereNewAppGoes {
                    _ = newAppQuestions27
                }
            } else {
                existingNewAppQuestions27?.switchDidTurnOff()
            }
        }
        guard isOn else {
            // What a reveal had open closes now: the section commands ignore the manager while it
            // is off, so nothing else would collapse it, and it would come back revealed.
            menuBarManager.collapseAllSections()
            return
        }
        // The check for Accessibility that the switch being off had stopped starts again.
        permissions.refresh()
        Task {
            _ = await itemManager.cacheItemsRegardless()
            await itemManager.reconcileSections(trigger: .settle)
        }
    }

    /// Reads the active space and stores it if it changed.
    private func updateActiveSpace() {
        let spaceID = Bridging.getActiveSpaceID()
        guard spaceID != activeSpace.spaceID else {
            return
        }
        activeSpace = SpaceInfo(spaceID: spaceID)
        updateSpaceClickMonitor()
    }

    /// Records whether holzBar is frontmost and reads the active space again.
    private func frontmostApplicationDidChange() {
        let isFrontmost = NSWorkspace.shared.frontmostApplication == .current
        if navigationState.isAppFrontmost != isFrontmost {
            navigationState.isAppFrontmost = isFrontmost
        }
        updateActiveSpace()
    }

    /// Runs the click monitor for the active space only while it is needed.
    private func updateSpaceClickMonitor() {
        let isNeeded = InputMonitors.needsSpaceClickMonitor(
            isFullscreenSpace: activeSpace.isFullscreen,
            screenCount: NSScreen.screens.count
        )
        if isNeeded, spaceClickMonitor == nil {
            let monitor = EventMonitor.passive(for: .leftMouseDown, scope: .universal) { [weak self] _ in
                self?.updateActiveSpace()
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(100))
                    self?.updateActiveSpace()
                }
            }
            monitor.start()
            spaceClickMonitor = monitor
        } else if !isNeeded, let monitor = spaceClickMonitor {
            monitor.stop()
            spaceClickMonitor = nil
        }
    }

    /// Returns a Boolean value indicating whether the app has been
    /// granted the permission associated with the given key.
    func hasPermission(_ key: AppPermissions.PermissionKey) -> Bool {
        switch key {
        case .accessibility:
            permissions.accessibility.hasPermission
        case .screenRecording:
            permissions.screenRecording.hasPermission
        case .calendar:
            permissions.calendar.hasPermission
        }
    }

    /// Stores the window actions of holzBar's scenes.
    ///
    /// Every scene hands over its environment's actions when it first appears. The first
    /// call also performs, in order, the window requests made before any scene existed;
    /// later calls only refresh the actions.
    func setWindowActions(open: OpenWindowAction, dismiss: DismissWindowAction) {
        openWindowAction = open
        dismissWindowAction = dismiss
        let requests = pendingWindowRequests
        pendingWindowRequests.removeAll()
        for request in requests {
            if request.opens {
                openWindow(request.id)
            } else {
                dismissWindow(request.id)
            }
        }
    }

    /// Opens the window with the given identifier.
    func openWindow(_ id: HolzBarWindowIdentifier) {
        // A queued request comes here a second time, which must not restart the interval.
        if id == .settings, !navigationState.isSettingsPresented, settingsSignpost == nil {
            settingsSignpost = Signposts.begin("settings.open")
        }
        // Async prevents conflicts with SwiftUI.
        Task {
            guard let action = self.openWindowAction else {
                self.pendingWindowRequests.append((id: id, opens: true))
                return
            }
            self.logger.debug("Opening window with id: \(id, privacy: .public)")
            action(id: id)
        }
    }

    /// Dismisses the window with the given identifier.
    func dismissWindow(_ id: HolzBarWindowIdentifier) {
        // Async prevents conflicts with SwiftUI.
        Task {
            guard let action = self.dismissWindowAction else {
                self.pendingWindowRequests.append((id: id, opens: false))
                return
            }
            self.logger.debug("Dismissing window with id: \(id, privacy: .public)")
            action(id: id)
        }
    }

    /// Activates the app for the given reason, with or without a Dock icon as
    /// `DockIconPolicy` decides.
    ///
    /// - Returns: `false` when the app does not come to the front for this reason (hiding
    ///   application menus while "Keep the Dock icon hidden" is on).
    @discardableResult
    func activate(for reason: DockIconPolicy.ActivationReason) -> Bool {
        guard let choice = DockIconPolicy.policy(for: reason, keepsDockIconHidden: settings.advanced.keepsDockIconHidden) else {
            return false
        }
        switch choice {
        case .regular:
            activate(withPolicy: .regular)
        case .accessory:
            activate(withPolicy: .accessory)
            // Without the regular policy, macOS shows the other app's menus again.
            menuBarManager.applicationMenusDidReappear()
        }
        return true
    }

    /// Activates the app and sets its activation policy.
    private func activate(withPolicy policy: NSApplication.ActivationPolicy? = nil) {
        if let policy {
            NSApp.setActivationPolicy(policy)
        }
        // NSApplication.activate(ignoringOtherApps:) is deprecated, with
        // no suitable alternative for explicit activation, so we activate
        // through NSRunningApplication.current for now.
        guard let frontmost = NSWorkspace.shared.frontmostApplication else {
            NSRunningApplication.current.activate()
            return
        }
        NSRunningApplication.current.activate(from: frontmost)
    }

    /// Takes the Dock icon away again when nothing needs it: the permissions window, which
    /// shows one so that a fresh install can be found, can close without "Continue" (its
    /// close button, or after System Settings came to the front), and holzBar then kept the
    /// icon until it quit. Hiding the application menus needs the icon, so it stays then.
    func hideDockIconIfUnneeded() {
        guard NSApp.activationPolicy() != .accessory, !menuBarManager.isHidingApplicationMenus else {
            return
        }
        logger.debug("Hiding the Dock icon")
        NSApp.setActivationPolicy(.accessory)
    }

    /// Deactivates the app and sets its activation policy.
    func deactivate(withPolicy policy: NSApplication.ActivationPolicy? = nil) {
        if let policy {
            NSApp.setActivationPolicy(policy)
        }
        NSApp.deactivate()
    }
}
