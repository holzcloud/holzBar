//
//  MenuBarVisibilityRestriction27.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation
import ObjectiveC
import os

/// Conceals menu bar items on macOS 27 through MenuBarAgent's visibility restriction.
///
/// The approach is based on the work of Thaw (https://github.com/thaw-app/Thaw), whose
/// maintainers researched in public how the macOS 27 menu bar can be managed
/// (https://github.com/thaw-app/Thaw/issues/687). The code was written in a documented
/// clean-room process, without access to Thaw's or PlatformRuntimeKit's code.
///
/// While an assessment-mode assertion of the private `MenuBarClientCore` framework is held,
/// MenuBarAgent lays out only the status items the assertion allows: applications by bundle
/// identifier (every item of an allowed app stays) and system items by number. Several
/// assertions are combined as the union of what they allow, and the bar is unrestricted again
/// once every assertion is released, or when holzBar's process ends.
///
/// This is the one file of the app that names the framework and its classes. They are private
/// API, which Apple may change with any macOS update, so:
/// - The framework is loaded with `dlopen` and the classes are looked up by name the first time
///   they are needed, never through a link. Each class must answer every selector used here,
///   or ``isAvailable`` is `false` and nothing is called.
/// - Methods are called through their implementations with the Objective-C ownership rules
///   spelled out, and the configuration's plain `init`, which ends the process, is never used.
/// - Every activation takes a new assertion object: activating one object twice takes a
///   second assertion that its `invalidate` does not release.
/// - An activation that MenuBarAgent does not answer within ``activationTimeout`` fails, and
///   its assertion is released; an answer that comes later is ignored and released again.
///
/// Logs carry no bundle identifiers.
@available(macOS 27.0, *)
@MainActor
final class MenuBarVisibilityRestriction27: ConcealmentBackend27 {
    /// Why an activation failed.
    nonisolated enum RestrictionError: Error, Sendable {
        /// The framework, a class or a selector is missing.
        case unavailable
        /// An object could not be created.
        case creationFailed
        /// MenuBarAgent answered with an error.
        case rejected(domain: String, code: Int)
        /// MenuBarAgent did not answer within ``MenuBarVisibilityRestriction27/activationTimeout``.
        case timedOut

        /// A description without personal data.
        var logDescription: String {
            switch self {
            case .unavailable: "unavailable"
            case .creationFailed: "creation failed"
            case let .rejected(domain, code): "rejected (\(domain) \(code))"
            case .timedOut: "timed out"
            }
        }
    }

    /// Whether the framework and both classes, with every selector used here, are present.
    nonisolated static var isAvailable: Bool {
        RestrictionRuntime.shared != nil
    }

    /// How long an activation is waited for. MenuBarAgent answers within a few milliseconds
    /// (2.4 to 6.3 ms measured on macOS 27.2.1), so 2 s is several hundred times that, and
    /// leaves room for a busy Mac while staying under the 3 s that ``Concealer27`` waits for a
    /// change to land.
    nonisolated static let activationTimeout = DispatchTimeInterval.seconds(2)

    /// The system item numbers MenuBarAgent knows (battery 0 through Control Center 8).
    nonisolated static let knownSystemItems = 0...8

    private let logger = Logger(category: "MenuBarVisibilityRestriction27")

