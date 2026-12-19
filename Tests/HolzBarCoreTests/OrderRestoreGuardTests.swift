// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("OrderRestoreGuard")
struct OrderRestoreGuardTests {
    private let start = ContinuousClock.now
    private let ownBundle = "com.holzcloud.holzBar"

    /// Conditions with everything clear.
    private var clear: OrderRestoreGuard.Conditions {
        OrderRestoreGuard.Conditions(
            isSupported: true,
            settingIsOn: true,
            managerIsOn: true,
            hasPendingOrderSave: false,
            isSettled: true,
            isDragging: false,
            buttonIsDown: false
        )
    }

    private func step(_ key: String) -> ItemOrder.Step {
        ItemOrder.Step(key: key, anchor: .after("anchor"))
    }

    // MARK: Numbers

    @Test("The numbers are the ones the design fixes")
    func numbers() {
        #expect(OrderRestoreGuard.quietTime == .seconds(2))
        #expect(OrderRestoreGuard.userHold == .seconds(15))
        #expect(OrderRestoreGuard.movesPerPass == 3)
        #expect(OrderRestoreGuard.passCooldown == .seconds(30))
        #expect(OrderRestoreGuard.itemMoveLimit == 2)
        #expect(OrderRestoreGuard.window == .seconds(600))
        #expect(OrderRestoreGuard.sessionItemLimit == 5)
        #expect(OrderRestoreGuard.windowMoveLimit == 6)
        #expect(OrderRestoreGuard.failureLimit == 3)
    }

    // MARK: Verdict

    @Test("With everything clear and nothing recent the answer is go")
    func goWhenClear() {
        let guardian = OrderRestoreGuard()
        #expect(guardian.verdict(clear, at: start) == .go)
    }

    @Test("Each fixed condition stops with its own reason")
    func fixedReasons() {
        let guardian = OrderRestoreGuard()
        let cases: [(WritableKeyPath<OrderRestoreGuard.Conditions, Bool>, Bool, OrderRestoreGuard.Reason)] = [
            (\.isSupported, false, .unsupported),
            (\.settingIsOn, false, .settingOff),
            (\.managerIsOn, false, .managerOff),
            (\.isDragging, true, .dragging),
            (\.buttonIsDown, true, .buttonDown),
            (\.hasPendingOrderSave, true, .unsavedArrangement),
            (\.isSettled, false, .notSettled),
        ]
        for (path, value, reason) in cases {
            var conditions = clear
            conditions[keyPath: path] = value
            #expect(guardian.verdict(conditions, at: start) == .stopped(reason))
        }
    }

    @Test("The reasons come in the fixed order when several apply")
    func reasonOrder() {
        let guardian = OrderRestoreGuard()
        var conditions = OrderRestoreGuard.Conditions(
            isSupported: false,
            settingIsOn: false,
            managerIsOn: false,
            hasPendingOrderSave: true,
            isSettled: false,
            isDragging: true,
            buttonIsDown: true
        )
        let expected: [OrderRestoreGuard.Reason] = [
            .unsupported, .settingOff, .managerOff, .dragging, .buttonDown, .unsavedArrangement, .notSettled,
        ]
        let fixes: [(inout OrderRestoreGuard.Conditions) -> Void] = [
            { $0.isSupported = true },
            { $0.settingIsOn = true },
            { $0.managerIsOn = true },
            { $0.isDragging = false },
            { $0.buttonIsDown = false },
            { $0.hasPendingOrderSave = false },
            { $0.isSettled = true },
        ]
        for (reason, fix) in zip(expected, fixes) {
            #expect(guardian.verdict(conditions, at: start) == .stopped(reason))
            fix(&conditions)
        }
        #expect(guardian.verdict(conditions, at: start) == .go)
    }

