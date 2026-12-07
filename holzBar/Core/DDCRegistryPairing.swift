//
//  DDCRegistryPairing.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: DDC/CI on Apple silicon, follows
//  MonitorControl (https://github.com/MonitorControl/MonitorControl, MIT License) and
//  m1ddc by waydabber (https://github.com/waydabber/m1ddc, MIT License)
//

import Foundation

/// Decides which DDC channel belongs to which framebuffer, from names read in the I/O Registry.
///
/// A DDC channel and the framebuffer that reports the monitor's numbers are different registry
/// entries. What ties them is the display pipe they hang off: a framebuffer's parent is the
/// pipe itself (`dispext0`), and a channel's parent is an interface of that pipe whose name
/// starts with the pipe's name and a colon (`dispext0:…`). A pipe name is lowercase letters
/// followed by a number. A channel and a framebuffer are paired only when they are the only
/// ones of their kind on the same pipe and the framebuffer has all three numbers; anything else
/// gives no pair. Pairing never depends on the order the registry lists entries in.
nonisolated enum DDCRegistryPairing {
    /// A registry entry that can open a DDC channel.
    struct Channel: Equatable, Sendable {
        /// The name of the entry's parent in the service plane.
        let parentName: String
    }

    /// A registry entry that drives a display and may report the monitor's numbers.
    struct Framebuffer: Equatable, Sendable {
        /// The name of the entry's parent in the service plane.
        let parentName: String
        /// The monitor's vendor, product and serial number, or `nil` when one of them is missing.
        let numbers: DDCDisplayMatch.Framebuffer?
    }

    /// The pipe a channel belongs to: the part of its parent's name before the first colon, when
    /// that part is a pipe name and a colon follows it.
    static func pipe(of channel: Channel) -> String? {
        guard let colon = channel.parentName.firstIndex(of: ":") else {
            return nil
        }
        let prefix = String(channel.parentName[..<colon])
        return isPipeName(prefix) ? prefix : nil
    }

    /// The pipe a framebuffer belongs to: its parent's name, when that is a pipe name.
    static func pipe(of framebuffer: Framebuffer) -> String? {
        isPipeName(framebuffer.parentName) ? framebuffer.parentName : nil
    }

    /// The pairs, as the index of a framebuffer to the index of its channel. A framebuffer is
    /// in the result only when it has its numbers and shares its pipe with exactly one channel
    /// and no other framebuffer.
    static func pair(channels: [Channel], framebuffers: [Framebuffer]) -> [Int: Int] {
        var channelsByPipe = [String: [Int]]()
        for (index, channel) in channels.enumerated() {
            if let pipe = pipe(of: channel) {
                channelsByPipe[pipe, default: []].append(index)
            }
        }
        var framebuffersByPipe = [String: [Int]]()
        for (index, framebuffer) in framebuffers.enumerated() {
            if let pipe = pipe(of: framebuffer) {
                framebuffersByPipe[pipe, default: []].append(index)
            }
        }
        var pairs = [Int: Int]()
        for (pipe, framebufferIndices) in framebuffersByPipe {
            guard
                framebufferIndices.count == 1,
                let framebufferIndex = framebufferIndices.first,
                framebuffers[framebufferIndex].numbers != nil,
                let channelIndices = channelsByPipe[pipe],
                channelIndices.count == 1,
                let channelIndex = channelIndices.first
            else {
                continue
            }
            pairs[framebufferIndex] = channelIndex
        }
        return pairs
    }

    /// Whether a name is lowercase ASCII letters followed by ASCII digits, at least one of each.
    static func isPipeName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let firstDigit = bytes.firstIndex(where: isDigit), firstDigit > 0 else {
            return false
        }
        return bytes[..<firstDigit].allSatisfy { $0 >= 0x61 && $0 <= 0x7A }
            && bytes[firstDigit...].allSatisfy(isDigit)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        byte >= 0x30 && byte <= 0x39
    }
}
