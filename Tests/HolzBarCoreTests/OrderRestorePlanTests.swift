// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("OrderRestorePlan")
struct OrderRestorePlanTests {
    private enum Section: Hashable {
        case visible
        case hidden
        case alwaysHidden
    }

    private static let sections: [Section] = [.visible, .hidden, .alwaysHidden]

    private func takesPart(
        isOnScreen: Bool = true,
        isControlItem: Bool = false,
        isInUUIDNamespace: Bool = false,
        isHeldByMacOS: Bool = false,
        isTemporarilyShown: Bool = false,
        isProvisionalPlaceholder: Bool = false
    ) -> Bool {
        OrderRestorePlan.takesPart(
            isOnScreen: isOnScreen,
            isControlItem: isControlItem,
            isInUUIDNamespace: isInUUIDNamespace,
            isHeldByMacOS: isHeldByMacOS,
            isTemporarilyShown: isTemporarilyShown,
            isProvisionalPlaceholder: isProvisionalPlaceholder
        )
    }

    private func entries(_ pairs: [(String, Section?)]) -> [(key: String, section: Section?)] {
        pairs.map { (key: $0.0, section: $0.1) }
    }

    // MARK: Which items take part

    @Test("An ordinary item on screen takes part")
    func ordinaryItemTakesPart() {
        #expect(takesPart())
    }

    @Test("Each exclusion keeps an item out on its own")
    func eachExclusionKeepsAnItemOut() {
        #expect(!takesPart(isOnScreen: false))
        #expect(!takesPart(isControlItem: true))
        #expect(!takesPart(isInUUIDNamespace: true))
        #expect(!takesPart(isHeldByMacOS: true))
        #expect(!takesPart(isTemporarilyShown: true))
        #expect(!takesPart(isProvisionalPlaceholder: true))
    }

    // MARK: The moves

    @Test("A bar in the saved order needs no move")
    func noMovesInOrder() {
        let current = entries([("a", .visible), ("b", .visible), ("c", .hidden)])
        #expect(OrderRestorePlan.steps(entries: current, sectionOrder: Self.sections, saved: ["a", "b", "c"]).isEmpty)
    }

    @Test("Without a saved order nothing moves")
    func noSavedOrderNoMoves() {
        let current = entries([("a", .visible), ("b", .visible)])
        #expect(OrderRestorePlan.steps(entries: current, sectionOrder: Self.sections, saved: []).isEmpty)
    }

    @Test("A displaced item goes back next to its saved predecessor, in its own section")
    func displacedItemGoesBack() {
        let current = entries([("b", .visible), ("c", .visible), ("a", .visible)])
        let steps = OrderRestorePlan.steps(entries: current, sectionOrder: Self.sections, saved: ["a", "b", "c"])
        #expect(steps.count == 1)
        #expect(steps.first?.section == .visible)
        #expect(steps.first?.step == ItemOrder.Step(key: "a", anchor: .before("b")))
    }

    @Test("A section is compared with the saved order alone: no step names an item of another section")
    func sectionsAreSeparate() {
        // The saved order interleaves the sections; each section only needs its own keys in order.
        let saved = ["a", "x", "b", "y"]
        let current = entries([("b", .visible), ("a", .visible), ("y", .hidden), ("x", .hidden)])
        let steps = OrderRestorePlan.steps(entries: current, sectionOrder: Self.sections, saved: saved)
        #expect(steps.map(\.section) == [.visible, .hidden])
        for (section, step) in steps {
            let own = Set(current.filter { $0.section == section }.map(\.key))
            let anchorKey = switch step.anchor {
            case .after(let key), .before(let key): key
            }
            #expect(own.contains(step.key))
            #expect(own.contains(anchorKey))
        }
    }

    @Test("The moves come section by section in the order given")
    func movesFollowTheSectionOrder() {
        let saved = ["a", "b", "c", "d"]
        let current = entries([("b", .alwaysHidden), ("a", .alwaysHidden), ("d", .visible), ("c", .visible)])
        let visibleFirst = OrderRestorePlan.steps(entries: current, sectionOrder: [.visible, .alwaysHidden], saved: saved)
        #expect(visibleFirst.map(\.section) == [.visible, .alwaysHidden])
        let hiddenFirst = OrderRestorePlan.steps(entries: current, sectionOrder: [.alwaysHidden, .visible], saved: saved)
        #expect(hiddenFirst.map(\.section) == [.alwaysHidden, .visible])
    }

