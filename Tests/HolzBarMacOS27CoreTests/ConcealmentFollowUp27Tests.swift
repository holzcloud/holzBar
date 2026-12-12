// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Testing
@testable import HolzBarMacOS27Core

@Suite("ConcealmentFollowUp27")
struct ConcealmentFollowUp27Tests {
    static let display = CGRect(x: 0, y: 0, width: 1512, height: 982)

    private func basis(
        target: [Set<String>] = [["hidden.app"]],
        activeDisplayID: CGDirectDisplayID? = 1,
        displayFrames: [CGDirectDisplayID: CGRect] = [1: display],
        isFullscreen: Bool = false
    ) -> ConcealmentFollowUp27.Basis {
        ConcealmentFollowUp27.Basis(
            target: target,
            activeDisplayID: activeDisplayID,
            displayFrames: displayFrames,
            isFullscreen: isFullscreen
        )
    }

    /// A follow-up that has run once, for the default basis.
    private func followedUp() -> ConcealmentFollowUp27 {
        var followUp = ConcealmentFollowUp27()
        _ = followUp.needsFollowUp(basis: basis(), barMayHaveChanged: true, onlySettingsChanged: false)
        return followUp
    }

    @Test("An update not started by Settings alone always needs its follow-up")
    func otherUpdatesAlwaysFollowUp() {
        var followUp = followedUp()
        let repeated = followUp.needsFollowUp(basis: basis(), barMayHaveChanged: false, onlySettingsChanged: false)
        #expect(repeated)
    }

    @Test("An update not started by Settings alone follows up right after a skipped one")
    func otherUpdatesFollowUpAfterASkip() {
        var followUp = followedUp()
        let skipped = followUp.needsFollowUp(basis: basis(), barMayHaveChanged: false, onlySettingsChanged: true)
        let other = followUp.needsFollowUp(basis: basis(), barMayHaveChanged: false, onlySettingsChanged: false)
        #expect(!skipped)
        #expect(other)
    }

    @Test("The first Settings update needs its follow-up")
    func firstSettingsUpdate() {
        var followUp = ConcealmentFollowUp27()
        let first = followUp.needsFollowUp(basis: basis(), barMayHaveChanged: false, onlySettingsChanged: true)
        #expect(first)
    }

    @Test("A Settings update with an equal basis and no bar change skips it")
    func unchangedSettingsUpdate() {
        var followUp = followedUp()
        let needed = followUp.needsFollowUp(basis: basis(), barMayHaveChanged: false, onlySettingsChanged: true)
        #expect(!needed)
    }

    @Test("A Settings update that may have changed the bar needs its follow-up")
    func settingsUpdateWithBarChange() {
        var followUp = followedUp()
        let needed = followUp.needsFollowUp(basis: basis(), barMayHaveChanged: true, onlySettingsChanged: true)
        #expect(needed)
    }

    @Test("A Settings update with another target needs its follow-up")
    func anotherTarget() {
        var followUp = followedUp()
        let changed = basis(target: [["other.app"]])
        let needed = followUp.needsFollowUp(basis: changed, barMayHaveChanged: false, onlySettingsChanged: true)
        #expect(needed)
    }

    @Test("A Settings update with another active menu bar display needs its follow-up")
    func anotherActiveDisplay() {
        var followUp = followedUp()
        let changed = basis(activeDisplayID: 2)
        let needed = followUp.needsFollowUp(basis: changed, barMayHaveChanged: false, onlySettingsChanged: true)
        #expect(needed)
    }

    @Test("A Settings update with another display frame needs its follow-up")
    func anotherDisplayFrame() {
        var followUp = followedUp()
        let changed = basis(displayFrames: [1: CGRect(x: 0, y: 0, width: 1920, height: 1080)])
        let needed = followUp.needsFollowUp(basis: changed, barMayHaveChanged: false, onlySettingsChanged: true)
        #expect(needed)
    }

    @Test("A Settings update with another fullscreen state needs its follow-up")
    func anotherFullscreenState() {
        var followUp = followedUp()
        let changed = basis(isFullscreen: true)
        let needed = followUp.needsFollowUp(basis: changed, barMayHaveChanged: false, onlySettingsChanged: true)
        #expect(needed)
    }

    @Test("The basis of any update that followed up counts as the last one")
    func basisOfAnotherUpdateCounts() {
        var followUp = ConcealmentFollowUp27()
        _ = followUp.needsFollowUp(basis: basis(isFullscreen: true), barMayHaveChanged: false, onlySettingsChanged: false)
        let needed = followUp.needsFollowUp(basis: basis(isFullscreen: true), barMayHaveChanged: false, onlySettingsChanged: true)
        #expect(!needed)
    }

    @Test("After a follow-up for a new basis, the same basis again skips it")
    func newBasisIsKept() {
        var followUp = followedUp()
        let changed = basis(activeDisplayID: 2)
        let first = followUp.needsFollowUp(basis: changed, barMayHaveChanged: false, onlySettingsChanged: true)
        let second = followUp.needsFollowUp(basis: changed, barMayHaveChanged: false, onlySettingsChanged: true)
        #expect(first)
        #expect(!second)
    }
}
