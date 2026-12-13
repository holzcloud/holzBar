//
//  ItemImageStore27.swift
//  holzBar
//
//  Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
//
//  SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import OSLog
import ScreenCaptureKit

/// Images of menu bar items on macOS 27, captured from the active menu bar.
///
/// MenuBarAgent draws every item into one menu bar, so holzBar's per-item window captures
/// are gone. Only a capture of the display holds the glyphs (measured on macOS 27.0: a
/// capture of MenuBarAgent's bar window holds just the application menu), and it
/// includes the bar's background. That background is cut away, leaving the glyph on
/// transparency, so the holzBar Shelf and the layout window draw every item on their own
/// colour whatever is behind the menu bar. Items on an inactive bar are drawn dimmer, so
/// only the active bar is captured. Images are kept in the caches
/// (`~/Library/Caches/com.holzcloud.holzBar/ItemImages`, which Time Machine skips), so an
/// item that is concealed still has one.
@available(macOS 27.0, *)
@MainActor
final class ItemImageStore27 {
    typealias CapturedImage = MenuBarItemImageCache.CapturedImage

    private struct IndexEntry: Codable {
        let fileName: String
        let scale: CGFloat
        /// ``ItemImagePass27/pixelHash(pixels:width:height:)`` of the picture. Missing in
        /// files written before it was stored; computed again whenever the picture loads.
        let pixelHash: UInt64?
    }

    /// Bumped when stored images change shape. Version 1 kept the menu bar behind the
    /// glyph; version 2 cut it away but left the glyph in the colour it was captured in;
    /// version 3 kept the bar's own uneven padding around it; versions 4 and 5 left a haze
    /// of the bar over the tile, which showed as a pale box behind the glyph; version 6
    /// spaced the glyphs more tightly than the menu bar does; version 7 could not give a
    /// glyph its full margin when the capture ended right at the glyph's edge; version 8
    /// could store a tile cut while the bar was re-laying out; version 9 could hold another
    /// item's glyph for an application photographed while the change that showed it was still
    /// on its way.
    /// Version 10 could still keep another application's glyph on a tile, when the bar had not
    /// finished moving at the capture; version 11 refuses a glyph that another application's
    /// tile already shows, and drops what version 10 stored.
    private static let storeVersion = "11"

    /// What `version.txt` holds: the version, and the appearance the glyphs are tinted for,
    /// so glyphs kept from a session in the other appearance are not loaded.
    private static func versionStamp(dark: Bool) -> String {
        "\(storeVersion)-\(dark ? "dark" : "light")"
    }

    /// The margin left on each side of a glyph, in points, so items are spaced evenly and
    /// with the menu bar's own rhythm: its glyphs sit 18 to 29 points apart, median 22
    /// (measured on macOS 27.0), which is twice this margin.
    nonisolated private static let glyphMargin: CGFloat = 11

    /// The logger of the tile cutting, which runs off the main actor.
    nonisolated private static let tileLogger = Logger(category: "ItemImageStore27")

    private let logger = ItemImageStore27.tileLogger
    private let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appending(path: "\(Constants.bundleIdentifier)/ItemImages", directoryHint: .isDirectory)