    @Test("Off for the session comes after the manager and before a drag")
    func offForSessionPlace() {
        var guardian = OrderRestoreGuard()
        for index in 0..<OrderRestoreGuard.failureLimit {
            guardian.recordPass(failed: true, at: start + .seconds(index))
        }
        #expect(guardian.isOffForSession)
        #expect(guardian.verdict(clear, at: start + .seconds(1000)) == .stopped(.offForSession))
        var dragging = clear
        dragging.isDragging = true
        #expect(guardian.verdict(dragging, at: start + .seconds(1000)) == .stopped(.offForSession))
        var managerOff = clear
        managerOff.managerIsOn = false
        #expect(guardian.verdict(managerOff, at: start + .seconds(1000)) == .stopped(.managerOff))
    }

    @Test("A change of the bar waits for the quiet time, and at the end of it the answer is go")
    func quietTime() {
        var guardian = OrderRestoreGuard()
        guardian.noteBarChange(at: start)
        let end = start + OrderRestoreGuard.quietTime
        #expect(guardian.verdict(clear, at: start) == .wait(.quiet, until: end))
        #expect(guardian.verdict(clear, at: start + .milliseconds(1999)) == .wait(.quiet, until: end))
        #expect(guardian.verdict(clear, at: end) == .go)
        #expect(guardian.verdict(clear, at: end + .seconds(100)) == .go)
    }

    @Test("An arrangement by the user holds the restore for 15 seconds")
    func userHold() {
        var guardian = OrderRestoreGuard()
        guardian.noteUserArrangement(at: start)
        let end = start + OrderRestoreGuard.userHold
        #expect(guardian.verdict(clear, at: start + .seconds(1)) == .wait(.userHold, until: end))
        #expect(guardian.verdict(clear, at: start + .milliseconds(14999)) == .wait(.userHold, until: end))
        #expect(guardian.verdict(clear, at: end) == .go)
    }

    @Test("A pending save still waits after the hold has ended")
    func pendingSaveOutlastsTheHold() {
        var guardian = OrderRestoreGuard()
        guardian.noteUserArrangement(at: start)
        var pending = clear
        pending.hasPendingOrderSave = true
        let later = start + .seconds(600)
        #expect(guardian.verdict(pending, at: later) == .stopped(.unsavedArrangement))
        #expect(guardian.verdict(clear, at: later) == .go)
    }

