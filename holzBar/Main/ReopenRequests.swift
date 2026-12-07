//
//  ReopenRequests.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: ignoring reopen requests that are not the user's, follows
//  MonitorControl (https://github.com/MonitorControl/MonitorControl, MIT License)
//

import AppKit
import OSLog

/// Decides whether a reopen of the running app opens Settings, and counts the outcomes.
///
/// When holzBar runs and is opened again, macOS sends it a reopen Apple event. A launch by the
/// user (the Dock, the Finder, Spotlight, the Apps app or Launchpad) opens Settings; the same
/// event sent by anything else, such as Siri or Shortcuts on macOS 27, is ignored.
/// ``ReopenGate`` makes the decision; this type reads the event and keeps the counts.
@MainActor
enum ReopenRequests {
    /// How many reopens opened Settings since holzBar started.
    private(set) static var opened = 0

    /// How many reopens were ignored since holzBar started, for any reason.
    private(set) static var ignored = 0

    /// When a reopen last opened Settings.
    private static var lastOpened: ContinuousClock.Instant?

    private static let logger = Logger(category: "ReopenRequests")

    /// Whether the reopen being handled opens Settings.
    ///
    /// Call it only while AppKit handles the reopen event, from
    /// `applicationShouldHandleReopen(_:hasVisibleWindows:)`: the event is readable only then.
    static func shouldOpenSettings() -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let sender = event.flatMap(senderBundleIdentifier)
        let originalSender = event.flatMap(originalSenderBundleIdentifier)
        let now = ContinuousClock.now
        let decision = ReopenGate.decide(
            sender: sender,
            originalSender: originalSender,
            now: now,
            lastOpened: lastOpened
        )
        switch decision {
        case .openSettings:
            opened += 1
            lastOpened = now
            logger.debug(
                "Reopen opens Settings (sender: \(sender ?? "unknown", privacy: .private), original sender: \(originalSender ?? "unknown", privacy: .private))"
            )
            return true
        case .ignore(let reason):
            ignored += 1
            logger.debug(
                "Reopen ignored, \(reason.rawValue, privacy: .public) (sender: \(sender ?? "unknown", privacy: .private), original sender: \(originalSender ?? "unknown", privacy: .private))"
            )
            return false
        }
    }

    /// The bundle identifier of the process that the event names as its sender.
    ///
    /// When the system relays a launch, this is the process that asked for it (the Dock, the
    /// Finder), not the system process that delivered the event.
    private static func senderBundleIdentifier(of event: NSAppleEventDescriptor) -> String? {
        guard let descriptor = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr)) else {
            return nil
        }
        return bundleIdentifier(ofProcess: descriptor.int32Value)
    }

    /// The bundle identifier of the process at the event's original address, when that
    /// address can be turned into a process identifier.
    private static func originalSenderBundleIdentifier(of event: NSAppleEventDescriptor) -> String? {
        guard
            let address = event.attributeDescriptor(forKeyword: AEKeyword(keyOriginalAddressAttr)),
            let pidDescriptor = address.coerce(toDescriptorType: DescType(typeKernelProcessID))
        else {
            return nil
        }
        let data = pidDescriptor.data
        guard data.count == MemoryLayout<pid_t>.size else {
            return nil
        }
        let pid = data.withUnsafeBytes { $0.loadUnaligned(as: pid_t.self) }
        return bundleIdentifier(ofProcess: pid)
    }

    /// The bundle identifier of a running process, or `nil` for an invalid identifier, a
    /// process that has ended or one without a bundle identifier.
    private static func bundleIdentifier(ofProcess pid: pid_t) -> String? {
        guard pid > 0 else {
            return nil
        }
        guard
            let identifier = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
            !identifier.isEmpty
        else {
            return nil
        }
        return identifier
    }
}
