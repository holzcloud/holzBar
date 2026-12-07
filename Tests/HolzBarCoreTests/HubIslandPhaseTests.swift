// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("HubIslandPhase")
struct HubIslandPhaseTests {
    typealias Phase = HubIslandPhase

    /// A state with the given values, to start a test from.
    private func state(
        _ target: Phase.Target,
        animating: Bool = false,
        generation: Int = 0,
        live: Bool = false
    ) -> Phase.State {
        Phase.State(target: target, isAnimating: animating, generation: generation, isLive: live)
    }

    @Test("Opening from closed starts an animation towards the open hub with generation 1")
    func openFromClosed() {
        let next = Phase.reduce(Phase.State(), .open)
        #expect(next.target == .open)
        #expect(next.isAnimating)
        #expect(next.generation == 1)
        #expect(next.isOpen)
        #expect(!next.hasShadow)
        #expect(next.isPanelVisible)
        #expect(!next.ordersOut)
    }

    @Test("The open hub gets its shadow when its animation has finished, and opening twice changes nothing")
    func openSettles() {
        let opening = Phase.reduce(Phase.State(), .open)
        let settled = Phase.reduce(opening, .animationFinished(generation: 1))
        #expect(!settled.isAnimating)
        #expect(settled.hasShadow)
        #expect(settled.isOpen)
        #expect(Phase.reduce(settled, .open) == settled)
        // Also while it is still opening: no new generation.
        #expect(Phase.reduce(opening, .open) == opening)
    }

    @Test("Closing an open hub with nothing live returns to closed at once and orders the panel out when it finishes")
    func closeToClosed() {
        let open = state(.open, generation: 1)
        let closing = Phase.reduce(open, .close)
        #expect(closing.target == .closed)
        #expect(closing.isAnimating)
        #expect(closing.generation == 2)
        // From the first frame of closing the hub behaves as closed.
        #expect(!closing.isOpen)
        #expect(!closing.hasShadow)
        #expect(closing.isPanelVisible)
        #expect(!closing.ordersOut)
        let closed = Phase.reduce(closing, .animationFinished(generation: 2))
        #expect(closed.ordersOut)
        #expect(!closed.isPanelVisible)
        #expect(!closed.isAnimating)
    }

    @Test("Closing while closed changes nothing")
    func closeWhileClosed() {
        let closed = Phase.State()
        #expect(Phase.reduce(closed, .close) == closed)
        let closing = state(.closed, animating: true, generation: 3)
        #expect(Phase.reduce(closing, .close) == closing)
    }

    @Test("Closing an open hub while something is live returns to the live state, which has no shadow and stays on screen")
    func closeToLive() {
        let open = state(.open, generation: 1, live: true)
        let closing = Phase.reduce(open, .close)
        #expect(closing.target == .live)
        #expect(closing.isAnimating)
        #expect(closing.generation == 2)
        #expect(!closing.isOpen)
        let live = Phase.reduce(closing, .animationFinished(generation: 2))
        #expect(live.target == .live)
        #expect(!live.ordersOut)
        #expect(!live.hasShadow)
        #expect(live.isPanelVisible)
    }

    @Test("Opening during closing turns around; the old completion is ignored and the new one settles")
    func reopenDuringClosing() {
        let closing = Phase.reduce(state(.open, generation: 1), .close)
        let reopened = Phase.reduce(closing, .open)
        #expect(reopened.target == .open)
        #expect(reopened.isAnimating)
        #expect(reopened.generation == 3)
        #expect(reopened.isOpen)
        // The closing animation ends: it must not order the panel out.
        let stale = Phase.reduce(reopened, .animationFinished(generation: 2))
        #expect(stale == reopened)
        #expect(stale.isAnimating)
        #expect(!stale.ordersOut)
        #expect(stale.isPanelVisible)
        let settled = Phase.reduce(stale, .animationFinished(generation: 3))
        #expect(!settled.isAnimating)
        #expect(settled.hasShadow)
        #expect(!settled.ordersOut)
    }

    @Test("A completion that arrives twice, or for a generation that never ran, changes nothing")
    func strayCompletion() {
        let settled = Phase.reduce(Phase.reduce(Phase.State(), .open), .animationFinished(generation: 1))
        #expect(Phase.reduce(settled, .animationFinished(generation: 1)) == settled)
        #expect(Phase.reduce(settled, .animationFinished(generation: 9)) == settled)
        let opening = Phase.reduce(Phase.State(), .open)
        #expect(Phase.reduce(opening, .animationFinished(generation: 0)) == opening)
    }

