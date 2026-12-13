//
//  Signposts.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import OSLog

/// Signposts that show where holzBar's time goes, for Instruments and `log stream`.
///
/// They exist only in local measurement builds. A build gets them when it passes
/// `SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) HOLZBAR_SIGNPOSTS'` to `xcodebuild`;
/// without that switch the functions here compile to nothing.
///
/// A signpost carries a fixed name and one number: a count, a process identifier, an error
/// code or an outcome, and never a name of an app, an item or a window. As the outcome at the
/// end of an interval, 1 means done, 0 failed or refused, and -1 cut short. `item.open` ends
/// with 1 for clicked, 2 for pressed, 3 for clicked after a release, and 0 for failed.
nonisolated enum Signposts {
    /// An interval that has begun. Pass it to `end(_:_:)`.
    struct Interval: Sendable {
        #if HOLZBAR_SIGNPOSTS
        fileprivate let name: StaticString
        fileprivate let state: OSSignpostIntervalState
        #endif
    }

    #if HOLZBAR_SIGNPOSTS
    private static let signposter = OSSignposter(
        subsystem: Bundle.main.bundleIdentifier ?? "",
        category: "Performance"
    )
    #endif

    /// Begins an interval with the given name.
    @inline(__always)
    static func begin(_ name: StaticString, _ value: @autoclosure () -> Int = 0) -> Interval {
        #if HOLZBAR_SIGNPOSTS
        let number = value()
        let id = signposter.makeSignpostID()
        let state = signposter.beginInterval(name, id: id, "value \(number, privacy: .public)")
        return Interval(name: name, state: state)
        #else
        return Interval()
        #endif
    }

    /// Ends an interval that `begin(_:_:)` returned.
    @inline(__always)
    static func end(_ interval: Interval, _ value: @autoclosure () -> Int = 0) {
        #if HOLZBAR_SIGNPOSTS
        let number = value()
        signposter.endInterval(interval.name, interval.state, "value \(number, privacy: .public)")
        #endif
    }

    /// Marks a single moment.
    @inline(__always)
    static func event(_ name: StaticString, _ value: @autoclosure () -> Int = 0) {
        #if HOLZBAR_SIGNPOSTS
        let number = value()
        signposter.emitEvent(name, "value \(number, privacy: .public)")
        #endif
    }

    /// Runs the body inside an interval with the given name.
    @inline(__always)
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let interval = begin(name)
        defer { end(interval) }
        return try body()
    }
}