    @Test("An item the cache does not know, and a section outside the order, take no part")
    func unknownSectionsTakeNoPart() {
        let current = entries([("b", nil), ("a", nil), ("d", .hidden), ("c", .hidden)])
        #expect(OrderRestorePlan.steps(entries: current, sectionOrder: [.visible], saved: ["a", "b", "c", "d"]).isEmpty)
        let hidden = OrderRestorePlan.steps(entries: current, sectionOrder: Self.sections, saved: ["a", "b", "c", "d"])
        #expect(hidden.map(\.section) == [.hidden])
        #expect(hidden.count == 1)
        #expect(["c", "d"].contains(hidden.first?.step.key))
    }

    @Test("A key the saved order does not know never moves")
    func unknownKeysNeverMove() {
        let current = entries([("new", .visible), ("b", .visible), ("a", .visible)])
        let steps = OrderRestorePlan.steps(entries: current, sectionOrder: Self.sections, saved: ["a", "b"])
        #expect(!steps.contains { $0.step.key == "new" })
    }

    // MARK: Going on after a move

    @Test("The first move needs no new look at the guard")
    func firstMoveAsksNothing() {
        var asked = false
        let goes = OrderRestorePlan.mayContinue(movesTried: 0) {
            asked = true
            return .stopped(.dragging)
        }
        #expect(goes)
        #expect(!asked)
    }

    @Test("After a move a go and a wait for time or budget go on, a hold and a stop do not")
    func afterAMove() {
        let later = ContinuousClock.now + .seconds(5)
        #expect(OrderRestorePlan.mayContinue(movesTried: 1) { .go })
        for reason in [OrderRestoreGuard.Reason.quiet, .cooldown, .moveBudget, .notSettled] {
            #expect(OrderRestorePlan.mayContinue(movesTried: 2) { .wait(reason, until: later) })
        }
        #expect(!OrderRestorePlan.mayContinue(movesTried: 1) { .wait(.userHold, until: later) })
        for reason in [OrderRestoreGuard.Reason.dragging, .buttonDown, .unsavedArrangement, .settingOff, .managerOff] {
            #expect(!OrderRestorePlan.mayContinue(movesTried: 1) { .stopped(reason) })
        }
    }

    @Test("A refused move counts as tried")
    func refusedMoveCountsAsTried() {
        let later = ContinuousClock.now + .seconds(5)
        #expect(!OrderRestorePlan.mayContinue(movesTried: 1) { .wait(.userHold, until: later) })
    }

    // MARK: How a pass counts

    @Test("A failed move, or every move refused, is a failed pass")
    func failedPass() {
        #expect(OrderRestorePlan.outcome(moved: 0, refused: 0, isInterrupted: false, hasFailed: true) == .failed)
        #expect(OrderRestorePlan.outcome(moved: 2, refused: 0, isInterrupted: true, hasFailed: true) == .failed)
        #expect(OrderRestorePlan.outcome(moved: 0, refused: 3, isInterrupted: false, hasFailed: false) == .failed)
    }

    @Test("A pass the user interrupted is no failure, also when nothing moved")
    func interruptedPass() {
        #expect(OrderRestorePlan.outcome(moved: 1, refused: 0, isInterrupted: true, hasFailed: false) == .interrupted)
        #expect(OrderRestorePlan.outcome(moved: 0, refused: 2, isInterrupted: true, hasFailed: false) == .interrupted)
    }

    @Test("Moves made, some of them refused, or nothing to do is a good pass")
    func goodPass() {
        #expect(OrderRestorePlan.outcome(moved: 2, refused: 1, isInterrupted: false, hasFailed: false) == .good)
        #expect(OrderRestorePlan.outcome(moved: 1, refused: 0, isInterrupted: false, hasFailed: false) == .good)
        #expect(OrderRestorePlan.outcome(moved: 0, refused: 0, isInterrupted: false, hasFailed: false) == .good)
    }

    @Test("The guard is asked again only after a move, an interruption or a failure")
    func asksAgain() {
        #expect(OrderRestorePlan.asksAgain(moved: 1, isInterrupted: false, hasFailed: false))
        #expect(OrderRestorePlan.asksAgain(moved: 0, isInterrupted: true, hasFailed: false))
        #expect(OrderRestorePlan.asksAgain(moved: 0, isInterrupted: false, hasFailed: true))
        #expect(!OrderRestorePlan.asksAgain(moved: 0, isInterrupted: false, hasFailed: false))
    }
}
