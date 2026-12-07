//
//  NowPlayingRemote.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: reading what plays through Apple's perl, follows
//  mediaremote-adapter by Jonas van den Berg and contributors (https://github.com/ungive/mediaremote-adapter, BSD 3-Clause License)
//

import Darwin
import Dispatch
import Foundation
import os

// The helper library of Read all apps. Apple's script interpreter loads it and calls its entry
// point; it asks the private MediaRemote framework what plays and prints the answer as JSON lines
// on standard output (see NowPlayingLine.swift). This is the only file that names the framework,
// loads it or looks up its symbols. It opens no network connection, reads no file, starts no
// process, writes no log and keeps nothing on disk.

/// The stream entry point: prints the state at once and again after every change, until the
/// app that started the interpreter ends or stops reading. Never returns.
///
/// The interpreter calls it as one of its own subroutines, with two pointers this function does
/// not use.
@_cdecl("holzbar_now_playing_stream")
public func holzbarNowPlayingStream(_ interpreter: UnsafeMutableRawPointer?, _ routine: UnsafeMutableRawPointer?) {
    NowPlayingOutput.prepare()
    let stream: NowPlayingStream
    switch MediaRemote.load() {
    case .success(let remote):
        stream = NowPlayingStream(remote: remote)
    case .failure(let failure):
        NowPlayingOutput.fail(failure)
    }
    stream.start()
    withExtendedLifetime(stream) {
        dispatchMain()
    }
}

// MARK: - MediaRemote

/// The functions and constants of MediaRemote the helper uses, looked up at run time.
private final class MediaRemote: @unchecked Sendable {
    // Shapes measured on macOS 27 with a probe: every `Get…` function takes the queue its
    // answer is delivered on and a block that receives the answer once.
    typealias InfoReply = @convention(block) (CFDictionary?) -> Void
    typealias PlayingReply = @convention(block) (Bool) -> Void
    typealias ClientReply = @convention(block) (UnsafeRawPointer?) -> Void
    typealias GetInfo = @convention(c) (DispatchQueue, @escaping InfoReply) -> Void
    typealias GetPlaying = @convention(c) (DispatchQueue, @escaping PlayingReply) -> Void
    typealias GetClient = @convention(c) (DispatchQueue, @escaping ClientReply) -> Void
    /// Returns the client's bundle identifier without passing ownership.
    typealias BundleIdentifier = @convention(c) (UnsafeRawPointer) -> Unmanaged<CFString>?
    typealias Register = @convention(c) (DispatchQueue) -> Void

    static let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"

    /// The names of the information keys, read from the framework's own constants.
    struct Keys {
        let title: String
        let artist: String
        let album: String
        let duration: String
        let elapsed: String
        let rate: String
        let timestamp: String
    }

    let getInfo: GetInfo
    let getPlaying: GetPlaying
    let getClient: GetClient
    let bundleIdentifier: BundleIdentifier
    let register: Register
    let keys: Keys
    /// The notifications that tell of a change of the information, the app or its playing state.
    let notifications: [Notification.Name]

    private init(
        getInfo: GetInfo,
        getPlaying: GetPlaying,
        getClient: GetClient,
        bundleIdentifier: BundleIdentifier,
        register: Register,
        keys: Keys,
        notifications: [Notification.Name]
    ) {
        self.getInfo = getInfo
        self.getPlaying = getPlaying
        self.getClient = getClient
        self.bundleIdentifier = bundleIdentifier
        self.register = register
        self.keys = keys
        self.notifications = notifications
    }