    func activate(allowedBundleIDs: [String], allowedSystemItems: [Int]) async throws -> ConcealmentToken27 {
        guard let runtime = RestrictionRuntime.shared else {
            throw RestrictionError.unavailable
        }
        let bundleIDs = Self.uniqued(allowedBundleIDs.filter { !$0.isEmpty })
        let systemItems = Self.uniqued(allowedSystemItems.filter { Self.knownSystemItems.contains($0) })
        if systemItems.count != Set(allowedSystemItems).count {
            logger.warning("Dropped \(Set(allowedSystemItems).count - systemItems.count, privacy: .public) unknown system items")
        }
        guard
            let configuration = runtime.makeConfiguration(
                systemItems: systemItems.map { NSNumber(value: $0) },
                bundleIDs: bundleIDs
            ),
            let object = runtime.makeAssertion()
        else {
            logger.error("Could not create a visibility restriction")
            throw RestrictionError.creationFailed
        }
        let assertion = Assertion(object: object)
        let gate = ActivationGate()
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                gate.install(continuation)
                runtime.activate(assertion.object, configuration: configuration, completion: Self.completion(for: gate, assertion: assertion, runtime: runtime))
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Self.activationTimeout) {
                    gate.finish(.failure(.timedOut))
                }
            }
        } catch {
            // A timed-out activation may still land; releasing it now keeps it from outliving
            // the failure, and the completion releases it again if it lands later.
            assertion.invalidate(using: runtime)
            let reason = (error as? RestrictionError)?.logDescription ?? "unknown"
            logger.error("Visibility restriction failed: \(reason, privacy: .public)")
            throw error
        }
        return assertion
    }

    func invalidate(_ token: ConcealmentToken27) {
        guard let assertion = token as? Assertion, let runtime = RestrictionRuntime.shared else {
            return
        }
        assertion.invalidate(using: runtime)
    }

    /// The completion handler for one activation. MenuBarAgent calls it once, on a private
    /// background queue, with an error or `nil`.
    private nonisolated static func completion(
        for gate: ActivationGate,
        assertion: Assertion,
        runtime: RestrictionRuntime
    ) -> @convention(block) @Sendable (NSError?) -> Void {
        { error in
            let result: Result<Void, RestrictionError> = if let error {
                .failure(.rejected(domain: error.domain, code: error.code))
            } else {
                .success(())
            }
            let isFirst = gate.finish(result)
            if !isFirst, error == nil {
                // The activation landed after the timeout: the caller has given up on it.
                Task { @MainActor in
                    runtime.invalidate(assertion.object)
                }
            }
        }
    }

    /// The elements in their first order, without repeats.
    private nonisolated static func uniqued<Element: Hashable>(_ elements: [Element]) -> [Element] {
        var seen = Set<Element>()
        return elements.filter { seen.insert($0).inserted }
    }
}

// MARK: - Assertion

/// One live restriction: the assertion object, kept alive for as long as the restriction lasts.
@available(macOS 27.0, *)
private nonisolated final class Assertion: ConcealmentToken27, @unchecked Sendable {
    /// The assertion object. Methods are called on it only on the main actor.
    let object: NSObject

    private let isInvalidated = OSAllocatedUnfairLock(initialState: false)

    init(object: NSObject) {
        self.object = object
    }

    /// Releases the assertion, the first time only.
    @MainActor
    func invalidate(using runtime: RestrictionRuntime) {
        let isFirst = isInvalidated.withLock { isInvalidated in
            defer { isInvalidated = true }
            return !isInvalidated
        }
        if isFirst {
            runtime.invalidate(object)
        }
    }
}

// MARK: - Activation gate

