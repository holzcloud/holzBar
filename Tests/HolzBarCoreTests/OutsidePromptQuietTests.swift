// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("OutsidePromptQuiet")
struct OutsidePromptQuietTests {
    private let start = ContinuousClock.now

    @Test("Without a refusal another app may raise the question")
    func allowsByDefault() {
        #expect(OutsidePromptQuiet().allowsPrompt(at: start))
    }

    @Test("After a refusal nothing from outside asks for 30 seconds")
    func quietAfterRefusal() {
        var quiet = OutsidePromptQuiet()
        quiet.refused(at: start)
        #expect(!quiet.allowsPrompt(at: start))
        #expect(!quiet.allowsPrompt(at: start.advanced(by: .seconds(29))))
        #expect(quiet.allowsPrompt(at: start.advanced(by: .seconds(30))))
        #expect(OutsidePromptQuiet.period == .seconds(30))
    }

    @Test("A later refusal starts the wait again")
    func refusalRestartsTheWait() {
        var quiet = OutsidePromptQuiet()
        quiet.refused(at: start)
        quiet.refused(at: start.advanced(by: .seconds(40)))
        #expect(!quiet.allowsPrompt(at: start.advanced(by: .seconds(60))))
        #expect(quiet.allowsPrompt(at: start.advanced(by: .seconds(70))))
    }
}
