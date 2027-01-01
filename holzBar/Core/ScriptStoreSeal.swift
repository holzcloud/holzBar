//
//  ScriptStoreSeal.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CryptoKit
import Foundation

/// The seal of `Scripts.json`: a message authentication code over the whole file, made with a
/// key that only holzBar has.
///
/// The file holds what the user allowed to run, and any process of the user can write it. With
/// the seal, an approval counts only when holzBar wrote the file: a file without a seal, with a
/// seal of another key or changed after it was sealed loses its approvals.
///
/// The seal is the first member of the JSON object, `{"seal":"<64 hexadecimal characters>",…`,
/// and it covers every other byte of the file, so a reader needs no particular encoder to check
/// it. A build that does not know the member ignores it.
nonisolated enum ScriptStoreSeal {
    /// The length of the key, in bytes.
    static let keyByteCount = 32

    /// What the keychain said when holzBar asked for its key.
    nonisolated enum Key: Sendable {
        case found(SymmetricKey)
        /// There is no key: nothing holzBar sealed can be checked, and nothing was sealed with
        /// a key that is still there.
        case missing
        /// The key could not be read just now, for example because the user denied it. It says
        /// nothing about the file.
        case unavailable
    }

    /// What holzBar does with the approvals of a sealed file.
    nonisolated enum Verdict: Equatable, Sendable {
        /// The file is as holzBar sealed it: the approvals count.
        case verified
        /// The file is not: the approvals go.
        case rejected
        /// The key could not be read: the approvals do not count for now and stay in the file.
        case unavailable
    }

    private static let head = Data(#"{"seal":""#.utf8)
    private static let tail = Data(#"","#.utf8)
    /// The characters of the code in the file.
    private static let codeLength = 2 * SHA256.byteCount

    /// How many bytes sealing adds to a file.
    static let overhead = head.count + codeLength + tail.count - 1

    /// Whether the data starts with a seal, so that a key is worth asking for.
    static func hasSeal(_ data: Data) -> Bool {
        data.starts(with: head)
    }

    /// The JSON object with the seal in front, or `nil` when `data` is not an object with at
    /// least one member.
    static func sealed(_ data: Data, key: SymmetricKey) -> Data? {
        guard data.first == UInt8(ascii: "{"), data.count > 2 else {
            return nil
        }
        let code = HMAC<SHA256>.authenticationCode(for: data, using: key)
        var result = head
        result.append(contentsOf: code.map { String(format: "%02x", $0) }.joined().utf8)
        result.append(tail)
        result.append(data.dropFirst())
        return result
    }

    /// Whether the seal of `data` was made with `key` over exactly these bytes.
    static func isValid(_ data: Data, key: SymmetricKey) -> Bool {
        let bytes = [UInt8](data)
        let headerLength = head.count + codeLength + tail.count
        guard
            bytes.count > headerLength,
            hasSeal(data),
            bytes[(head.count + codeLength)..<headerLength].elementsEqual(tail),
            let code = decoded(bytes[head.count..<(head.count + codeLength)])
        else {
            return false
        }
        var content = Data("{".utf8)
        content.append(contentsOf: bytes[headerLength...])
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: content, using: key)
    }

    /// What to do with the approvals of `data`.
    static func verdict(on data: Data, key: Key) -> Verdict {
        guard hasSeal(data) else {
            return .rejected
        }
        switch key {
        case .found(let key): return isValid(data, key: key) ? .verified : .rejected
        case .missing: return .rejected
        case .unavailable: return .unavailable
        }
    }

    /// The bytes of lowercase hexadecimal characters, or `nil` when one is something else.
    private static func decoded(_ characters: ArraySlice<UInt8>) -> Data? {
        func value(_ character: UInt8) -> UInt8? {
            switch character {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): character - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): character - UInt8(ascii: "a") + 10
            default: nil
            }
        }
        var result = Data(capacity: characters.count / 2)
        var index = characters.startIndex
        while index + 1 < characters.endIndex {
            guard let high = value(characters[index]), let low = value(characters[index + 1]) else {
                return nil
            }
            result.append(high << 4 | low)
            index += 2
        }
        return result
    }
}
