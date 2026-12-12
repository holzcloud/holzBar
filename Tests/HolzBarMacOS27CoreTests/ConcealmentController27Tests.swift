// Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
// SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarMacOS27Core

/// Simulates MenuBarAgent: an item shows if any live assertion allows it. A numbered system
/// item `n` stands for the entry `system-item:n`.
@MainActor
final class FakeConcealmentBackend: ConcealmentBackend27 {
    final class Token: ConcealmentToken27 {
        let allowed: Set<String>
        let allowedNumbers: [Int]
        init(allowed: Set<String>, allowedNumbers: [Int]) {
            self.allowed = allowed
            self.allowedNumbers = allowedNumbers
        }
    }

    struct Rejected: Error {}

    var universe: Set<String>
    var rejectNextActivation = false
    private(set) var liveTokens = [Token]()
    private(set) var activationCount = 0
    /// What the bar conceals after every activation and invalidation.
    private(set) var history = [Set<String>]()

    init(universe: Set<String>) {
        self.universe = universe
    }

    var concealed: Set<String> {
        guard !liveTokens.isEmpty else { return [] }
        let allowed = liveTokens.reduce(into: Set<String>()) { result, token in
            result.formUnion(token.allowed)
            result.formUnion(token.allowedNumbers.map { SystemItems27.concealedKeyPrefix + String($0) })
        }
        return universe.subtracting(allowed)
    }

    func activate(allowedBundleIDs: [String], allowedSystemItems: [Int]) async throws -> ConcealmentToken27 {
        if rejectNextActivation {
            rejectNextActivation = false
            throw Rejected()
        }
        activationCount += 1
        let token = Token(allowed: Set(allowedBundleIDs), allowedNumbers: allowedSystemItems)
        liveTokens.append(token)
        history.append(concealed)
        return token
    }

    func invalidate(_ token: ConcealmentToken27) {
        liveTokens.removeAll { $0 === token }
        history.append(concealed)
    }
}

/// A backend whose activation waits until the test lets it finish.
@MainActor
final class GatedConcealmentBackend: ConcealmentBackend27 {
    private let inner: FakeConcealmentBackend
    private var gate: CheckedContinuation<Void, Never>?
    private var isReleased = false

    init(universe: Set<String>) {
        inner = FakeConcealmentBackend(universe: universe)
    }

    var concealed: Set<String> { inner.concealed }

    func waitUntilActivating() async {
        while gate == nil {
            await Task.yield()
        }
    }

    func finishActivation() {
        isReleased = true
        gate?.resume()
        gate = nil
    }

    func activate(allowedBundleIDs: [String], allowedSystemItems: [Int]) async throws -> ConcealmentToken27 {
        if !isReleased {
            await withCheckedContinuation { gate = $0 }
        }
        return try await inner.activate(allowedBundleIDs: allowedBundleIDs, allowedSystemItems: allowedSystemItems)
    }

    func invalidate(_ token: ConcealmentToken27) {
        inner.invalidate(token)
    }
}

@Suite("ConcealmentController27")
@MainActor
struct ConcealmentController27Tests {
    let running: Set<String> = ["visible.app", "hidden.app", "always.app"]
    let allHidden: [Set<String>] = [["hidden.app", "always.app"]]
    let hiddenRevealed: [Set<String>] = [["always.app"]]

    @Test("An activation in flight at termination does not outlive the release")
    func terminationDuringActivation() async throws {
        let backend = GatedConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        let apply = Task { try await controller.apply(target: allHidden, running: running) }
        await backend.waitUntilActivating()
        controller.releaseAllForTermination()
        backend.finishActivation()
        try await apply.value
        #expect(!controller.isActive)
        #expect(backend.concealed.isEmpty)
    }