    /// Loads the framework and looks up everything the stream needs.
    static func load() -> Result<MediaRemote, NowPlayingLine.Failure> {
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            return .failure(.framework)
        }
        func function<T>(_ name: String, as type: T.Type) -> T? {
            guard let symbol = dlsym(handle, name) else {
                return nil
            }
            return unsafeBitCast(symbol, to: type)
        }
        func constant(_ name: String) -> String? {
            guard let symbol = dlsym(handle, name),
                  let value = symbol.load(as: Unmanaged<CFString>?.self) else {
                return nil
            }
            return value.takeUnretainedValue() as String
        }
        guard let getInfo = function("MRMediaRemoteGetNowPlayingInfo", as: GetInfo.self),
              let getPlaying = function("MRMediaRemoteGetNowPlayingApplicationIsPlaying", as: GetPlaying.self),
              let getClient = function("MRMediaRemoteGetNowPlayingClient", as: GetClient.self),
              let bundleIdentifier = function("MRNowPlayingClientGetBundleIdentifier", as: BundleIdentifier.self),
              let register = function("MRMediaRemoteRegisterForNowPlayingNotifications", as: Register.self),
              let title = constant("kMRMediaRemoteNowPlayingInfoTitle"),
              let artist = constant("kMRMediaRemoteNowPlayingInfoArtist"),
              let album = constant("kMRMediaRemoteNowPlayingInfoAlbum"),
              let duration = constant("kMRMediaRemoteNowPlayingInfoDuration"),
              let elapsed = constant("kMRMediaRemoteNowPlayingInfoElapsedTime"),
              let rate = constant("kMRMediaRemoteNowPlayingInfoPlaybackRate"),
              let timestamp = constant("kMRMediaRemoteNowPlayingInfoTimestamp"),
              let infoChanged = constant("kMRMediaRemoteNowPlayingInfoDidChangeNotification"),
              let appChanged = constant("kMRMediaRemoteNowPlayingApplicationDidChangeNotification"),
              let playingChanged = constant("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification")
        else {
            return .failure(.symbol)
        }
        return .success(MediaRemote(
            getInfo: getInfo,
            getPlaying: getPlaying,
            getClient: getClient,
            bundleIdentifier: bundleIdentifier,
            register: register,
            keys: Keys(
                title: title,
                artist: artist,
                album: album,
                duration: duration,
                elapsed: elapsed,
                rate: rate,
                timestamp: timestamp
            ),
            notifications: [infoChanged, appChanged, playingChanged].map { Notification.Name($0) }
        ))
    }
}

// MARK: - Stream

/// Asks MediaRemote for the state and prints it, at once and after every burst of changes.
///
/// Everything mutable lives on `work`. The framework delivers its answers on `replies`, so the
/// thread that waits for them never blocks their delivery.
private final class NowPlayingStream: @unchecked Sendable {
    /// How long after the last notification of a burst the state is asked again.
    static let coalesceDelay = DispatchTimeInterval.milliseconds(150)
    /// How long the helper waits for the framework's answers.
    static let answerTimeout = DispatchTimeInterval.seconds(3)

    private let remote: MediaRemote
    private let work = DispatchQueue(label: "com.holzcloud.holzBar.NowPlayingRemote.work")
    private let replies = DispatchQueue(label: "com.holzcloud.holzBar.NowPlayingRemote.replies")
    private var pending: DispatchWorkItem?
    private var lastLine: String?
    private var parentSource: (any DispatchSourceProcess)?
    private var observers: [any NSObjectProtocol] = []

    init(remote: MediaRemote) {
        self.remote = remote
    }

    func start() {
        work.async {
            self.watchParent()
            self.report()
            self.observe()
        }
    }

    // MARK: Parent

