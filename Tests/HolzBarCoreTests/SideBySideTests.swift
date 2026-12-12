// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("SideBySide")
struct SideBySideTests {
    /// What the jobs saw while they ran.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var running = 0
        private var most = 0
        private var startOrder = [Int]()
        private var endOrder = [Int]()

        /// The most jobs that ran at once.
        var mostAtOnce: Int {
            lock.withLock { most }
        }

        var started: [Int] {
            lock.withLock { startOrder }
        }

        var finished: [Int] {
            lock.withLock { endOrder }
        }

        /// Runs a job that takes the given time and answers with its index.
        func run(_ index: Int, for seconds: TimeInterval) -> Int {
            lock.withLock {
                running += 1
                most = max(most, running)
                startOrder.append(index)
            }
            Thread.sleep(forTimeInterval: seconds)
            lock.withLock {
                running -= 1
                endOrder.append(index)
            }
            return index
        }
    }

    private static func queue() -> DispatchQueue {
        DispatchQueue(label: "SideBySideTests", attributes: .concurrent)
    }

    @Test("The results come in the order of the indexes, whatever finishes first")
    func resultsInIndexOrder() {
        let recorder = Recorder()
        let results = SideBySide.map(count: 4, width: 4, on: Self.queue()) { index in
            recorder.run(index, for: Double(4 - index) * 0.02) * 10
        }
        #expect(results == [0, 10, 20, 30])
    }

    @Test("Never more jobs run at once than the width")
    func neverWiderThanTheWidth() {
        let recorder = Recorder()
        _ = SideBySide.map(count: 12, width: 3, on: Self.queue()) { index in
            recorder.run(index, for: 0.02)
        }
        #expect(recorder.mostAtOnce <= 3)
        // They do run side by side.
        #expect(recorder.mostAtOnce > 1)
    }

    @Test("A width of 1 runs the jobs one after another in order")
    func widthOneRunsInOrder() {
        let recorder = Recorder()
        let results = SideBySide.map(count: 5, width: 1, on: Self.queue()) { index in
            recorder.run(index, for: 0.005)
        }
        #expect(recorder.mostAtOnce == 1)
        #expect(recorder.started == [0, 1, 2, 3, 4])
        #expect(recorder.finished == [0, 1, 2, 3, 4])
        #expect(results == [0, 1, 2, 3, 4])
    }

    @Test("No jobs give an empty list and start nothing")
    func noJobs() {
        let recorder = Recorder()
        let results = SideBySide.map(count: 0, width: 6, on: Self.queue()) { index in
            recorder.run(index, for: 0)
        }
        #expect(results.isEmpty)
        #expect(recorder.started.isEmpty)
    }

    @Test("Every job runs exactly once")
    func everyJobOnce() {
        let recorder = Recorder()
        let results = SideBySide.map(count: 200, width: 6, on: Self.queue()) { index in
            recorder.run(index, for: 0)
        }
        #expect(results == Array(0 ..< 200))
        #expect(recorder.started.sorted() == Array(0 ..< 200))
    }
}
