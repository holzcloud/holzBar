// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("MoveBackoff")
struct MoveBackoffTests {
    private let start = ContinuousClock.now
    private let item = "com.example.app:Item"

    /// Trips `backoff` at `now` with failures and returns the pause it started.
    private func trip(_ backoff: inout MoveBackoff, at now: ContinuousClock.Instant) -> Duration {
        for index in 1...MoveBackoff.failureLimit {
            let tripped = backoff.recordFailure(at: now)
            #expect(tripped == (index == MoveBackoff.failureLimit))
        }
        guard let pausedUntil = backoff.pausedUntil else {
            Issue.record("No pause after a trip")
            return .zero
        }
        return pausedUntil - now
    }

    @Test("The tuning stays inside the ranges the design asks for")
    func tuningIsInRange() {
        #expect(MoveBackoff.window >= .seconds(10) && MoveBackoff.window <= .seconds(300))
        #expect(MoveBackoff.itemMoveLimit >= 2 && MoveBackoff.itemMoveLimit <= 6)
        #expect(MoveBackoff.failureLimit * 2 >= MoveBackoff.itemMoveLimit * 3)
        #expect(MoveBackoff.failureLimit <= MoveBackoff.itemMoveLimit * 3)
        #expect(MoveBackoff.firstPause < MoveBackoff.longestPause)
        #expect(MoveBackoff.longestPause <= .seconds(900))
        #expect(MoveBackoff.resetInterval > MoveBackoff.firstPause)
    }

    @Test("A fresh back-off allows automatic moves")
    func freshAllows() {
        let backoff = MoveBackoff()
        #expect(backoff.allowsAutomaticMove(at: start))
        #expect(backoff.allowsAutomaticMove(at: start + .seconds(1_000_000)))
        #expect(backoff.pausedUntil == nil)
    }

    @Test("Failures within the window trip it, and the pause ends on time")
    func failuresTripIt() {
        var backoff = MoveBackoff()
        for _ in 1..<MoveBackoff.failureLimit {
            let tripped = backoff.recordFailure(at: start)
            #expect(!tripped)
        }
        let now = start + MoveBackoff.window / 2
        let tripped = backoff.recordFailure(at: now)
        #expect(tripped)
        #expect(!backoff.allowsAutomaticMove(at: now))
        #expect(!backoff.allowsAutomaticMove(at: now + MoveBackoff.firstPause - .milliseconds(1)))
        #expect(backoff.allowsAutomaticMove(at: now + MoveBackoff.firstPause))
        #expect(backoff.pausedUntil == now + MoveBackoff.firstPause)
    }

    @Test("Failures older than the window are not counted")
    func oldFailuresAreNotCounted() {
        var backoff = MoveBackoff()
        for _ in 1..<MoveBackoff.failureLimit {
            let tripped = backoff.recordFailure(at: start)
            #expect(!tripped)
        }
        let later = start + MoveBackoff.window + .seconds(1)
        let tripped = backoff.recordFailure(at: later)
        #expect(!tripped)
        #expect(backoff.allowsAutomaticMove(at: later))
        // A slow trickle never trips it.
        var trickle = MoveBackoff()
        for index in 0..<(MoveBackoff.failureLimit * 4) {
            let tripped = trickle.recordFailure(at: start + MoveBackoff.window * index)
            #expect(!tripped)
        }
    }

    @Test("Moving one item too often trips it")
    func sameItemTripsIt() {
        var backoff = MoveBackoff()
        var results = [Bool]()
        for index in 0...MoveBackoff.itemMoveLimit {
            results.append(backoff.recordAutomaticMove(identifier: item, at: start + .seconds(index)))
        }
        #expect(results == Array(repeating: false, count: MoveBackoff.itemMoveLimit) + [true])
        let last = start + .seconds(MoveBackoff.itemMoveLimit)
        #expect(!backoff.allowsAutomaticMove(at: last))
        #expect(!backoff.allowsAutomaticMove(at: last + .seconds(1)))
    }