    /// Ends the helper when the process that started the interpreter ends, or at once when it
    /// is already gone.
    private func watchParent() {
        let parent = getppid()
        guard parent > 1, kill(parent, 0) == 0 || errno == EPERM else {
            exit(0)
        }
        // Its own queue, so a long ask on `work` does not delay the end.
        let source = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .global(qos: .utility))
        source.setEventHandler {
            exit(0)
        }
        source.resume()
        parentSource = source
        // The parent may have ended before the source watched it; an orphan gets a new parent.
        if getppid() != parent {
            exit(0)
        }
    }

    // MARK: Changes

    private func observe() {
        let center = NotificationCenter.default
        observers = remote.notifications.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.changed()
            }
        }
        remote.register(replies)
    }

    /// A notification arrived: ask again once the burst is over.
    private func changed() {
        work.async {
            self.pending?.cancel()
            let item = DispatchWorkItem {
                self.report()
            }
            self.pending = item
            self.work.asyncAfter(deadline: .now() + Self.coalesceDelay, execute: item)
        }
    }

    // MARK: Asking

    /// Asks for the state and prints it when it differs from the last line printed.
    private func report() {
        guard let state = ask() else {
            NowPlayingOutput.fail(.timeout)
        }
        let line = NowPlayingLine.line(for: state)
        guard line != lastLine else {
            return
        }
        lastLine = line
        NowPlayingOutput.write(line)
    }

    /// Asks the three questions at once and waits for all answers, at most ``answerTimeout``.
    /// `nil` when an answer did not come in time.
    private func ask() -> NowPlayingState? {
        let answers = Answers()
        let group = DispatchGroup()
        let keys = remote.keys
        let bundleIdentifier = remote.bundleIdentifier

        group.enter()
        let infoDone = Once()
        remote.getInfo(replies) { dictionary in
            let fields = Self.fields(of: dictionary, keys: keys)
            answers.update { $0.merge(fields) }
            infoDone.run { group.leave() }
        }
        group.enter()
        let playingDone = Once()
        remote.getPlaying(replies) { isPlaying in
            answers.update { $0.isPlaying = isPlaying }
            playingDone.run { group.leave() }
        }
        group.enter()
        let clientDone = Once()
        remote.getClient(replies) { client in
            // The identifier belongs to the client, which lives only while this block runs:
            // copy it at once.
            let identifier = client.flatMap { bundleIdentifier($0)?.takeUnretainedValue() as String? }
            answers.update { $0.bundleIdentifier = identifier }
            clientDone.run { group.leave() }
        }
        guard group.wait(timeout: .now() + Self.answerTimeout) == .success else {
            return nil
        }
        return answers.state
    }

    /// The values of an information dictionary that may cross the pipe.
    private static func fields(of dictionary: CFDictionary?, keys: MediaRemote.Keys) -> NowPlayingState {
        var state = NowPlayingState()
        guard let dictionary, let info = (dictionary as NSDictionary) as? [String: Any] else {
            return state
        }
        state.title = info[keys.title] as? String
        state.artist = info[keys.artist] as? String
        state.album = info[keys.album] as? String
        state.duration = number(info[keys.duration])
        state.elapsed = number(info[keys.elapsed])
        state.rate = number(info[keys.rate])
        if let date = info[keys.timestamp] as? Date {
            state.timestamp = date.timeIntervalSince1970
        } else {
            state.timestamp = number(info[keys.timestamp])
        }
        return state
    }

    /// A finite number; a Boolean is not one.
    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }
}

// MARK: - Helpers

/// The answers collected for one ask, from the replies queue.
private final class Answers: Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: NowPlayingState())

    var state: NowPlayingState {
        lock.withLock { $0 }
    }

    func update(_ change: @Sendable (inout NowPlayingState) -> Void) {
        lock.withLock { change(&$0) }
    }
}

/// Runs a closure at most once, so an answer that came twice cannot unbalance a group.
private final class Once: Sendable {
    private let done = OSAllocatedUnfairLock(initialState: false)

    func run(_ body: () -> Void) {
        let first = done.withLock { done in
            defer { done = true }
            return !done
        }
        if first {
            body()
        }
    }
}

private extension NowPlayingState {
    /// Takes the information fields of `other`, keeping the playing flag and the app.
    mutating func merge(_ other: NowPlayingState) {
        title = other.title
        artist = other.artist
        album = other.album
        duration = other.duration
        elapsed = other.elapsed
        rate = other.rate
        timestamp = other.timestamp
    }
}
