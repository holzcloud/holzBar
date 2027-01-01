//
//  MediaRemoteBridge.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: reading what plays through Apple's perl, follows
//  mediaremote-adapter by Jonas van den Berg and contributors (https://github.com/ungive/mediaremote-adapter, BSD 3-Clause License)
//

import CryptoKit
import Foundation
import OSLog
import Security
import os

/// Starts the helper of Read all apps and hands on what it prints.
///
/// The helper is holzBar's own library in `Contents/Frameworks/NowPlayingRemote.framework`.
/// Apple's script interpreter loads it, configured only from ``NowPlayingRemoteLaunch``: a fixed
/// program, the helper's path, one entry point, two fixed environment variables, no input, no
/// shell. Before the first start of a session the running app and the whole app bundle are
/// validated and the helper's code hash pinned; before every start the helper alone is validated
/// against that pin. A release trusts only holzBar's release certificate, which is compiled in.
/// All checks run off the main actor and without network access. Output lines are read off the
/// main actor and delivered on it, in order; nothing of a run that was stopped or replaced is
/// delivered.
@MainActor
final class MediaRemoteBridge {
    /// Each complete output line, without its newline.
    var onLine: (@MainActor (String) -> Void)?
    /// The process ended by itself, with its termination status. Never after ``stop()``.
    var onExit: (@MainActor (Int32) -> Void)?
    /// The route cannot be used: a check failed, the helper is missing, the process could not
    /// start, or a line was too long.
    var onUnusable: (@MainActor () -> Void)?

    /// Whether a run is under way, from ``start()`` until it ended or ``stop()``.
    private(set) var isActive = false

    /// The interpreter that loads the helper.
    private static let interpreterPath = "/usr/bin/perl"

    private let logger = Logger(category: "NowPlayingRemote")
    /// The number of the current run; callbacks of an older run are dropped.
    private var generation = 0
    private var task: Task<Void, Never>?
    private var process: Process?
    /// The requirement pinned in this session, once the bundle check passed.
    private var pinnedRequirement: String?
    /// The bundle check or the pinning failed: the route stays unusable for the session.
    private var pinningFailed = false

    /// Why the route cannot be used.
    private enum Unusable {
        case helperPath
        case bundleCheck
        case helperCheck
        case launch
        case lineTooLong
    }

    init() {}

    /// Starts a run; does nothing while one is under way.
    func start() {
        guard !isActive else {
            return
        }
        generation += 1
        let run = generation
        isActive = true
        task = Task { [weak self] in
            await self?.prepare(run: run)
        }
    }

    /// Ends the run: a pending start is dropped, a running process is ended, and no callback of
    /// the run is delivered afterwards.
    func stop() {
        generation += 1
        task?.cancel()
        task = nil
        if let process, process.isRunning {
            process.terminate()
        }
        process = nil
        if isActive {
            isActive = false
            logger.info("Now Playing helper stopped")
        }
    }

    // MARK: Preparing

    private func prepare(run: Int) async {
        guard let paths = Self.resolvedPaths(),
              let arguments = NowPlayingRemoteLaunch.arguments(
                  helperPath: paths.helper,
                  bundlePath: paths.bundle,
                  entryPoint: .stream
              ) else {
            fail(run: run, .helperPath)
            return
        }
        guard !pinningFailed else {
            fail(run: run, .bundleCheck)
            return
        }
        let requirement: String
        if let pinnedRequirement {
            requirement = pinnedRequirement
        } else {
            let pinned = await Self.pin(bundlePath: paths.bundle, helperPath: paths.helper)
            // The result holds for the whole session, whether or not this run is still current.
            if let pinned {
                pinnedRequirement = pinned
            } else {
                pinningFailed = true
            }
            guard let pinned else {
                fail(run: run, .bundleCheck)
                return
            }
            requirement = pinned
        }
        guard run == generation else {
            return
        }
        let helperIsValid = await Self.helper(at: paths.helper, meets: requirement)
        guard run == generation else {
            return
        }
        guard helperIsValid else {
            fail(run: run, .helperCheck)
            return
        }
        launch(run: run, arguments: arguments)
    }