    @Test("Resizing an open hub starts a new animation; resizing while closed or live changes nothing")
    func resize() {
        let open = state(.open, generation: 1)
        let resizing = Phase.reduce(open, .resize)
        #expect(resizing.target == .open)
        #expect(resizing.isAnimating)
        #expect(resizing.generation == 2)
        #expect(!resizing.hasShadow)
        let settled = Phase.reduce(resizing, .animationFinished(generation: 2))
        #expect(settled.hasShadow)
        #expect(Phase.reduce(Phase.State(), .resize) == Phase.State())
        let live = state(.live, generation: 4, live: true)
        #expect(Phase.reduce(live, .resize) == live)
    }

    @Test("A live activity widens the closed notch, and the end of the last one takes it back")
    func liveChanges() {
        let toLive = Phase.reduce(Phase.State(), .liveChanged(true))
        #expect(toLive.target == .live)
        #expect(toLive.isAnimating)
        #expect(toLive.generation == 1)
        #expect(toLive.isLive)
        #expect(toLive.isPanelVisible)
        let live = Phase.reduce(toLive, .animationFinished(generation: 1))
        #expect(live.target == .live)
        let toClosed = Phase.reduce(live, .liveChanged(false))
        #expect(toClosed.target == .closed)
        #expect(toClosed.isAnimating)
        #expect(toClosed.generation == 2)
        #expect(!toClosed.isLive)
        let closed = Phase.reduce(toClosed, .animationFinished(generation: 2))
        #expect(closed.ordersOut)
        // Nothing changes when the answer is the same.
        #expect(Phase.reduce(Phase.State(), .liveChanged(false)) == Phase.State())
        #expect(Phase.reduce(live, .liveChanged(true)) == live)
    }

    @Test("While the hub is open a change of live only records it, and closing then goes to the right place")
    func liveWhileOpen() {
        let open = state(.open, generation: 1)
        let recorded = Phase.reduce(open, .liveChanged(true))
        #expect(recorded.target == .open)
        #expect(recorded.generation == 1)
        #expect(!recorded.isAnimating)
        #expect(recorded.isLive)
        #expect(Phase.reduce(recorded, .close).target == .live)
        let ended = Phase.reduce(recorded, .liveChanged(false))
        #expect(ended.isLive == false)
        #expect(Phase.reduce(ended, .close).target == .closed)
    }

    @Test("When the last live activity ends during a closing towards live, the closing retargets to closed")
    func liveEndsDuringClosing() {
        let closing = Phase.reduce(state(.open, generation: 1, live: true), .close)
        #expect(closing.target == .live)
        let retargeted = Phase.reduce(closing, .liveChanged(false))
        #expect(retargeted.target == .closed)
        #expect(retargeted.isAnimating)
        #expect(retargeted.generation == 3)
        #expect(!retargeted.isLive)
        // The first closing's completion is stale now.
        #expect(Phase.reduce(retargeted, .animationFinished(generation: 2)) == retargeted)
        let closed = Phase.reduce(retargeted, .animationFinished(generation: 3))
        #expect(closed.ordersOut)
    }

    @Test("A live activity that starts during a closing towards closed retargets to live")
    func liveStartsDuringClosing() {
        let closing = Phase.reduce(state(.open, generation: 1), .close)
        #expect(closing.target == .closed)
        let retargeted = Phase.reduce(closing, .liveChanged(true))
        #expect(retargeted.target == .live)
        #expect(retargeted.generation == 3)
        #expect(retargeted.isLive)
        let live = Phase.reduce(retargeted, .animationFinished(generation: 3))
        #expect(live.target == .live)
        #expect(!live.ordersOut)
    }

    @Test("Opening from the live state is an ordinary opening")
    func openFromLive() {
        let live = state(.live, generation: 2, live: true)
        let opening = Phase.reduce(live, .open)
        #expect(opening.target == .open)
        #expect(opening.generation == 3)
        #expect(opening.isLive)
    }

    @Test("A fallback completion of the current generation settles a transition whose animation never reported its end")
    func fallbackSettlesTheCurrentGeneration() {
        let opening = Phase.reduce(Phase.State(), .open)
        let settled = Phase.reduce(opening, .animationFinished(generation: opening.generation))
        #expect(!settled.isAnimating)
        #expect(settled.hasShadow)
        let closing = Phase.reduce(settled, .close)
        let closed = Phase.reduce(closing, .animationFinished(generation: closing.generation))
        #expect(closed.ordersOut)
        #expect(!closed.isPanelVisible)
    }

    @Test("A late fallback completion of an old generation is ignored and cannot order out or settle the newer transition")
    func lateFallbackOfAnOldGenerationIsIgnored() {
        // The closing (generation 2) armed a fallback; the hub opens again (generation 3) before it fires.
        let closing = Phase.reduce(state(.open, generation: 1), .close)
        let reopened = Phase.reduce(closing, .open)
        let late = Phase.reduce(reopened, .animationFinished(generation: closing.generation))
        #expect(late == reopened)
        #expect(late.isAnimating)
        #expect(!late.ordersOut)
        #expect(late.isPanelVisible)
        // The newer transition's own fallback still settles it.
        #expect(Phase.reduce(late, .animationFinished(generation: reopened.generation)).hasShadow)
    }

