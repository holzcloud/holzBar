// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("ReopenGate")
struct ReopenGateTests {
    private let start = ContinuousClock.now

    private func decide(
        _ sender: String?,
        _ originalSender: String? = nil,
        after elapsed: Duration? = nil
    ) -> ReopenGate.Decision {
        ReopenGate.decide(
            sender: sender,
            originalSender: originalSender,
            now: start + (elapsed ?? .zero),
            lastOpened: elapsed == nil ? nil : start
        )
    }

    @Test(
        "Each launcher as sender opens Settings",
        arguments: [
            "com.apple.dock",
            "com.apple.finder",
            "com.apple.Spotlight",
            "com.apple.apps.launcher",
            "com.apple.launchpad.launcher",
            "com.apple.campo",
        ]
    )
    func eachLauncherOpensSettings(launcher: String) {
        #expect(ReopenGate.isLauncher(launcher))
        #expect(decide(launcher) == .openSettings)
        #expect(decide(nil, launcher) == .openSettings)
    }

    @Test("The launcher list has exactly the six launchers")
    func launcherList() {
        #expect(ReopenGate.launchers.count == 6)
        #expect(Set(ReopenGate.launchers.map { $0.lowercased() }).count == 6)
    }

    @Test("Identifiers compare without regard to case")
    func caseInsensitive() {
        #expect(decide("COM.APPLE.DOCK") == .openSettings)
        #expect(decide("com.apple.spotlight") == .openSettings)
        #expect(decide(nil, "Com.Apple.Finder") == .openSettings)
    }

    @Test("An original sender alone decides when the sender is unknown")
    func originalSenderAlone() {
        #expect(decide(nil, "com.apple.finder") == .openSettings)
        #expect(decide(nil, "com.apple.Siri") == .ignore(.notUserLaunch))
    }

    @Test("Two launchers open Settings")
    func twoLaunchers() {
        #expect(decide("com.apple.dock", "com.apple.finder") == .openSettings)
    }

    @Test(
        "A non-launcher in either position is not a user launch",
        arguments: ["com.apple.Siri", "com.apple.shortcuts", "com.apple.Terminal", "com.raycast.macos"]
    )
    func nonLauncherInEitherPosition(other: String) {
        #expect(!ReopenGate.isLauncher(other))
        #expect(decide(other) == .ignore(.notUserLaunch))
        #expect(decide(nil, other) == .ignore(.notUserLaunch))
        #expect(decide("com.apple.dock", other) == .ignore(.notUserLaunch))
        #expect(decide(other, "com.apple.dock") == .ignore(.notUserLaunch))
    }

    @Test("Identifiers that only contain a launcher's name are not launchers")
    func noSubstringMatch() {
        #expect(decide("com.apple.dock.extra") == .ignore(.notUserLaunch))
        #expect(decide("com.example.finder") == .ignore(.notUserLaunch))
        #expect(decide("") == .ignore(.notUserLaunch))
    }

    @Test("A reopen with no known identity is ignored as unknown")
    func unknownSender() {
        #expect(decide(nil, nil) == .ignore(.unknownSender))
        #expect(decide(nil, nil, after: .seconds(10)) == .ignore(.unknownSender))
    }

    @Test("A reopen less than two seconds after the last opening is rate limited")
    func rateLimitedJustBefore() {
        #expect(decide("com.apple.dock", after: .zero) == .ignore(.rateLimited))
        #expect(decide("com.apple.dock", after: .milliseconds(1999)) == .ignore(.rateLimited))
    }

    @Test("A reopen exactly two seconds or later after the last opening opens Settings")
    func allowedFromTwoSeconds() {
        #expect(ReopenGate.minimumInterval == .seconds(2))
        #expect(decide("com.apple.dock", after: .seconds(2)) == .openSettings)
        #expect(decide("com.apple.dock", after: .seconds(60)) == .openSettings)
    }

    @Test("An ignored reopen does not move the rate limit window")
    func ignoredReopenDoesNotMoveTheWindow() {
        // The caller records only openings; an ignored reopen at 1.5 s leaves the last
        // opening at the start, so a reopen at 2 s opens Settings.
        var lastOpened: ContinuousClock.Instant? = start
        var opened = 0
        for (offset, sender) in [(Duration.milliseconds(1500), "com.apple.dock"), (.seconds(2), "com.apple.dock")] {
            let now = start + offset
            let decision = ReopenGate.decide(sender: sender, originalSender: nil, now: now, lastOpened: lastOpened)
            if decision == .openSettings {
                opened += 1
                lastOpened = now
            }
        }
        #expect(opened == 1)
        #expect(lastOpened == start + .seconds(2))
    }

    @Test("Not a user launch is reported before rate limited")
    func notUserLaunchBeforeRateLimited() {
        #expect(decide("com.apple.Siri", after: .milliseconds(100)) == .ignore(.notUserLaunch))
        #expect(decide("com.apple.dock", "com.apple.shortcuts", after: .zero) == .ignore(.notUserLaunch))
    }

    @Test("Unknown sender is reported before rate limited")
    func unknownBeforeRateLimited() {
        #expect(decide(nil, nil, after: .zero) == .ignore(.unknownSender))
    }

    @Test("The reasons have stable, log-safe raw values")
    func reasonRawValues() {
        #expect(ReopenGate.Reason.unknownSender.rawValue == "unknown sender")
        #expect(ReopenGate.Reason.notUserLaunch.rawValue == "not a user launch")
        #expect(ReopenGate.Reason.rateLimited.rawValue == "rate limited")
    }
}