    @Test("Of several waits the one that ends last is named")
    func lastWaitWins() {
        var guardian = OrderRestoreGuard()
        guardian.noteBarChange(at: start + .seconds(5))
        guardian.noteUserArrangement(at: start)
        #expect(guardian.verdict(clear, at: start + .seconds(6))
            == .wait(.userHold, until: start + OrderRestoreGuard.userHold))
        guardian.noteBarChange(at: start + .seconds(14) + .milliseconds(500))
        #expect(guardian.verdict(clear, at: start + .seconds(14) + .milliseconds(500))
            == .wait(.quiet, until: start + .seconds(14) + .milliseconds(500) + OrderRestoreGuard.quietTime))
    }

    @Test("A pass sets the cooldown of 30 seconds")
    func cooldown() {
        var guardian = OrderRestoreGuard()
        guardian.recordPass(failed: false, at: start)
        let end = start + OrderRestoreGuard.passCooldown
        #expect(guardian.verdict(clear, at: start + .seconds(10)) == .wait(.cooldown, until: end))
        #expect(guardian.verdict(clear, at: end) == .go)
    }

    @Test("An interrupted pass sets the cooldown and counts neither way")
    func interruptedPass() {
        var guardian = OrderRestoreGuard()
        guardian.recordPass(failed: true, at: start)
        guardian.recordPass(failed: true, at: start + .seconds(31))
        guardian.recordInterruptedPass(at: start + .seconds(62))
        #expect(guardian.verdict(clear, at: start + .seconds(70)) == .wait(.cooldown, until: start + .seconds(92)))
        guardian.recordPass(failed: true, at: start + .seconds(93))
        #expect(guardian.isOffForSession)
    }

    // MARK: Failures

    @Test("Three failed passes in a row turn it off for the session; a good pass resets the count")
    func failures() {
        var guardian = OrderRestoreGuard()
        guardian.recordPass(failed: true, at: start)
        guardian.recordPass(failed: true, at: start + .seconds(31))
        #expect(!guardian.isOffForSession)
        guardian.recordPass(failed: false, at: start + .seconds(62))
        guardian.recordPass(failed: true, at: start + .seconds(93))
        guardian.recordPass(failed: true, at: start + .seconds(124))
        #expect(!guardian.isOffForSession)
        guardian.recordPass(failed: true, at: start + .seconds(155))
        #expect(guardian.isOffForSession)
    }

    @Test("A reset forgets every count, the given-up items and the off state")
    func reset() {
        var guardian = OrderRestoreGuard()
        for index in 0..<OrderRestoreGuard.failureLimit {
            guardian.recordPass(failed: true, at: start + .seconds(index))
        }
        guardian.recordMove(key: "a", at: start)
        guardian.recordMove(key: "a", at: start + .seconds(31))
        guardian.noteBarChange(at: start)
        guardian.noteUserArrangement(at: start)
        #expect(guardian.isOffForSession)
        #expect(guardian.givenUp == ["a"])
        guardian.reset()
        #expect(!guardian.isOffForSession)
        #expect(guardian.givenUp.isEmpty)
        #expect(guardian.verdict(clear, at: start) == .go)
        #expect(guardian.filter([step("a")], at: start) == [step("a")])
    }

    // MARK: Filter

    @Test("The filter keeps the order of the plan and at most three steps")
    func filterKeepsOrderAndPassLimit() {
        let guardian = OrderRestoreGuard()
        let plan = ["a", "b", "c", "d", "e"].map(step)
        #expect(guardian.filter(plan, at: start) == Array(plan.prefix(OrderRestoreGuard.movesPerPass)))
        #expect(guardian.filter([], at: start).isEmpty)
        #expect(guardian.filter([step("z"), step("y")], at: start) == [step("z"), step("y")])
    }

    @Test("An item moved twice within ten minutes is dropped and given up for the session")
    func itemGivenUpAfterTwoMoves() {
        var guardian = OrderRestoreGuard()
        guardian.recordMove(key: "a", at: start)
        #expect(guardian.filter([step("a")], at: start + .seconds(31)) == [step("a")])
        #expect(guardian.givenUp.isEmpty)
        guardian.recordMove(key: "a", at: start + .seconds(31))
        #expect(guardian.givenUp == ["a"])
        #expect(guardian.filter([step("a"), step("b")], at: start + .seconds(62)) == [step("b")])
        // Given up stays given up, long after the window.
        #expect(guardian.filter([step("a"), step("b")], at: start + .seconds(100_000)) == [step("b")])
    }

    @Test("Moves older than the window are not counted for one item")
    func oldMovesDoNotCount() {
        var guardian = OrderRestoreGuard()
        guardian.recordMove(key: "a", at: start)
        let later = start + OrderRestoreGuard.window
        guardian.recordMove(key: "a", at: later)
        #expect(guardian.givenUp.isEmpty)
        #expect(guardian.filter([step("a")], at: later + .seconds(1)) == [step("a")])
    }

    @Test("The window allows six moves of all items, then none until the oldest leaves it")
    func windowLimit() {
        var guardian = OrderRestoreGuard()
        for index in 0..<OrderRestoreGuard.windowMoveLimit {
            guardian.recordMove(key: "item\(index)", at: start + .seconds(index * 31))
        }
        let now = start + .seconds(OrderRestoreGuard.windowMoveLimit * 31)
        #expect(guardian.filter([step("x"), step("y")], at: now).isEmpty)
        #expect(guardian.verdict(clear, at: now) == .wait(.moveBudget, until: start + OrderRestoreGuard.window))
        // One move has left the window.
        let afterFirst = start + OrderRestoreGuard.window
        #expect(guardian.filter([step("x"), step("y")], at: afterFirst) == [step("x")])
        #expect(guardian.verdict(clear, at: afterFirst) == .go)
    }

    @Test("The filter returns no more than what is left of the window")
    func filterRespectsWhatIsLeft() {
        var guardian = OrderRestoreGuard()
        for index in 0..<4 {
            guardian.recordMove(key: "item\(index)", at: start + .seconds(index))
        }
        let plan = ["x", "y", "z"].map(step)
        #expect(guardian.filter(plan, at: start + .seconds(40)) == [step("x"), step("y")])
    }

    // MARK: Simulations

    @Test("An app that displaces its item every 31 seconds for an hour is answered twice")
    func fastLoopYieldsTwoMoves() {
        var guardian = OrderRestoreGuard()
        var moves = 0
        var otherMoves = 0
        var now = start
        let end = start + .seconds(3600)
        while now < end {
            // The app displaces its own item; another item is displaced too, only once.
            var plan = [step("loud")]
            if now == start {
                plan.append(step("quiet"))
            }
            now += .seconds(31)
            guardian.noteBarChange(at: now - .seconds(5))
            if guardian.verdict(clear, at: now) == .go {
                let allowed = guardian.filter(plan, at: now)
                for planned in allowed {
                    guardian.recordMove(key: planned.key, at: now)
                    if planned.key == "loud" {
                        moves += 1
                    } else {
                        otherMoves += 1
                    }
                }
                guardian.recordPass(failed: false, at: now)
            }
        }
        #expect(moves == 2)
        #expect(otherMoves == 1)
    }

    @Test("An app that displaces its item every 15 minutes for a day is answered five times at most")
    func slowLoopYieldsFiveMoves() {
        var guardian = OrderRestoreGuard()
        var moves = 0
        var counter = 0
        var now = start
        let end = start + .seconds(24 * 3600)
        while now < end {
            now += .seconds(15 * 60)
            counter += 1
            guardian.noteBarChange(at: now - .seconds(5))
            if guardian.verdict(clear, at: now) == .go {
                for planned in guardian.filter([step("loud"), step("other-\(counter)")], at: now) {
                    guardian.recordMove(key: planned.key, at: now)
                    if planned.key == "loud" {
                        moves += 1
                    }
                }
                guardian.recordPass(failed: false, at: now)
            }
        }
        #expect(moves == 5)
        #expect(guardian.givenUp.contains("loud"))
    }

    @Test("Failed passes never exceed three, then nothing more is asked")
    func failingPassesStop() {
        var guardian = OrderRestoreGuard()
        var passes = 0
        var now = start
        for _ in 0..<100 {
            now += .seconds(31)
            if guardian.verdict(clear, at: now) == .go {
                passes += 1
                guardian.recordPass(failed: true, at: now)
            }
        }
        #expect(passes == OrderRestoreGuard.failureLimit)
    }

    // MARK: Setting

    @Test("The setting is a Boolean that stays on this Mac and no settings file can set")
    func settingStaysLocal() {
        #expect(Defaults.Key.restoresItemOrder.rawValue == "RestoresItemOrder")
        #expect(Defaults.Key.restoresItemOrder.settingsKind == .bool)
        #expect(Defaults.Key.localOnlyKeys.contains(.restoresItemOrder))
        #expect(Defaults.Key.importableKinds["RestoresItemOrder"] == nil)
        let result = Defaults.Key.validatedSettings(
            ["RestoresItemOrder": true, "ShowOnHover": true],
            ownBundleIdentifier: ownBundle
        )
        #expect(result.accepted.keys.sorted() == ["ShowOnHover"])
        #expect(result.ignored == ["RestoresItemOrder"])
    }
}