    @Test("The fallback after the real completion changes nothing, so it cannot order the panel out twice")
    func fallbackAfterTheRealCompletionIsIgnored() {
        let closing = Phase.reduce(state(.open, generation: 1), .close)
        let closed = Phase.reduce(closing, .animationFinished(generation: closing.generation))
        #expect(closed.ordersOut)
        #expect(Phase.reduce(closed, .animationFinished(generation: closing.generation)) == closed)
        // Nor does it undo a hub that opened again after the closing finished.
        let reopened = Phase.reduce(closed, .open)
        #expect(Phase.reduce(reopened, .animationFinished(generation: closing.generation)) == reopened)
    }

    @Test("A transition starts exactly when an animation runs with a new generation")
    func startsTransition() {
        let closed = Phase.State()
        let opening = Phase.reduce(closed, .open)
        #expect(Phase.startsTransition(from: closed, to: opening))
        let settled = Phase.reduce(opening, .animationFinished(generation: opening.generation))
        #expect(!Phase.startsTransition(from: opening, to: settled))
        // A change of live that is only recorded while the hub is open starts nothing.
        let recorded = Phase.reduce(settled, .liveChanged(true))
        #expect(!Phase.startsTransition(from: settled, to: recorded))
        // An event that changes nothing starts nothing.
        #expect(!Phase.startsTransition(from: opening, to: Phase.reduce(opening, .open)))
        // A turn around during a closing replaces the running animation with a new generation.
        let closing = Phase.reduce(settled, .close)
        #expect(Phase.startsTransition(from: closing, to: Phase.reduce(closing, .open)))
    }

    @Test("A spring's settling time follows the decay of its envelope")
    func settlingTime() {
        // Response 1 s, damping 0.5: the envelope falls to 1 / e after 1 / (0.5 * 2π) s.
        let time = Phase.settlingTime(response: 1, damping: 0.5, threshold: exp(-1))
        #expect(abs(time - 1 / (0.5 * 2 * Double.pi)) < 1e-9)
        // A smaller threshold, a longer response and a lower damping each take longer.
        #expect(Phase.settlingTime(response: 1, damping: 0.5, threshold: 0.001) > time)
        #expect(Phase.settlingTime(response: 2, damping: 0.5, threshold: exp(-1)) > time)
        #expect(Phase.settlingTime(response: 1, damping: 0.25, threshold: exp(-1)) > time)
    }

    @Test("The fallback waits longer than every spring and every content curve of the island, by the margin")
    func fallbackDelayCoversTheLongestMotion() {
        let island = DesignTokens.Island.self
        let threshold = island.settleThreshold
        let springs = [
            Phase.settlingTime(response: island.openWidthResponse, damping: island.openWidthDamping, threshold: threshold),
            Phase.settlingTime(response: island.openHeightResponse, damping: island.openHeightDamping, threshold: threshold),
            island.contentOutDuration
                + Phase.settlingTime(response: island.closeResponse, damping: island.closeDamping, threshold: threshold),
            island.contentDelay + island.contentInDuration,
        ]
        let longest = springs.max() ?? 0
        #expect(Phase.completionFallbackDelay >= longest + island.completionMargin - 1e-9)
        #expect(Phase.completionFallbackDelay > springs.max() ?? 0)
        // It is one wait of about a second, not a poll: longer than any motion, shorter than 3 s.
        #expect(Phase.completionFallbackDelay > 1)
        #expect(Phase.completionFallbackDelay < 3)
    }

    @Test("The fallback also covers the plain ease of Bounce off, for an opening and for a closing, by the margin")
    func fallbackDelayCoversThePlainEase() {
        let island = DesignTokens.Island.self
        #expect(island.plainEaseDuration == 0.3)
        let open = island.plainEaseDuration
        let close = island.contentOutDuration + island.plainEaseDuration
        #expect(Phase.completionFallbackDelay >= open + island.completionMargin - 1e-9)
        #expect(Phase.completionFallbackDelay >= close + island.completionMargin - 1e-9)
        // Still one wait, longer than the ease and shorter than 3 s.
        #expect(Phase.completionFallbackDelay > close)
        #expect(Phase.completionFallbackDelay < 3)
    }

    @Test("The targets are ordered closed, live, open")
    func targetOrder() {
        #expect(Phase.Target.closed < Phase.Target.live)
        #expect(Phase.Target.live < Phase.Target.open)
    }
}
