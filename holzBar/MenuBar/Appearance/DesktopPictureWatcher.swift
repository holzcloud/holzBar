//
//  DesktopPictureWatcher.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation
import OSLog

/// Notices a new desktop picture without a timer.
///
/// macOS posts no public notification for every wallpaper change (`com.apple.desktop`, which
/// the overlay observes too, comes for some changes only), and holzBar never polls. The
/// wallpaper agent rewrites its store index, `~/Library/Application Support/com.apple.wallpaper/
/// Store/Index.plist`, each time a wallpaper is set, so the monitor watches that file with a
/// kernel file-system event source and reports one change per burst of writes.
///
/// The watch is opened again after every event, so a file the agent replaced by a rename is
/// still followed, and a file missing for a moment after a replacement is looked for a few
/// times with a growing delay. Without the file (a fresh account before any wallpaper was set)
/// nothing is watched; the overlay's other triggers still catch the change. Nothing is read
/// from the file, and nothing runs while it does not change.
@MainActor
final class DesktopPictureWatcher {
    /// The wallpaper agent's store index in the current user's Application Support folder.
    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/com.apple.wallpaper/Store/Index.plist")

    /// How long the writes must pause before a change is reported. Setting one wallpaper
    /// writes the index a few times within a fraction of a second; 400 ms joins them and still
    /// re-tints the bar well within a second.
    static let quietInterval = Duration.milliseconds(400)

    /// The delays of the attempts to open the file again after it went missing: doubling from
    /// a quarter second, about 16 seconds in all.
    static let reopenDelays: [Duration] = [.milliseconds(250), .milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(8)]

    /// The watch on the file. It reports on the main queue and closes the descriptor exactly
    /// once, when it is cancelled, which its release does.
    private nonisolated final class Watch {
        private let source: any DispatchSourceFileSystemObject

        init(descriptor: Int32, onEvent: @escaping @MainActor @Sendable () -> Void) {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .extend, .attrib, .rename, .delete, .link, .revoke],
                queue: .main
            )
            source.setEventHandler {
                // The source reports on the main queue.
                MainActor.assumeIsolated {
                    onEvent()
                }
            }
            source.setCancelHandler {
                close(descriptor)
            }
            self.source = source
            source.resume()
        }

        deinit {
            source.cancel()
        }
    }

    /// Called on the main actor once per burst of changes.
    var onChange: (() -> Void)?

    /// The watched file.
    let url: URL

    /// How long the writes must pause before a change is reported.
    private let quietInterval: Duration

    /// The delays of the attempts to open the file again.
    private let reopenDelays: [Duration]

    private var watch: Watch?
    private var isStarted = false
    private var quietTask: Task<Void, Never>?
    private var reopenTask: Task<Void, Never>?

    private let logger = Logger(category: "DesktopPictureWatcher")

    /// Creates a monitor of `url`; the intervals can be shortened for tests.
    init(
        url: URL = DesktopPictureWatcher.defaultURL,
        quietInterval: Duration = DesktopPictureWatcher.quietInterval,
        reopenDelays: [Duration] = DesktopPictureWatcher.reopenDelays
    ) {
        self.url = url
        self.quietInterval = quietInterval
        self.reopenDelays = reopenDelays
    }

    /// Starts watching; does nothing while already watching or when the file is missing.
    func start() {
        guard !isStarted else {
            return
        }
        guard openWatch() else {
            logger.debug("No wallpaper store index to watch")
            return
        }
        isStarted = true
    }

    /// Stops watching and drops a pending report; safe to call repeatedly.
    func stop() {
        isStarted = false
        watch = nil
        quietTask?.cancel()
        quietTask = nil
        reopenTask?.cancel()
        reopenTask = nil
    }

    /// Opens a watch on the file; `false` when it cannot be opened.
    private func openWatch() -> Bool {
        let descriptor = open(url.path(percentEncoded: false), O_EVTONLY)
        guard descriptor >= 0 else {
            return false
        }
        watch = Watch(descriptor: descriptor) { [weak self] in
            self?.fileDidChange()
        }
        return true
    }

    /// Opens the watch again (the file may have been replaced) and restarts the quiet interval.
    private func fileDidChange() {
        guard isStarted else {
            return
        }
        watch = nil
        reopenTask?.cancel()
        reopenTask = nil
        if !openWatch() {
            reopenLater()
        }
        quietTask?.cancel()
        quietTask = Task { [weak self, quietInterval] in
            do {
                try await Task.sleep(for: quietInterval)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.isStarted else {
                return
            }
            self.quietTask = nil
            self.onChange?()
        }
    }

    /// Tries to open the file again with growing delays, until it opens or the attempts run
    /// out.
    private func reopenLater() {
        reopenTask = Task { [weak self, reopenDelays] in
            for delay in reopenDelays {
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.isStarted else {
                    return
                }
                if self.openWatch() {
                    self.reopenTask = nil
                    return
                }
            }
            self?.logger.debug("The wallpaper store index did not come back")
            self?.isStarted = false
        }
    }
}
