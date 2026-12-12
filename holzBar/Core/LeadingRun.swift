//
//  LeadingRun.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

/// Runs an operation that later work waits for instead of replacing it.
///
/// Where a newer operation cancels the running one, the one that must not be cancelled runs
/// through here, and the others call ``wait()`` before they start.
@MainActor
final class LeadingRun {
    /// The task of the run under way.
    private var task: Task<Void, Never>?

    /// Creates a leading run.
    nonisolated init() {}

    /// Runs the operation and returns once it ended.
    func run(_ operation: @escaping @MainActor () async -> Void) async {
        let task = Task {
            await operation()
        }
        self.task = task
        await task.value
        self.task = nil
    }

    /// Returns once the run ended, at once when none is under way.
    func wait() async {
        await task?.value
    }
}