    /// The app bundle and the helper's executable, every symbolic link resolved, so that the
    /// file checked is the file the interpreter loads.
    private nonisolated static func resolvedPaths() -> (bundle: String, helper: String)? {
        guard let frameworks = Bundle.main.privateFrameworksURL,
              let bundle = realPath(Bundle.main.bundleURL.path(percentEncoded: false)),
              let helper = realPath(
                  frameworks
                      .appending(path: NowPlayingRemoteLaunch.frameworkName, directoryHint: .isDirectory)
                      .appending(path: NowPlayingRemoteLaunch.executableName, directoryHint: .notDirectory)
                      .path(percentEncoded: false)
              ) else {
            return nil
        }
        return (bundle, helper)
    }

    private nonisolated static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else {
            return nil
        }
        defer {
            free(resolved)
        }
        return String(cString: resolved)
    }

    // MARK: Signature checks

    /// Validates the running app, then the whole bundle (every architecture, nested code
    /// included) strictly, and returns the requirement that pins the helper's code hash and,
    /// in a release, holzBar's release certificate. `nil` when anything fails.
    @concurrent
    private nonisolated static func pin(bundlePath: String, helperPath: String) async -> String? {
        let bundleFlags = SecCSFlags(
            rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode
        ).union(.noNetworkAccess)
        guard let signer = runningSigner(), let bundle = staticCode(at: bundlePath) else {
            return nil
        }
        var bundleRequirement: SecRequirement?
        if signer == .release {
            let text = NowPlayingRemoteLaunch.releaseRequirement(identifier: NowPlayingRemoteLaunch.appIdentifier)
            guard let compiled = requirement(text) else {
                return nil
            }
            bundleRequirement = compiled
        }
        guard SecStaticCodeCheckValidityWithErrors(bundle, bundleFlags, bundleRequirement, nil) == errSecSuccess,
              let helper = staticCode(at: helperPath),
              let hash = signingInformation(of: helper)?[kSecCodeInfoUnique] as? Data else {
            return nil
        }
        return NowPlayingRemoteLaunch.requirement(codeDirectoryHash: Array(hash), signer: signer)
    }

    /// How the running app is signed, or `nil` when its signature does not hold or is neither
    /// holzBar's release signature nor ad hoc.
    private nonisolated static func runningSigner() -> NowPlayingRemoteLaunch.Signer? {
        var running: SecCode?
        var code: SecStaticCode?
        // The check of the running process comes first: it fails when the files on disk are no
        // longer the ones the process was started from, and what is read afterwards is read
        // from the code object that passed it.
        guard SecCodeCopySelf([], &running) == errSecSuccess,
              let running,
              SecCodeCheckValidity(running, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess,
              let code,
              let information = signingInformation(of: code),
              let flags = information[kSecCodeInfoFlags] as? UInt32,
              let release = requirement(
                  NowPlayingRemoteLaunch.releaseRequirement(identifier: NowPlayingRemoteLaunch.appIdentifier)
              ) else {
            return nil
        }
        let leaf = (information[kSecCodeInfoCertificates] as? [SecCertificate])?.first
        return NowPlayingRemoteLaunch.signer(
            codeDirectoryFlags: flags,
            meetsReleaseRequirement: SecCodeCheckValidity(running, [], release) == errSecSuccess,
            leafCertificateSHA256: leaf.map { Array(SHA256.hash(data: SecCertificateCopyData($0) as Data)) }
        )
    }

    private nonisolated static func requirement(_ text: String) -> SecRequirement? {
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &compiled) == errSecSuccess else {
            return nil
        }
        return compiled
    }

    /// Validates the helper alone strictly against `requirement`, for this Mac's architecture.
    @concurrent
    private nonisolated static func helper(at path: String, meets text: String) async -> Bool {
        guard let code = staticCode(at: path),
              let compiled = requirement(text) else {
            return false
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate).union(.noNetworkAccess)
        return SecStaticCodeCheckValidityWithErrors(code, flags, compiled, nil) == errSecSuccess
    }

    private nonisolated static func staticCode(at path: String) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &code) == errSecSuccess else {
            return nil
        }
        return code
    }

    private nonisolated static func signingInformation(of code: SecStaticCode) -> [CFString: Any]? {
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess,
              let information else {
            return nil
        }
        return information as? [CFString: Any]
    }

    // MARK: Running

    private func launch(run: Int, arguments: [String]) {
        let output = Pipe()
        let ended = Termination()
        // The process is configured only from the launch plan.
        let process = Process()
        process.executableURL = URL(filePath: Self.interpreterPath)
        process.arguments = arguments
        process.environment = NowPlayingRemoteLaunch.environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = output
        process.terminationHandler = { process in
            ended.finish(process.terminationStatus)
        }
        do {
            try process.run()
        } catch {
            fail(run: run, .launch)
            return
        }
        self.process = process
        logger.info("Now Playing helper started")
        let reader = output.fileHandleForReading
        task = Task { [weak self] in
            await Self.read(reader, ended: ended, run: run, bridge: self)
        }
    }

    /// What the reader found.
    private nonisolated enum Reading: Sendable {
        case line(String)
        case tooLong
    }

    /// Reads the output until it ends, splits it into lines and hands each to the bridge; then
    /// waits for the termination status. A read error counts as the end of the output.
    @concurrent
    private nonisolated static func read(
        _ reader: FileHandle,
        ended: Termination,
        run: Int,
        bridge: MediaRemoteBridge?
    ) async {
        defer {
            try? reader.close()
        }
        var line: [UInt8] = []
        do {
            for try await byte in reader.bytes {
                if byte != 0x0A {
                    line.append(byte)
                    if line.count > NowPlayingRemoteLaunch.maxLineBytes {
                        _ = await bridge?.received(.tooLong, run: run)
                        return
                    }
                    continue
                }
                guard !line.isEmpty else {
                    continue
                }
                // A line that is not UTF-8 is handed on as text the parser rejects.
                let text = String(bytes: line, encoding: .utf8) ?? "\u{FFFD}"
                line.removeAll(keepingCapacity: true)
                guard await bridge?.received(.line(text), run: run) == true else {
                    return
                }
            }
        } catch {
            // The end of the output.
        }
        let status = await ended.status()
        await bridge?.ended(status: status, run: run)
    }

    /// Hands on what the reader found; `false` when the run is no longer current.
    private func received(_ reading: Reading, run: Int) -> Bool {
        guard run == generation else {
            return false
        }
        switch reading {
        case .line(let text):
            onLine?(text)
            return run == generation
        case .tooLong:
            if let process, process.isRunning {
                process.terminate()
            }
            fail(run: run, .lineTooLong)
            return false
        }
    }

    private func ended(status: Int32, run: Int) {
        guard run == generation else {
            return
        }
        isActive = false
        process = nil
        task = nil
        logger.info("Now Playing helper ended with status \(status, privacy: .public)")
        onExit?(status)
    }

    /// Ends the run as unusable and says so once.
    private func fail(run: Int, _ reason: Unusable) {
        guard run == generation else {
            return
        }
        generation += 1
        isActive = false
        process = nil
        task = nil
        switch reason {
        case .helperPath: logger.notice("Now Playing helper is missing or its path is not acceptable")
        case .bundleCheck: logger.notice("Now Playing helper is unusable: the app bundle failed its signature check")
        case .helperCheck: logger.notice("Now Playing helper is unusable: it failed its signature check")
        case .launch: logger.notice("Now Playing helper could not be started")
        case .lineTooLong: logger.notice("Now Playing helper printed a line that is too long")
        }
        onUnusable?()
    }
}

/// The termination status of a process, awaited once.
private nonisolated final class Termination: Sendable {
    private struct State {
        var status: Int32?
        var waiter: CheckedContinuation<Int32, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Records the status and wakes the waiter.
    func finish(_ status: Int32) {
        let waiter = state.withLock { state in
            state.status = status
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume(returning: status)
    }

    /// The status, once the process ended.
    func status() async -> Int32 {
        await withCheckedContinuation { continuation in
            let known = state.withLock { state in
                if let status = state.status {
                    return Optional(status)
                }
                state.waiter = continuation
                return nil
            }
            if let known {
                continuation.resume(returning: known)
            }
        }
    }
}
