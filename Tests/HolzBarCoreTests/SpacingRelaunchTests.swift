// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("SpacingRelaunch")
struct SpacingRelaunchTests {
    typealias Owner = SpacingRelaunch.Owner

    @Test("A skipped owner does not stop the others")
    func skippedOwnerDoesNotStopTheOthers() {
        let owners = [
            Owner(pid: 10, bundleIdentifier: "com.apple.controlcenter"),
            Owner(pid: 20, bundleIdentifier: "com.example.first"),
            Owner(pid: 30, bundleIdentifier: "com.holzcloud.holzBar"),
            Owner(pid: 40, bundleIdentifier: "com.example.second"),
        ]
        #expect(SpacingRelaunch.processesToRelaunch(owners: owners, ownPID: 30) == [20, 40])
    }

    @Test("A respawned app counts as relaunched")
    func respawnedAppCountsAsRelaunched() {
        #expect(SpacingRelaunch.isRelaunched(oldPID: 10, bundleID: "a", running: [(pid: 11, bundleID: "a", isTerminated: false)]))
        // Only the old process, still quitting: launch it.
        #expect(!SpacingRelaunch.isRelaunched(oldPID: 10, bundleID: "a", running: [(pid: 10, bundleID: "a", isTerminated: false)]))
        // A new instance that has already terminated does not count.
        #expect(!SpacingRelaunch.isRelaunched(oldPID: 10, bundleID: "a", running: [(pid: 11, bundleID: "a", isTerminated: true)]))
        // Another app does not count.
        #expect(!SpacingRelaunch.isRelaunched(oldPID: 10, bundleID: "a", running: [(pid: 12, bundleID: "b", isTerminated: false)]))
    }

    @Test("holzBar itself is never relaunched")
    func ownProcessIsNeverRelaunched() {
        let owners = [
            Owner(pid: 30, bundleIdentifier: "com.example.renamed"),
            Owner(pid: 31, bundleIdentifier: nil),
            Owner(pid: 50, bundleIdentifier: "com.example.app"),
        ]
        #expect(SpacingRelaunch.processesToRelaunch(owners: owners, ownPID: 30) == [31, 50])
        #expect(SpacingRelaunch.processesToRelaunch(owners: owners, ownPID: 31) == [30, 50])
    }

    @Test("Control Center, SystemUIServer and MenuBarAgent are never relaunched")
    func systemProcessesAreNeverRelaunched() {
        let owners = [
            Owner(pid: 5, bundleIdentifier: "com.apple.MenuBarAgent"),
            Owner(pid: 6, bundleIdentifier: "com.apple.controlcenter"),
            Owner(pid: 7, bundleIdentifier: "com.apple.Spotlight"),
            Owner(pid: 8, bundleIdentifier: "com.apple.systemuiserver"),
            Owner(pid: 9, bundleIdentifier: "com.apple.TextInputMenuAgent"),
        ]
        // Spotlight and TextInputMenuAgent quit when asked; SystemUIServer ignores the request
        // and Control Center cancels it, so asking them only cost the quit timeout.
        #expect(SpacingRelaunch.processesToRelaunch(owners: owners, ownPID: 1) == [7, 9])
    }

    @Test("The progress ends before a failure is reported")
    func progressEndsBeforeTheFailureIsReported() async {
        struct Failure: Error { }
        var events = [String]()
        await SpacingRelaunch.apply {
            events.append("apply")
            throw Failure()
        } finished: {
            events.append("finished")
        } reportFailure: { error in
            // The report is an alert that waits for the user, who may not see it while
            // another app is active; the progress must not wait for it.
            events.append(error is Failure ? "report" : "wrong error")
        }
        #expect(events == ["apply", "finished", "report"])
    }

    @Test("The progress ends once the spacing is applied, with nothing to report")
    func progressEndsAfterSuccess() async {
        var events = [String]()
        await SpacingRelaunch.apply {
            events.append("apply")
        } finished: {
            events.append("finished")
        } reportFailure: { _ in
            events.append("report")
        }
        #expect(events == ["apply", "finished"])
    }

    @Test("Each process is returned once, sorted by pid")
    func distinctAndSorted() {
        let owners = [
            Owner(pid: 90, bundleIdentifier: "com.example.c"),
            Owner(pid: 20, bundleIdentifier: "com.example.a"),
            Owner(pid: 90, bundleIdentifier: "com.example.c"),
            Owner(pid: 40, bundleIdentifier: "com.example.b"),
            Owner(pid: 20, bundleIdentifier: "com.example.a"),
        ]
        #expect(SpacingRelaunch.processesToRelaunch(owners: owners, ownPID: 1) == [20, 40, 90])
    }

    @Test("An owner without a bundle identifier is still returned")
    func ownerWithoutBundleIdentifier() {
        let owners = [
            Owner(pid: 12, bundleIdentifier: nil),
            Owner(pid: 11, bundleIdentifier: "com.example.app"),
        ]
        #expect(SpacingRelaunch.processesToRelaunch(owners: owners, ownPID: 1) == [11, 12])
    }

    @Test("Waiting returns at once when the event has already happened")
    func eventAlreadyHappened() async {
        let clock = ContinuousClock()
        let start = clock.now
        let happened = await SpacingRelaunch.waitUntil(timeout: .seconds(5)) {}
        #expect(happened)
        #expect(clock.now - start < .seconds(4))
    }

    @Test("Waiting returns as soon as the event happens")
    func eventHappensLater() async {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        let yielder = Task {
            try? await Task.sleep(for: .milliseconds(20))
            continuation.yield()
            continuation.finish()
        }
        let clock = ContinuousClock()
        let start = clock.now
        let happened = await SpacingRelaunch.waitUntil(timeout: .seconds(30)) {
            for await _ in stream {
                return
            }
        }
        await yielder.value
        #expect(happened)
        #expect(clock.now - start < .seconds(5))
    }

    @Test("Waiting gives up at the timeout")
    func waitingGivesUpAtTheTimeout() async {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        let happened = await SpacingRelaunch.waitUntil(timeout: .milliseconds(50)) {
            for await _ in stream {
                return
            }
        }
        continuation.finish()
        #expect(!happened)
    }

    @Test("A cancelled wait returns at once")
    func cancelledWaitReturnsAtOnce() async {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        let clock = ContinuousClock()
        let start = clock.now
        let wait = Task {
            await SpacingRelaunch.waitUntil(timeout: .seconds(30)) {
                for await _ in stream {
                    return
                }
            }
        }
        wait.cancel()
        let happened = await wait.value
        continuation.finish()
        #expect(!happened)
        #expect(clock.now - start < .seconds(5))
    }

    @Test("An app gets 10 seconds to quit")
    func quitTimeoutIsTenSeconds() {
        #expect(SpacingRelaunch.quitTimeout == .seconds(10))
    }

    @Test("No offset removes the spacing preferences")
    func noOffsetRemovesThePreferences() {
        #expect(SpacingRelaunch.spacingPreferenceValue(forOffset: 0) == nil)
    }

    @Test("An offset is added to macOS's default")
    func offsetIsAddedToTheDefault() {
        #expect(SpacingRelaunch.spacingPreferenceValue(forOffset: 4) == 20)
        #expect(SpacingRelaunch.spacingPreferenceValue(forOffset: -8) == 8)
    }

    @Test("Both spacing keys are written")
    func bothSpacingKeysAreWritten() {
        #expect(SpacingRelaunch.spacingPreferenceKeys == ["NSStatusItemSpacing", "NSStatusItemSelectionPadding"])
        #expect(SpacingRelaunch.defaultSpacing == 16)
    }
}
