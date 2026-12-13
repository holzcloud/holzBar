//
//  SideBySide.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// Runs numbered jobs side by side, a fixed number of them at a time, and returns what they
/// answered in the order of their numbers, whatever order they finished in.
///
/// It is meant for blocking calls such as Accessibility requests, which must not run on the
/// Swift concurrency pool.
nonisolated enum SideBySide {
    /// Runs the job once for every index below `count` and returns the results in index order.
    ///
    /// At most `width` jobs run at once, on the given queue. The calling thread is blocked until
    /// the last one is done, so this is never called on the main thread, nor from a block on the
    /// given queue if that queue runs one block at a time. It is never called from the Swift
    /// concurrency pool either: with that pool's threads all blocked, the jobs get no thread.
    ///
    /// - Parameters:
    ///   - count: How many jobs there are.
    ///   - width: How many of them may run at once; at least one does.
    ///   - queue: A concurrent queue for the jobs. Its blocks take the caller's priority when the
    ///     queue has none of its own. Waiting here raises no job's priority, so a queue for a
    ///     caller that others wait on needs one of its own.
    ///   - job: The job for an index.
    static func map<Result: Sendable>(
        count: Int,
        width: Int,
        on queue: DispatchQueue,
        _ job: @escaping @Sendable (Int) -> Result
    ) -> [Result] {
        guard count > 0 else {
            return []
        }
        let jobs = Jobs<Result>(count: count)
        let group = DispatchGroup()
        for _ in 0 ..< max(1, min(width, count)) {
            queue.async(group: group) {
                while let index = jobs.takeIndex() {
                    jobs.store(job(index), at: index)
                }
            }
        }
        group.wait()
        return jobs.results()
    }

    /// The next index to run and the results so far.
    ///
    /// The workers share it without a Sendable check: every access holds the lock.
    private nonisolated final class Jobs<Result: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var next = 0
        private var stored: [Result?]

        init(count: Int) {
            stored = Array(repeating: nil, count: count)
        }

        /// The next index nobody has taken, `nil` when none is left.
        func takeIndex() -> Int? {
            lock.withLock {
                guard next < stored.count else {
                    return nil
                }
                defer { next += 1 }
                return next
            }
        }

        func store(_ result: Result, at index: Int) {
            lock.withLock {
                stored[index] = result
            }
        }

        func results() -> [Result] {
            lock.withLock {
                stored.compactMap { $0 }
            }
        }
    }
}
