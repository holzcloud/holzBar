// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("Relaunch")
struct RelaunchTests {
    @Test("The previous instance is handed over in the environment")
    func previousInstanceIsHandedOver() {
        #expect(Relaunch.previousPID(in: Relaunch.environment(previousPID: 4242)) == 4242)
    }

    @Test("A launch without a hand-off has no previous instance")
    func launchWithoutHandOff() {
        #expect(Relaunch.previousPID(in: [:]) == nil)
        #expect(Relaunch.previousPID(in: ["PATH": "/usr/bin"]) == nil)
    }

    @Test("The Screen Recording request is handed over")
    func screenRecordingRequestIsHandedOver() {
        for request in [Relaunch.ScreenRecordingRequest.register, .grant] {
            let environment = Relaunch.environment(previousPID: 4242, screenRecording: request)
            #expect(Relaunch.screenRecordingRequest(in: environment) == request)
        }
        #expect(Relaunch.screenRecordingRequest(in: Relaunch.environment(previousPID: 4242)) == nil)
        #expect(Relaunch.screenRecordingRequest(in: [Relaunch.screenRecordingKey: "yes"]) == nil)
    }

    @Test("A malformed hand-off is ignored")
    func malformedHandOffIsIgnored() {
        for value in ["abc", "0", "-5", "99999999999", ""] {
            #expect(Relaunch.previousPID(in: [Relaunch.previousInstanceKey: value]) == nil)
        }
    }
}
