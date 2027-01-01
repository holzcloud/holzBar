//
//  ScriptStoreKeychain.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import CryptoKit
import Foundation
import OSLog
import Security

/// The key that seals `Scripts.json` (``ScriptStoreSeal``), a generic password in the user's
/// login keychain.
///
/// macOS lets holzBar use the item it made; another program that asks for it makes macOS ask
/// the user, and so does an item that another program put there under the same name. holzBar
/// is signed without a team, so after an update macOS asks once before the new version may use
/// the item. Every call can wait for that question, so none of them runs on the main thread.
nonisolated enum ScriptStoreKeychain {
    private static let service = "com.holzcloud.holzBar.ScriptStore"
    private static let account = "seal"

    /// The key, when there is one and holzBar may use it.
    @concurrent
    static func readKey() async -> ScriptStoreSeal.Key {
        read()
    }

    /// The key, made and stored when there is none.
    @concurrent
    static func readOrCreateKey() async -> ScriptStoreSeal.Key {
        let found = read()
        guard case .missing = found else {
            return found
        }
        var bytes = [UInt8](repeating: 0, count: ScriptStoreSeal.keyByteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return .unavailable
        }
        var item = query()
        item[kSecAttrLabel] = "holzBar script approvals"
        item[kSecValueData] = Data(bytes)
        let status = SecItemAdd(item as CFDictionary, nil)
        switch status {
        case errSecSuccess:
            return .found(SymmetricKey(data: bytes))
        case errSecDuplicateItem:
            return read()
        default:
            report(status, "Could not store the key of the script approvals")
            return .unavailable
        }
    }

    private static func query() -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    private static func read() -> ScriptStoreSeal.Key {
        var query = query()
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, data.count == ScriptStoreSeal.keyByteCount else {
                report(status, "The key of the script approvals is not a key")
                return .unavailable
            }
            return .found(SymmetricKey(data: data))
        case errSecItemNotFound:
            return .missing
        default:
            report(status, "Could not read the key of the script approvals")
            return .unavailable
        }
    }

    private static func report(_ status: OSStatus, _ message: String) {
        Logger(category: "ScriptStoreKeychain")
            .error("\(message, privacy: .public) (status \(status, privacy: .public))")
    }
}
