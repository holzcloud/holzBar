//
//  LeadingRunTests.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Testing

@testable import HolzBarCore

@Suite("Leading run")
@MainActor
struct LeadingRunTests {
    @Test("Who waits goes on only after the run ended")
    func waitsForTheRun() async {
        let leadingRun = LeadingRun()
        var events = [String]()
        var release: CheckedContinuation<Void, Never>?
        let leader = Task {
            await leadingRun.run {
                await withCheckedContinuation { release = $0 }
                events.append("run")
            }
        }
        while release == nil {
            await Task.yield()
        }
        let waiter = Task {
            await leadingRun.wait()
            events.append("waiter")
        }
        for _ in 0..<10 {
            await Task.yield()
        }
        #expect(events.isEmpty)
        release?.resume()
        await leader.value
        await waiter.value
        #expect(events == ["run", "waiter"])
    }

    @Test("With no run under way there is nothing to wait for")
    func nothingToWaitFor() async {
        let leadingRun = LeadingRun()
        await leadingRun.wait()
        var runs = 0
        await leadingRun.run {
            runs += 1
        }
        await leadingRun.wait()
        #expect(runs == 1)
    }
}