    @Test("Nothing is asserted after termination began")
    func applyAfterTermination() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        controller.releaseAllForTermination()
        try await controller.apply(target: allHidden, running: running)
        #expect(!controller.isActive)
        #expect(backend.activationCount == 0)
    }

    @Test("Hiding conceals the target set")
    func hiding() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        #expect(backend.concealed == ["hidden.app", "always.app"])
        #expect(controller.isActive)
    }

    @Test("Revealing the hidden section never exposes always-hidden apps")
    func revealing() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        try await controller.apply(target: hiddenRevealed, running: running)
        #expect(backend.concealed == ["always.app"])
        #expect(backend.history.allSatisfy { $0.contains("always.app") })
    }

    @Test("Hiding again never exposes always-hidden apps")
    func hidingAgain() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        try await controller.apply(target: hiddenRevealed, running: running)
        try await controller.apply(target: allHidden, running: running)
        #expect(backend.concealed == ["hidden.app", "always.app"])
        #expect(backend.history.allSatisfy { $0.contains("always.app") })
    }

    @Test("Re-applying the same state does not churn assertions")
    func noChurn() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        try await controller.apply(target: allHidden, running: running)
        #expect(backend.activationCount == 1)
    }

    @Test("The first apply reports a change, an equal one none")
    func applyReportsChanges() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        #expect(try await controller.apply(target: allHidden, running: running))
        #expect(try await !controller.apply(target: allHidden, running: running))
    }

    @Test("An apply after a target change reports a change, also when it only releases")
    func applyAfterTargetChangeReportsAChange() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        #expect(try await controller.apply(target: hiddenRevealed, running: running))
        #expect(try await controller.apply(target: [], running: running))
        #expect(try await !controller.apply(target: [], running: running))
    }

    @Test("A launched app is allowed without exposing concealed apps")
    func launchedApp() async throws {
        let backend = FakeConcealmentBackend(universe: running.union(["new.app"]))
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        #expect(backend.concealed.contains("new.app"))
        try await controller.apply(target: allHidden, running: running.union(["new.app"]))
        #expect(backend.concealed == ["hidden.app", "always.app"])
        #expect(backend.history.allSatisfy { $0.isSuperset(of: ["hidden.app", "always.app"]) })
    }

    @Test("A rejected activation keeps the previous state")
    func rejected() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        backend.rejectNextActivation = true
        await #expect(throws: FakeConcealmentBackend.Rejected.self) {
            try await controller.apply(target: hiddenRevealed, running: running)
        }
        #expect(backend.concealed == ["hidden.app", "always.app"])
        #expect(backend.liveTokens.count == 1)
        // What is live, not what was asked for.
        #expect(controller.liveConcealed == ["hidden.app", "always.app"])
        controller.releaseAll()
        #expect(controller.liveConcealed.isEmpty)
    }

    @Test("Releasing restores every item")
    func releasing() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        controller.releaseAll()
        #expect(backend.concealed.isEmpty)
        #expect(!controller.isActive)
    }

    // MARK: Hidden system items

    let systemItems: Set<String> = Set(SystemItem27.allCases.map { SystemItems27.concealedKey(for: $0) })

    @Test("A hidden system item is concealed by one assertion and nothing else is")
    func systemItemAlone() async throws {
        let backend = FakeConcealmentBackend(universe: running.union(systemItems))
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: [["system-item:2"]], running: running)
        #expect(backend.concealed == ["system-item:2"])
        #expect(backend.activationCount == 1)
        #expect(controller.liveConcealed == ["system-item:2"])
    }

    @Test("An app and a system item are concealed together by one assertion")
    func appAndSystemItem() async throws {
        let backend = FakeConcealmentBackend(universe: running.union(systemItems))
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: [["hidden.app", "system-item:8"]], running: running)
        #expect(backend.concealed == ["hidden.app", "system-item:8"])
        #expect(backend.activationCount == 1)
    }

    @Test("Applying nothing afterwards restores the app and the system item")
    func restoring() async throws {
        let backend = FakeConcealmentBackend(universe: running.union(systemItems))
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: [["hidden.app", "system-item:2"]], running: running)
        try await controller.apply(target: [], running: running)
        #expect(backend.concealed.isEmpty)
        #expect(!controller.isActive)
    }

    @Test("Revealing the hidden section brings the system item back")
    func revealingBringsTheSystemItemBack() async throws {
        let backend = FakeConcealmentBackend(universe: running.union(systemItems))
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: [["hidden.app", "always.app", "system-item:2"]], running: running)
        try await controller.apply(target: hiddenRevealed, running: running)
        #expect(backend.concealed == ["always.app"])
    }

    @Test("Applying the same system target twice does not activate again")
    func systemTargetNoChurn() async throws {
        let backend = FakeConcealmentBackend(universe: running.union(systemItems))
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: [["system-item:6"]], running: running)
        try await controller.apply(target: [["system-item:6"]], running: running)
        #expect(backend.activationCount == 1)
    }

    @Test("Without a hidden system item every number stays allowed")
    func noSystemItemHidden() async throws {
        let backend = FakeConcealmentBackend(universe: running.union(systemItems))
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        #expect(backend.concealed == ["hidden.app", "always.app"])
        #expect(backend.liveTokens.first?.allowedNumbers == Array(SystemItems27.allowed))
    }
    @Test("After releaseAll the same target activates a fresh assertion, not the stale one")
    func releaseAllThenSameTargetActivatesAgain() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        #expect(backend.activationCount == 1)
        // Unchanged target: the live assertion is reused.
        try await controller.apply(target: allHidden, running: running)
        #expect(backend.activationCount == 1)
        controller.releaseAll()
        #expect(!controller.isActive)
        try await controller.apply(target: allHidden, running: running)
        #expect(backend.activationCount == 2)
        #expect(backend.concealed == ["hidden.app", "always.app"])
    }

    // MARK: Renewal

    @Test("A renewal replaces the live assertion and never shows a hidden item in between")
    func renewMakeBeforeBreak() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        let historyBefore = backend.history.count
        try await controller.renew(target: allHidden, running: running)
        #expect(backend.activationCount == 2)
        #expect(backend.liveTokens.count == 1)
        #expect(backend.concealed == ["hidden.app", "always.app"])
        let during = backend.history.dropFirst(historyBefore)
        #expect(!during.isEmpty)
        #expect(during.allSatisfy { $0.isSuperset(of: ["hidden.app", "always.app"]) })
    }

    @Test("A renewal of an unchanged target reports a change")
    func renewReportsAChange() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        #expect(try await controller.renew(target: allHidden, running: running))
    }

    @Test("A renewal with an unchanged target still activates, unlike apply")
    func renewReplacesEqualTarget() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        let first = backend.liveTokens.first
        try await controller.renew(target: allHidden, running: running)
        #expect(backend.liveTokens.count == 1)
        #expect(backend.liveTokens.first !== first)
        #expect(controller.isActive)
    }

    @Test("A rejected activation during a renewal keeps the old assertion")
    func renewRejected() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        let first = backend.liveTokens.first
        backend.rejectNextActivation = true
        await #expect(throws: FakeConcealmentBackend.Rejected.self) {
            try await controller.renew(target: allHidden, running: running)
        }
        #expect(backend.liveTokens.count == 1)
        #expect(backend.liveTokens.first === first)
        #expect(backend.concealed == ["hidden.app", "always.app"])
        #expect(controller.liveConcealed == ["hidden.app", "always.app"])
    }

    @Test("Renewing an empty target releases every assertion")
    func renewEmptyReleases() async throws {
        let backend = FakeConcealmentBackend(universe: running)
        let controller = ConcealmentController27(backend: backend)
        try await controller.apply(target: allHidden, running: running)
        try await controller.renew(target: [], running: running)
        #expect(backend.concealed.isEmpty)
        #expect(!controller.isActive)
    }
}

@Suite("MenuBarAgentWatch27")
struct MenuBarAgentWatch27Tests {
    /// Feeds the process identifiers to a new watch, in order, and returns its answers.
    private func restarts(_ pids: [Int32?]) -> [Bool] {
        var watch = MenuBarAgentWatch27()
        return pids.map { watch.note(pid: $0) }
    }

    @Test("The first PID seen is no restart, nor is the same PID again")
    func firstAndSamePID() {
        #expect(restarts([100, 100]) == [false, false])
    }

    @Test("Another live PID is a restart, once")
    func changedPID() {
        #expect(restarts([100, 200, 200]) == [false, true, false])
    }

    @Test("Going away is no restart; coming back after it was seen is one")
    func goneAndBack() {
        #expect(restarts([100, nil, nil, 300, 300]) == [false, false, false, true, false])
    }

    @Test("Coming back with the same PID after a gap still counts")
    func backWithTheSamePID() {
        #expect(restarts([100, nil, 100]) == [false, false, true])
    }

    @Test("Nothing fires before any PID was seen")
    func neverSeen() {
        #expect(restarts([nil, nil, 100, 100]) == [false, false, false, false])
    }
}