    @Test("Moves of different items are counted apart")
    func differentItemsDoNotTrip() {
        var backoff = MoveBackoff()
        for index in 0...MoveBackoff.itemMoveLimit {
            let tripped = backoff.recordAutomaticMove(identifier: "com.example.app\(index):Item", at: start + .seconds(index))
            #expect(!tripped)
        }
        #expect(backoff.allowsAutomaticMove(at: start + .seconds(MoveBackoff.itemMoveLimit)))
        // Moves of one item spread wider than the window never trip either.
        for index in 0...(MoveBackoff.itemMoveLimit * 3) {
            let tripped = backoff.recordAutomaticMove(identifier: item, at: start + MoveBackoff.window * index)
            #expect(!tripped)
        }
    }

    @Test("Each trip doubles the pause up to the longest one")
    func pauseGrowsAndIsCapped() {
        var backoff = MoveBackoff()
        var now = start
        var expected = MoveBackoff.firstPause
        var reachedCap = 0
        for _ in 0..<12 {
            let pause = trip(&backoff, at: now)
            #expect(pause == expected)
            if pause == MoveBackoff.longestPause {
                reachedCap += 1
            }
            now += pause
            expected = min(expected * 2, MoveBackoff.longestPause)
        }
        #expect(reachedCap >= 2)
    }

    @Test("A quiet interval after a pause starts the pause length over")
    func pauseStartsOverAfterQuietInterval() {
        var backoff = MoveBackoff()
        let first = trip(&backoff, at: start)
        #expect(first == MoveBackoff.firstPause)
        let secondStart = start + first + .seconds(1)
        let second = trip(&backoff, at: secondStart)
        #expect(second == min(MoveBackoff.firstPause * 2, MoveBackoff.longestPause))
        let thirdStart = secondStart + second + MoveBackoff.resetInterval
        let third = trip(&backoff, at: thirdStart)
        #expect(third == MoveBackoff.firstPause)
        // Just short of the quiet interval, the pause grows instead.
        var other = MoveBackoff()
        _ = trip(&other, at: start)
        let early = start + MoveBackoff.firstPause + MoveBackoff.resetInterval - .milliseconds(1)
        let grown = trip(&other, at: early)
        #expect(grown == min(MoveBackoff.firstPause * 2, MoveBackoff.longestPause))
    }

    @Test("The counts start over after a trip")
    func countsStartOverAfterTrip() {
        var backoff = MoveBackoff()
        let pause = trip(&backoff, at: start)
        let end = start + pause
        let tripped = backoff.recordFailure(at: end)
        #expect(!tripped)
        #expect(backoff.allowsAutomaticMove(at: end))
    }

    @Test("A user move ends the pause and clears the counts")
    func userMoveEndsThePause() {
        var backoff = MoveBackoff()
        _ = trip(&backoff, at: start)
        #expect(!backoff.allowsAutomaticMove(at: start + .seconds(1)))
        backoff.recordUserMove()
        #expect(backoff.pausedUntil == nil)
        #expect(backoff.allowsAutomaticMove(at: start + .seconds(1)))
        let tripped = backoff.recordFailure(at: start + .seconds(1))
        #expect(!tripped)
        // Counts gathered before a user move are gone.
        var counted = MoveBackoff()
        for _ in 1..<MoveBackoff.failureLimit {
            counted.recordFailure(at: start)
        }
        counted.recordUserMove()
        let trippedAfterUserMove = counted.recordFailure(at: start)
        #expect(!trippedAfterUserMove)
    }

    @Test("A user move keeps the grown pause length")
    func userMoveKeepsGrowth() {
        var backoff = MoveBackoff()
        let first = trip(&backoff, at: start)
        backoff.recordUserMove()
        let next = start + .seconds(1)
        let pause = trip(&backoff, at: next)
        #expect(pause == min(first * 2, MoveBackoff.longestPause))
    }
}