    /// Where earlier versions kept the images: in Application Support, which is backed up.
    private static let legacyDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "holzBar/ItemImages", directoryHint: .isDirectory)
    private var index = [String: IndexEntry]()
    private var loaded = [String: CapturedImage]()
    /// A hash of each stored glyph's pixels, to tell a glyph taken from another tile and one
    /// that did not change. Kept while the decoded pictures are released.
    private var glyphHashes = [String: UInt64]()
    /// Whether ``index`` differs from the written file.
    private var indexIsDirty = false
    private var photoSchedule = PhotoSchedule27()

    /// Remembers the last clean pass, so a capture of an unchanged bar ends early.
    private var passes = ItemImagePass27()

    /// An image on its way off the main actor or back: the captured strip, and the glyphs
    /// cut from it. A `CGImage` is immutable, and only its pixels are read on the other side.
    nonisolated private struct ImageBox: @unchecked Sendable {
        let image: CGImage
    }

    /// The glyph cut from one tile, and the hash of its pixels.
    nonisolated private struct Glyph: Sendable {
        let box: ImageBox
        let hash: UInt64?
    }

    /// The capture under way, so captures follow one another instead of overlapping.
    private var captureTask: Task<Void, Never>?

    /// Counts the captures started, so only the last one clears ``captureTask``.
    private var captureGeneration = 0

    /// When the last capture finished, so a fresh one is not taken of an unchanged bar.
    private var lastCaptureFinishedAt: ContinuousClock.Instant?

    /// How long the images just captured stand before the bar is worth capturing again.
    private static let captureFreshness = Duration.milliseconds(700)

    /// Observes switches between light and dark; invalidated with the store.
    private var appearanceObservation: NSKeyValueObservation?

    /// Whether the glyphs are drawn for a dark appearance, so only a real switch discards them.
    private var glyphsAreDark = ItemImageStore27.isDarkAppearance()

    /// Counts the discards, so a capture that spans one does not store glyphs cut for the
    /// appearance before it.
    private var imageGeneration = 0

    /// The last of the store's file operations, which run one after another in the order
    /// they were asked for, so a write never races the removal of the folder.
    private var fileTask: Task<Void, Never>?

    init() {
        // A one-time move of the images earlier versions kept in Application Support.
        do {
            let outcome = try ItemImageFolder.moveLegacyFolder(from: Self.legacyDirectory, to: directory)
            logger.debug("Item images from earlier versions: \(String(describing: outcome), privacy: .public)")
        } catch {
            logger.error("Error moving the item images to the caches: \(error, privacy: .private)")
        }
        // Glyphs are stored in the colour that suits the current appearance, so a switch
        // between light and dark needs them captured again. The app's own appearance is
        // observed rather than the theme notification, which any process can post.
        // Installed before the version check, so a fresh store observes it too.
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                self?.appearanceDidChange()
            }
        }
        // Glyphs stored in another version, or tinted in a session in the other appearance,
        // are dropped: a concealed item is not photographed again while it has an image.
        let versionFile = directory.appending(path: "version.txt")
        guard (try? String(contentsOf: versionFile, encoding: .utf8)) == Self.versionStamp(dark: glyphsAreDark) else {
            try? FileManager.default.removeItem(at: directory)
            return
        }
        if
            let data = try? Data(contentsOf: directory.appending(path: "index.json")),
            let stored = try? JSONDecoder().decode([String: IndexEntry].self, from: data)
        {
            index = stored
            glyphHashes = stored.compactMapValues(\.pixelHash)
        }
    }

    /// Discards the images when the appearance switched between light and dark.
    private func appearanceDidChange() {
        let isDark = Self.isDarkAppearance()
        guard isDark != glyphsAreDark else {
            return
        }
        glyphsAreDark = isDark
        discardImages()
    }

    /// Drops every stored image, so they are captured again.
    private func discardImages() {
        passes.forget()
        loaded.removeAll()
        index.removeAll()
        glyphHashes.removeAll()
        // The whole folder goes, index file included, so there is nothing to write.
        indexIsDirty = false
        photoSchedule = PhotoSchedule27()
        imageGeneration += 1
        let directory = directory
        performFileOperation {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// Runs a file operation off the main actor, after every one asked for before it.
    private func performFileOperation(_ operation: @escaping @Sendable () -> Void) {
        let previous = fileTask
        fileTask = Task.detached(priority: .utility) {
            await previous?.value
            operation()
        }
    }

    /// The stored image of the given item, if there is one.
    func image(for item: MenuBarItem) -> CapturedImage? {
        let key = item.tag.description
        if let image = loaded[key] {
            return image
        }
        guard let entry = index[key] else {
            return nil
        }
        guard
            let source = CGImageSourceCreateWithURL(directory.appending(path: entry.fileName) as CFURL, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            // The file is missing or unreadable: drop the entry, so the lookup stops
            // reading the disk on every call and the item is photographed again.
            forget(key: key)
            return nil
        }
        let image = CapturedImage(cgImage: cgImage, scale: entry.scale)
        loaded[key] = image
        // A fresh glyph is compared with the picture held, so the hash has to describe the
        // file as it is: an entry written before hashes were stored gets one here, and one
        // whose file was written without its index, when holzBar quit in between, is corrected.
        if let hash = Self.pixelHash(of: cgImage), hash != entry.pixelHash {
            glyphHashes[key] = hash
            index[key] = IndexEntry(fileName: entry.fileName, scale: entry.scale, pixelHash: hash)
            indexIsDirty = true
        }
        return image
    }

    /// Lets go of the decoded pictures. The index and the hashes stay, so the next view
    /// reloads the pictures from disk and a duplicate glyph is still found.
    func releaseLoaded() {
        loaded.removeAll()
    }

    /// Captures the active menu bar and stores the images of the items drawn on it.
    /// Captures follow one another rather than overlapping: a single reveal set four of them
    /// going at once, 260–290 ms each (measured 2026-09-16), all asking the display server
    /// for the same strip while MenuBarAgent was animating the bar.
    func captureActiveMenuBar(appState: AppState, force: Bool = false) async {
        // Nothing is photographed while the screen is locked, the Mac sleeps or the session
        // is away.
        guard !appState.systemActivityMonitor.isPaused else {
            return
        }
        if !force {
            // A capture already under way photographs the same bar this caller wants.
            if let captureTask {
                await captureTask.value
                return
            }
            // And one that has just been taken still describes it.
            if let last = lastCaptureFinishedAt, ContinuousClock.now - last < Self.captureFreshness {
                return
            }
        }
        captureGeneration += 1
        let generation = captureGeneration
        let previous = captureTask
        let task = Task { [weak self] in
            await previous?.value
            await self?.performCapture(appState: appState)
        }
        captureTask = task
        await task.value
        if captureGeneration == generation {
            captureTask = nil
        }
    }

    private func performCapture(appState: AppState) async {
        let generation = imageGeneration
        // The bar animates for about 250 ms after concealment changes. A capture taken then
        // photographs items in mid-slide, which are thrown away as unsettled anyway, and adds
        // its own load at the moment the animation can least afford it. A change still on its
        // way to MenuBarAgent has not even begun to move the bar, so it is waited for first.
        await appState.concealer27.waitForPendingApplies()
        if let remaining = appState.concealer27.timeUntilSettled() {
            try? await Task.sleep(for: remaining)
        }
        let started = ProcessInfo.processInfo.systemUptime
        logger.debug("Menu bar capture: started")
        defer {
            lastCaptureFinishedAt = .now
            logger.debug("Menu bar capture: took \((ProcessInfo.processInfo.systemUptime - started) * 1000, privacy: .public) ms")
        }
        guard
            ScreenCapture.cachedCheckPermissions(),
            let displayID = Bridging.getActiveMenuBarDisplayID(),
            let screen = NSScreen.screens.first(where: { $0.displayID == displayID })
        else {
            return
        }
        let displayBounds = CGDisplayBounds(displayID)
        let reservedHeight = screen.frame.maxY - screen.visibleFrame.maxY
        let barHeight: CGFloat
        // The frame of the window server's menu bar window, where only that window tells that
        // the bar is on screen.
        var menuBarWindowFrame: CGRect?
        if appState.activeSpace.isFullscreen || appState.menuBarManager.isMenuBarHiddenBySystemUserDefaults || reservedHeight <= 0 {
            // On a fullscreen space or with the bar hidden automatically, the strip shows the
            // window underneath unless the bar is revealed, which only the window server's menu
            // bar window on screen tells (as `SystemItemClickBridge27` checks for a click).
            guard let menuBarWindow = WindowInfo.menuBarWindow(for: displayID) else {
                logger.debug("Menu bar capture: the bar is not on screen")
                return
            }
            barHeight = menuBarWindow.bounds.height
            menuBarWindowFrame = menuBarWindow.bounds
        } else {
            barHeight = max(reservedHeight, 22)
        }
        let stripFrame = CGRect(x: displayBounds.minX, y: displayBounds.minY, width: displayBounds.width, height: barHeight)
        let items = await MenuBarItemProvider27.items()
        let concealedPIDs = appState.concealer27.concealedPIDs
        guard let captured = await captureStrip(displayID: displayID, size: stripFrame.size) else {
            return
        }
        let (strip, scale) = captured
        func frames(_ items: [MenuBarItem]) -> [String: CGRect] {
            Dictionary(items.map { ($0.tag.description, $0.bounds) }, uniquingKeysWith: { first, _ in first })
        }
        // A bar that looks and stands as at the last clean pass would give the same pictures
        // again, so the pass ends here: no second read, no tile work, nothing written.
        let stripHash = await Self.stripHash(ImageBox(image: strip))
        let fingerprint = stripHash.map { hash in
            ItemImagePass27.Fingerprint(
                stripHash: hash,
                stripFrame: stripFrame,
                scale: scale,
                displayID: displayID,
                generation: generation,
                frames: frames(items.filter { $0.isOnScreen && !concealedPIDs.contains($0.ownerPID) }),
                concealedPIDs: concealedPIDs
            )
        }
        if let fingerprint, passes.isUnchanged(fingerprint) {
            Signposts.event("itemImages.pass", -1)
            logger.debug("Menu bar capture: the bar is unchanged")
            return
        }
        // Only items that sat still through the capture are stored. See `settledTags`.
        let settled = ItemImages27.settledTags(before: frames(items), after: frames(await MenuBarItemProvider27.items()))
        // The images were discarded while this capture was under way, for an appearance switch:
        // its glyphs would be stored in the colour of the appearance before it.
        guard generation == imageGeneration else {
            return
        }
        // A revealed bar can slide away while the capture is taken, which lasts a quarter of
        // a second, and the item frames stay put meanwhile: only the bar's window tells.
        if let menuBarWindowFrame, WindowInfo.menuBarWindow(for: displayID)?.bounds != menuBarWindowFrame {
            logger.debug("Menu bar capture: the bar left the screen during the capture")
            return
        }
        // A widget is drawn by holzBar itself (`MenuBarWidgets`), so it is never photographed.
        let drawn = items.filter { $0.isOnScreen && !$0.isControlItem && !$0.isOwnArrangedItem && !concealedPIDs.contains($0.ownerPID) }
        // Two items drawn over one another cannot both be where they say: neither gets a
        // picture, and a stored one of either is dropped, so no tile shows another item's glyph.
        let overlapping = ItemImages27.overlappingTags(frames: frames(drawn))
        // The frames of the tiles to cut, by the item's place in `drawn`.
        var candidates = [Int: CGRect]()
        for (place, item) in drawn.enumerated() {
            let key = item.tag.description
            if settled.contains(key), !overlapping.contains(key) {
                candidates[place] = item.bounds
            }
        }
        var glyphs = [Int: Glyph]()
        if !candidates.isEmpty {
            glyphs = await Self.cutGlyphs(
                from: ImageBox(image: strip),
                stripFrame: stripFrame,
                scale: scale,
                colour: Self.glyphColor(),
                voters: drawn.filter { settled.contains($0.tag.description) }.map(\.bounds),
                candidates: candidates
            )
            // The appearance switched while the tiles were cut: they are tinted for the one before it.
            guard generation == imageGeneration else {
                return
            }
        }
        var skipped = 0
        var stored = 0
        // The tiles on the bar in this capture: a stored tile equal to a new glyph whose item is
        // not among them cannot be its own (see `ItemImages27.duplicateGlyph`).
        let onBar = Set(items.filter { $0.isOnScreen && !concealedPIDs.contains($0.ownerPID) }.map(\.tag.description))
        for (place, item) in drawn.enumerated() {
            if overlapping.contains(item.tag.description) {
                forget(key: item.tag.description)
                skipped += 1
                continue
            }
            guard settled.contains(item.tag.description) else {
                skipped += 1
                continue
            }
            guard let glyph = glyphs[place] else {
                continue
            }
            let key = item.tag.description
            // Two applications never draw the same glyph: one of the two tiles was taken from the
            // wrong place while the bar was still moving. With both on the bar now it may be this
            // one; with the other app away, it is the stored one, which goes (issue #130).
            if let hash = glyph.hash, let owner = tileShowing(hash: hash, besides: key) {
                switch ItemImages27.duplicateGlyph(otherIsOnBar: onBar.contains(owner)) {
                case .refuse:
                    skipped += 1
                    logger.debug("Item image refused: it equals the glyph of \(owner, privacy: .private)")
                    continue
                case .replaceOther:
                    logger.debug("Item image of \(owner, privacy: .private) dropped: it was another app's glyph")
                    forget(key: owner)
                }
            }
            if store(glyph.box.image, scale: scale, key: key, hash: glyph.hash) {
                stored += 1
            }
        }
        if !overlapping.isEmpty {
            logger.debug("Item images dropped for \(overlapping.count, privacy: .public) items drawn over one another")
        }
        writeIndex()
        // A pass that left an item out runs again, even on a bar that looks the same.
        if let fingerprint {
            passes.finished(fingerprint, clean: skipped == 0)
        }
        Signposts.event("itemImages.pass", stored)
        logger.debug("Stored \(stored, privacy: .public) item images from display \(displayID, privacy: .public), skipped \(skipped, privacy: .public) that moved")
    }

    /// Shows the applications of items that have no image for a moment, and captures them.
    ///
    /// - Parameter afterEach: Called after each capture taken for this, so the caller can show
    ///   a new picture as soon as it is stored.
    func photographMissing(items: [MenuBarItem], appState: AppState, afterEach: () -> Void = {}) async {
        guard !appState.systemActivityMonitor.isPaused else {
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let bundleIDs = Set(items.compactMap { item -> String? in
            guard !item.isControlItem, !item.isOwnArrangedItem, image(for: item) == nil else {
                return nil
            }
            return item.sourceApplication?.bundleIdentifier
        })
        .filter { photoSchedule.mayPhotograph(bundleID: $0, now: now) }
        guard !bundleIDs.isEmpty else {
            return
        }
        // One application at a time, waiting for each capture before revealing the next.
        // Revealed together (measured 2026-09-17) thirteen items no longer fitted the narrow
        // built-in bar and macOS folded nine of them into its own overflow, where they cannot
        // be photographed at all. Revealed in a burst without waiting, they were caught
        // mid-fade instead: the concealment applies behind them were still landing a second
        // and a half later, long after the capture judged the bar settled. So each application
        // is captured once its show has landed, not on a timer; until then its item's frame is
        // where it was last drawn, and another item may stand there.
        let pass = Array(bundleIDs.sorted().prefix(Self.photographsPerPass))
        // MenuBarAgent draws the items of an application it cannot name (`UnnameableApps27`)
        // only while nothing is concealed, so those are photographed together under one release
        // of every concealment.
        let unnameable = appState.concealer27.isConcealing
            ? Set(items.compactMap { item -> String? in
                appState.concealer27.isUnnameable(item.sourceApplication) ? item.sourceApplication?.bundleIdentifier : nil
            })
            : []
        let released = pass.filter { unnameable.contains($0) }
        if !released.isEmpty {
            let concealer = appState.concealer27
            await ReleaseHold27.withHold(
                begin: { await concealer.holdReleased() },
                end: { concealer.endHoldReleased() },
                body: { landed in
                    await photographReleased(released, landed: landed, appState: appState, afterEach: afterEach)
                }
            )
        }
        for bundleID in pass where !unnameable.contains(bundleID) {
            let shown = await appState.concealer27.showTemporarily(bundleID: bundleID)
            if shown {
                // A shown item is drawn 0.4–0.6 s after the change that allows it lands (measured).
                try? await Task.sleep(for: .milliseconds(600))
                // Forced: this capture is the point of having shown the application at all, so
                // it must not be answered by one taken before the item appeared.
                await captureActiveMenuBar(appState: appState, force: true)
                afterEach()
            } else {
                logger.debug("Photographing an item skipped, its application was not shown in time")
            }
            appState.concealer27.endTemporaryShow(bundleID: bundleID)
            // Only an application that came away with an image counts as photographed. One
            // whose tile was refused, or whose item macOS folded away, would otherwise wait
            // out the full ten minutes with no glyph at all in the holzBar Shelf.
            photoSchedule.recordAttempt(
                bundleID: bundleID,
                now: ProcessInfo.processInfo.systemUptime,
                stored: shown && hasImage(forBundleID: bundleID)
            )
        }
    }

    /// Photographs the applications whose items a release of every concealment drew, in one
    /// capture, once the release has landed.
    private func photographReleased(_ bundleIDs: [String], landed: Bool, appState: AppState, afterEach: () -> Void) async {
        if landed {
            // A released item is drawn 0.4–0.6 s after the change lands (measured).
            try? await Task.sleep(for: .milliseconds(600))
            await captureActiveMenuBar(appState: appState, force: true)
            afterEach()
        } else {
            logger.debug("Photographing items skipped, the release did not land in time")
        }
        for bundleID in bundleIDs {
            photoSchedule.recordAttempt(
                bundleID: bundleID,
                now: ProcessInfo.processInfo.systemUptime,
                stored: landed && hasImage(forBundleID: bundleID)
            )
        }
    }

    /// How many applications one pass photographs, so a first run does not spend a minute
    /// revealing items one after another.
    private static let photographsPerPass = 6

    /// Whether any of the application's items has a stored image.
    private func hasImage(forBundleID bundleID: String) -> Bool {
        index.keys.contains { $0.hasPrefix(bundleID + ":") }
    }

    // MARK: Private

    private func captureStrip(displayID: CGDirectDisplayID, size: CGSize) async -> (CGImage, CGFloat)? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                return nil
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let scale = CGFloat(filter.pointPixelScale)
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = CGRect(origin: .zero, size: size)
            configuration.width = Int(size.width * scale)
            configuration.height = Int(size.height * scale)
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return (image, scale)
        } catch {
            logger.error("Could not capture the menu bar: \(error, privacy: .private)")
            return nil
        }
    }

    /// The colour glyphs are drawn in, which is the readable one on the flat background
    /// the holzBar Shelf and the layout window use.
    private static func glyphColor() -> (r: UInt8, g: UInt8, b: UInt8) {
        isDarkAppearance() ? (255, 255, 255) : (0, 0, 0)
    }

    /// Whether the app is drawn in a dark appearance.
    private static func isDarkAppearance() -> Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// The hash of a captured strip's pixels, computed off the main actor; `nil` when they
    /// cannot be read.
    @concurrent
    private nonisolated static func stripHash(_ strip: ImageBox) async -> UInt64? {
        pixelHash(of: strip.image)
    }

    /// Cuts the glyph out of every candidate tile of the strip, off the main actor, and
    /// returns the ones found under the candidate's key.
    ///
    /// MenuBarAgent draws every glyph on a bar in one colour, white or black. Deciding which
    /// for the whole strip, from every voting tile rather than tile by tile, keeps a dark patch
    /// of wallpaper behind one item from passing for its glyph (see `ItemImages27.toneVotes`).
    @concurrent
    private nonisolated static func cutGlyphs(
        from strip: ImageBox,
        stripFrame: CGRect,
        scale: CGFloat,
        colour: (r: UInt8, g: UInt8, b: UInt8),
        voters: [CGRect],
        candidates: [Int: CGRect]
    ) async -> [Int: Glyph] {
        var votes = (light: 0, dark: 0)
        for frame in voters {
            guard
                let rect = ItemImages27.cropRect(itemFrame: frame, stripFrame: stripFrame, scale: scale),
                let crop = strip.image.cropping(to: rect),
                let pixels = pixels(of: crop)
            else {
                continue
            }
            let tileVotes = ItemImages27.toneVotes(pixels: pixels, width: crop.width, height: crop.height)
            votes.light += tileVotes.light
            votes.dark += tileVotes.dark
        }
        let tone: ItemImages27.GlyphTone? = votes.light + votes.dark == 0 ? nil : (votes.light >= votes.dark ? .light : .dark)
        return candidates.compactMapValues { frame in
            guard
                let rect = ItemImages27.cropRect(itemFrame: frame, stripFrame: stripFrame, scale: scale),
                let crop = strip.image.cropping(to: rect),
                let glyph = withoutBackground(crop, scale: scale, tone: tone, colour: colour)
            else {
                return nil
            }
            return Glyph(box: ImageBox(image: glyph), hash: pixelHash(of: glyph))
        }
    }

    /// The image's pixels, four bytes each, as the image rules expect them.
    private nonisolated static func pixels(of image: CGImage) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? data : nil
    }

    /// The image with the menu bar behind the glyph made transparent, the glyph recoloured
    /// for the panel, and the bar's own padding replaced by an even margin.
    private nonisolated static func withoutBackground(
        _ image: CGImage,
        scale: CGFloat,
        tone: ItemImages27.GlyphTone?,
        colour: (r: UInt8, g: UInt8, b: UInt8)
    ) -> CGImage? {
        let width = image.width
        let height = image.height
        let count = width * height * 4
        let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        defer { bytes.deallocate() }
        bytes.initialize(repeating: 0, count: count)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = Array(UnsafeBufferPointer(start: bytes, count: count))
        let background = ItemImages27.backgroundColor(pixels: pixels, width: width, height: height)
        let removed = ItemImages27.removingBackground(pixels: pixels, width: width, height: height, background: background, tone: tone)
        // An item caught mid-fade cannot be rescued by any background estimate: what is left
        // is a faint glyph inside a wide haze of bar, and storing it is what made the holzBar
        // Bar's icons pale and too wide. Refuse the tile; the item is photographed again
        // later, standing still. This comes before faint marks are dropped, or a faded glyph
        // would be dropped whole and stored as an empty tile.
        if ItemImages27.isFaded(pixels: removed, width: width, height: height) {
            tileLogger.debug("Refusing a tile of an item caught mid-fade")
            return nil
        }
        // Wallpaper detail in the glyph's own colour survives the colour test; marks that
        // never reach solid are dropped whole, so the trim below does not keep them either.
        var keyed = ItemImages27.tinted(
            pixels: ItemImages27.droppingFaintMarks(pixels: removed, width: width, height: height),
            colour: colour
        )
        // The bitmap holds premultiplied colours, so each channel follows the new opacity.
        for index in stride(from: 0, to: count, by: 4) {
            let opacity = Double(keyed[index + 3]) / 255
            for channel in 0..<3 {
                keyed[index + channel] = UInt8((Double(keyed[index + channel]) * opacity).rounded())
            }
        }
        keyed.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.bindMemory(to: UInt8.self).baseAddress else {
                return
            }
            bytes.update(from: baseAddress, count: count)
        }
        guard
            let keyedImage = context.makeImage(),
            let columns = ItemImages27.glyphColumns(pixels: keyed, width: width, height: height)
        else {
            // Nothing was drawn in the item's rectangle; there is no image to keep.
            return nil
        }
        // The glyph is drawn into a fresh tile rather than cropped with margins, because a
        // capture often ends right at the glyph's edge and then cropping has no room left.
        let margin = Int((glyphMargin * scale).rounded())
        let glyphWidth = columns.upperBound - columns.lowerBound + 1
        let paddedWidth = glyphWidth + margin * 2
        guard
            let glyph = keyedImage.cropping(to: CGRect(x: columns.lowerBound, y: 0, width: glyphWidth, height: height)),
            let padded = CGContext(
                data: nil,
                width: paddedWidth,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: paddedWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo
            )
        else {
            return keyedImage
        }
        padded.draw(glyph, in: CGRect(x: margin, y: 0, width: glyphWidth, height: height))
        return padded.makeImage() ?? keyedImage
    }

    /// The key of a tile of another application that shows a glyph with the given hash.
    private func tileShowing(hash: UInt64, besides key: String) -> String? {
        let application = Self.application(of: key)
        for (other, value) in glyphHashes where value == hash {
            if other != key, Self.application(of: other) != application {
                return other
            }
        }
        return nil
    }

    /// The bundle identifier a tile key starts with.
    private static func application(of key: String) -> Substring {
        key.split(separator: ":", maxSplits: 1).first ?? ""
    }

    /// A hash of an image's size and pixels, the same on every launch; `nil` when they
    /// cannot be read.
    private nonisolated static func pixelHash(of image: CGImage) -> UInt64? {
        guard let data = pixels(of: image) else {
            return nil
        }
        return ItemImagePass27.pixelHash(pixels: data, width: image.width, height: image.height)
    }

    /// Drops a stored tile, so its item is photographed again.
    private func forget(key: String) {
        passes.forget()
        glyphHashes[key] = nil
        loaded[key] = nil
        guard let entry = index.removeValue(forKey: key) else {
            return
        }
        indexIsDirty = true
        let file = directory.appending(path: entry.fileName)
        performFileOperation {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Stores a freshly cut tile, unless it equals the one held. Returns whether it wrote.
    private func store(_ image: CGImage, scale: CGFloat, key: String, hash: UInt64?) -> Bool {
        if
            let hash,
            !ItemImagePass27.needsStore(newHash: hash, newScale: scale, heldHash: glyphHashes[key], heldScale: index[key]?.scale)
        {
            // The held picture stays the same instance, so nothing that shows it is redrawn.
            if loaded[key] == nil {
                loaded[key] = CapturedImage(cgImage: image, scale: scale)
            }
            return false
        }
        let fileName = ItemImages27.fileName(forTag: key)
        loaded[key] = CapturedImage(cgImage: image, scale: scale)
        glyphHashes[key] = hash
        index[key] = IndexEntry(fileName: fileName, scale: scale, pixelHash: hash)
        indexIsDirty = true
        let tile = ImageBox(image: image)
        let directory = directory
        performFileOperation {
            // One representation for each picture, made and used on this thread only.
            guard let data = NSBitmapImageRep(cgImage: tile.image).representation(using: .png, properties: [:]) else {
                return
            }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: directory.appending(path: fileName), options: .atomic)
        }
        return true
    }

    /// Writes the index and the version, when the index changed since they were written.
    private func writeIndex() {
        guard indexIsDirty, let data = try? JSONEncoder().encode(index) else {
            return
        }
        let directory = directory
        let version = Self.versionStamp(dark: glyphsAreDark)
        performFileOperation {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: directory.appending(path: "index.json"), options: .atomic)
            try? version.write(to: directory.appending(path: "version.txt"), atomically: true, encoding: .utf8)
        }
        indexIsDirty = false
    }
}
