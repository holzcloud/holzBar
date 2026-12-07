//
//  NowPlayingLine.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Darwin
import Foundation

/// What the helper knows about the app that plays, already cleaned: only the values that may
/// cross the pipe.
struct NowPlayingState: Equatable, Sendable {
    var bundleIdentifier: String?
    var isPlaying = false
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double?
    var elapsed: Double?
    var rate: Double?
    /// When the elapsed time was taken, in seconds since 1970.
    var timestamp: Double?
}

/// The lines the helper prints: one JSON object per line, in the protocol the app parses.
enum NowPlayingLine {
    /// The protocol version.
    static let version = 1
    /// The longest line the app accepts, in bytes.
    static let maxLineBytes = 65_536
    /// The longest text sent, in characters.
    static let maxTextCharacters = 500
    /// The most UTF-8 bytes of one text before escaping. Even if every byte had to be escaped
    /// (six bytes each), three texts stay far below ``maxLineBytes``.
    static let maxTextBytes = 2_000
    /// The longest bundle identifier the app accepts, in characters.
    static let maxBundleLength = 200

    /// Why the helper could not ask; the raw value is the protocol's name.
    enum Failure: String, Error, Sendable {
        case framework
        case symbol
        case timeout
        case unavailable

        /// The exit status that follows the error line.
        var exitStatus: Int32 {
            switch self {
            case .framework: 3
            case .symbol: 4
            case .unavailable: 5
            case .timeout: 6
            }
        }
    }

    /// The line for nothing playing.
    static let none = "{\"v\":\(version),\"none\":true}"

    /// The line for a failure.
    static func error(_ failure: Failure) -> String {
        "{\"v\":\(version),\"error\":\(quoted(failure.rawValue))}"
    }

    /// The line for a state: the app and what it plays, or ``none`` when no app can be named,
    /// or when it neither plays nor has a title, an artist or an album.
    static func line(for state: NowPlayingState) -> String {
        guard let bundle = state.bundleIdentifier, isValidBundle(bundle) else {
            return none
        }
        let title = text(state.title)
        let artist = text(state.artist)
        let album = text(state.album)
        guard state.isPlaying || title != nil || artist != nil || album != nil else {
            return none
        }
        var fields = ["\"v\":\(version)", "\"bundle\":\(quoted(bundle))", "\"playing\":\(state.isPlaying)"]
        for (key, value) in [("title", title), ("artist", artist), ("album", album)] {
            if let value {
                fields.append("\(quoted(key)):\(quoted(value))")
            }
        }
        let numbers: [(String, Double?)] = [
            ("duration", state.duration.flatMap { $0 > 0 ? $0 : nil }),
            ("elapsed", state.elapsed.flatMap { $0 >= 0 ? $0 : nil }),
            ("rate", state.rate),
            ("at", state.timestamp),
        ]
        for (key, value) in numbers {
            if let value, value.isFinite {
                fields.append("\(quoted(key)):\(value)")
            }
        }
        let line = "{" + fields.joined(separator: ",") + "}"
        return line.utf8.count <= maxLineBytes ? line : none
    }

    // MARK: Values

    /// Letters, digits, `.`, `-` and `_` only, at most ``maxBundleLength`` characters.
    static func isValidBundle(_ value: String) -> Bool {
        guard !value.isEmpty, value.unicodeScalars.count <= maxBundleLength else {
            return false
        }
        return value.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2E, 0x2D, 0x5F: true
            default: false
            }
        }
    }

    /// Trimmed text, at most ``maxTextCharacters`` characters and ``maxTextBytes`` UTF-8 bytes;
    /// `nil` when nothing is left.
    static func text(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        var bytes = 0
        for character in clean.prefix(maxTextCharacters) {
            bytes += character.utf8.count
            guard bytes <= maxTextBytes else {
                break
            }
            result.append(character)
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// `value` as a JSON string.
    static func quoted(_ value: String) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    let digits = String(scalar.value, radix: 16)
                    result += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}

/// Writes whole lines to standard output.
enum NowPlayingOutput {
    /// Ignores the signal a closed pipe would send, so a write to it fails instead and the
    /// helper can end quietly.
    static func prepare() {
        signal(SIGPIPE, SIG_IGN)
    }

    /// Writes `line` and a newline completely. When the reader is gone (or the write fails
    /// otherwise), the helper ends with status 0.
    static func write(_ line: String) {
        var bytes = Array(line.utf8)
        bytes.append(0x0A)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { buffer in
                Darwin.write(STDOUT_FILENO, buffer.baseAddress?.advanced(by: offset), buffer.count - offset)
            }
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR {
                continue
            } else {
                exit(0)
            }
        }
    }

    /// Writes the error line for `failure` and ends with its status.
    static func fail(_ failure: NowPlayingLine.Failure) -> Never {
        write(NowPlayingLine.error(failure))
        exit(failure.exitStatus)
    }
}