/// Resumes one activation's continuation exactly once: with MenuBarAgent's answer or with the
/// timeout, whichever comes first.
@available(macOS 27.0, *)
private nonisolated final class ActivationGate: Sendable {
    private nonisolated struct State: Sendable {
        var continuation: CheckedContinuation<Void, any Error>?
        var result: Result<Void, MenuBarVisibilityRestriction27.RestrictionError>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Hands over the continuation; resumes it at once if the outcome is already known.
    func install(_ continuation: CheckedContinuation<Void, any Error>) {
        let earlier = state.withLock { state in
            if state.result == nil {
                state.continuation = continuation
            }
            return state.result
        }
        if let earlier {
            continuation.resume(with: earlier)
        }
    }

    /// Records the outcome and resumes the continuation, unless an outcome was recorded
    /// before.
    ///
    /// - Returns: Whether this was the first outcome.
    @discardableResult
    func finish(_ result: Result<Void, MenuBarVisibilityRestriction27.RestrictionError>) -> Bool {
        let (isFirst, continuation) = state.withLock { state -> (Bool, CheckedContinuation<Void, any Error>?) in
            guard state.result == nil else {
                return (false, nil)
            }
            state.result = result
            let continuation = state.continuation
            state.continuation = nil
            return (true, continuation)
        }
        continuation?.resume(with: result)
        return isFirst
    }
}

// MARK: - Runtime

/// The framework's classes and the implementations of the selectors used, looked up once.
@available(macOS 27.0, *)
private nonisolated struct RestrictionRuntime: @unchecked Sendable {
    private typealias AllocFunction = @convention(c) (AnyClass, Selector) -> UnsafeMutableRawPointer?
    private typealias InitFunction = @convention(c) (UnsafeMutableRawPointer, Selector) -> UnsafeMutableRawPointer?
    private typealias ConfigurationInitFunction = @convention(c) (
        UnsafeMutableRawPointer,
        Selector,
        NSArray,
        NSArray
    ) -> UnsafeMutableRawPointer?
    private typealias ActivateFunction = @convention(c) (
        AnyObject,
        Selector,
        AnyObject,
        @convention(block) @Sendable (NSError?) -> Void
    ) -> Void
    private typealias InvalidateFunction = @convention(c) (AnyObject, Selector) -> Void

    private static let frameworkPath = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"

    private static let allocSelector = NSSelectorFromString("alloc")
    private static let initSelector = NSSelectorFromString("init")
    private static let configurationInitSelector = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
    private static let activateSelector = NSSelectorFromString("activateWithConfiguration:completionHandler:")
    private static let invalidateSelector = NSSelectorFromString("invalidate")

    /// The runtime, or `nil` when anything is missing. Loaded on first use, once per session.
    static let shared = RestrictionRuntime()

    private let configurationClass: AnyClass
    private let assertionClass: AnyClass
    private let allocConfiguration: AllocFunction
    private let initConfiguration: ConfigurationInitFunction
    private let allocAssertion: AllocFunction
    private let initAssertion: InitFunction
    private let activateAssertion: ActivateFunction
    private let invalidateAssertion: InvalidateFunction

    private init?() {
        let logger = Logger(category: "MenuBarVisibilityRestriction27")
        guard dlopen(Self.frameworkPath, RTLD_LAZY) != nil else {
            logger.error("MenuBarClientCore could not be loaded")
            return nil
        }
        guard
            let configurationClass = NSClassFromString("MBAssessmentModeConfiguration"),
            let assertionClass = NSClassFromString("MBAssessmentModeAssertion"),
            let allocConfiguration = Self.classImplementation(of: configurationClass, Self.allocSelector),
            let initConfiguration = Self.instanceImplementation(of: configurationClass, Self.configurationInitSelector),
            let allocAssertion = Self.classImplementation(of: assertionClass, Self.allocSelector),
            let initAssertion = Self.instanceImplementation(of: assertionClass, Self.initSelector),
            let activateAssertion = Self.instanceImplementation(of: assertionClass, Self.activateSelector),
            let invalidateAssertion = Self.instanceImplementation(of: assertionClass, Self.invalidateSelector)
        else {
            logger.error("MenuBarClientCore lacks a class or selector of the visibility restriction")
            return nil
        }
        self.configurationClass = configurationClass
        self.assertionClass = assertionClass
        self.allocConfiguration = unsafeBitCast(allocConfiguration, to: AllocFunction.self)
        self.initConfiguration = unsafeBitCast(initConfiguration, to: ConfigurationInitFunction.self)
        self.allocAssertion = unsafeBitCast(allocAssertion, to: AllocFunction.self)
        self.initAssertion = unsafeBitCast(initAssertion, to: InitFunction.self)
        self.activateAssertion = unsafeBitCast(activateAssertion, to: ActivateFunction.self)
        self.invalidateAssertion = unsafeBitCast(invalidateAssertion, to: InvalidateFunction.self)
    }

    /// A configuration that allows the given system items and applications.
    ///
    /// `alloc` returns an owned object, the `init` method takes ownership of it and returns an
    /// owned object (or releases it and returns `nil`), so the pointers pass unmanaged.
    func makeConfiguration(systemItems: [NSNumber], bundleIDs: [String]) -> NSObject? {
        guard let allocated = allocConfiguration(configurationClass, Self.allocSelector) else {
            return nil
        }
        let initialized = initConfiguration(allocated, Self.configurationInitSelector, systemItems as NSArray, bundleIDs as NSArray)
        return initialized.map { Unmanaged<NSObject>.fromOpaque($0).takeRetainedValue() }
    }

    /// A new, inactive assertion.
    func makeAssertion() -> NSObject? {
        guard let allocated = allocAssertion(assertionClass, Self.allocSelector) else {
            return nil
        }
        return initAssertion(allocated, Self.initSelector).map { Unmanaged<NSObject>.fromOpaque($0).takeRetainedValue() }
    }

    /// Activates an assertion once; the framework calls `completion` on a background queue.
    func activate(_ assertion: NSObject, configuration: NSObject, completion: @escaping @convention(block) @Sendable (NSError?) -> Void) {
        activateAssertion(assertion, Self.activateSelector, configuration, completion)
    }

    /// Releases an assertion; returns at once.
    func invalidate(_ assertion: NSObject) {
        invalidateAssertion(assertion, Self.invalidateSelector)
    }

    private static func classImplementation(of cls: AnyClass, _ selector: Selector) -> IMP? {
        guard let method = class_getClassMethod(cls, selector) else {
            return nil
        }
        return method_getImplementation(method)
    }

    private static func instanceImplementation(of cls: AnyClass, _ selector: Selector) -> IMP? {
        guard let method = class_getInstanceMethod(cls, selector) else {
            return nil
        }
        return method_getImplementation(method)
    }
}
