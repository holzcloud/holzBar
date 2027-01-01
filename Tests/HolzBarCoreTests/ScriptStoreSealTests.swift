// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation
import Testing
@testable import HolzBarCore

@Suite("ScriptStoreSeal")
struct ScriptStoreSealTests {
    private let key = SymmetricKey(data: Data(repeating: 1, count: ScriptStoreSeal.keyByteCount))
    private let otherKey = SymmetricKey(data: Data(repeating: 2, count: ScriptStoreSeal.keyByteCount))
    private let hash = String(repeating: "a", count: 64)

    private func store() -> ScriptStoreFile {
        var file = ScriptStoreFile()
        file.folderPath = "/Users/test/Scripts"
        file.approvals = ["a.sh": hash]
        return file
    }

    private func sealed(_ file: ScriptStoreFile) throws -> Data {
        let plain = try #require(file.encoded())
        return try #require(ScriptStoreSeal.sealed(plain, key: key))
    }

    private func changed(_ data: Data, _ old: String, to new: String) throws -> Data {
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains(old))
        return Data(text.replacingOccurrences(of: old, with: new).utf8)
    }

    @Test("A sealed file holds with its key and still reads as the same store")
    func sealedFileVerifies() throws {
        let file = store()
        let data = try sealed(file)
        #expect(ScriptStoreSeal.hasSeal(data))
        #expect(ScriptStoreSeal.isValid(data, key: key))
        #expect(ScriptStoreSeal.verdict(on: data, key: .found(key)) == .verified)
        #expect(ScriptStoreFile.decode(data) == .file(file))
        let plain = try #require(file.encoded())
        #expect(data.count == plain.count + ScriptStoreSeal.overhead)
        #expect(ScriptStoreSeal.overhead <= ScriptStoreFile.sealReserveBytes)
    }

    @Test("A change to any part of a sealed file breaks its seal")
    func changesAreFound() throws {
        let data = try sealed(store())
        let changes = [
            try changed(data, hash, to: String(repeating: "b", count: 64)),
            try changed(data, "a.sh", to: "b.sh"),
            try changed(data, "Scripts", to: "Other"),
            try changed(data, "\"version\":1", to: "\"version\": 1"),
            data + Data(" ".utf8),
            data.dropLast(),
        ]
        for change in changes {
            #expect(!ScriptStoreSeal.isValid(Data(change), key: key))
            #expect(ScriptStoreSeal.verdict(on: Data(change), key: .found(key)) == .rejected)
        }
    }

    @Test("A file without a seal, or with the seal of another key, does not count")
    func foreignFilesAreRejected() throws {
        let file = store()
        let plain = try #require(file.encoded())
        #expect(!ScriptStoreSeal.hasSeal(plain))
        #expect(ScriptStoreSeal.verdict(on: plain, key: .found(key)) == .rejected)
        #expect(ScriptStoreSeal.verdict(on: plain, key: .unavailable) == .rejected)
        let foreign = try #require(ScriptStoreSeal.sealed(plain, key: otherKey))
        #expect(ScriptStoreSeal.verdict(on: foreign, key: .found(key)) == .rejected)
        let own = try sealed(file)
        #expect(ScriptStoreSeal.verdict(on: own, key: .missing) == .rejected)
    }

    @Test("While the key cannot be read, a sealed file is neither accepted nor rejected")
    func unavailableKeyDecidesNothing() throws {
        #expect(ScriptStoreSeal.verdict(on: try sealed(store()), key: .unavailable) == .unavailable)
    }

    @Test("Broken seals are refused without a crash")
    func brokenSeals() {
        let code = String(repeating: "0", count: 64)
        let broken = [
            "", "{", "{\"seal\":\"", "{\"seal\":\"\(code)", "{\"seal\":\"\(code)\",",
            "{\"seal\":\"\(String(repeating: "z", count: 64))\",\"version\":1}",
            "{\"seal\":\"abc\",\"version\":1}",
        ]
        for text in broken {
            #expect(!ScriptStoreSeal.isValid(Data(text.utf8), key: key))
        }
        #expect(ScriptStoreSeal.sealed(Data(), key: key) == nil)
        #expect(ScriptStoreSeal.sealed(Data("[1]".utf8), key: key) == nil)
    }

    @Test("Removing the approvals keeps the rest and remembers that the user has to allow again")
    func removingApprovals() throws {
        var file = store()
        file.timeLimits = ["a.sh": 30]
        let result = file.removingApprovals(file.approvals)
        #expect(result.approvals.isEmpty)
        #expect(result.approvalsNeedRenewal)
        #expect(result.timeLimits == ["a.sh": 30])
        #expect(result.folderPath == file.folderPath)
        #expect(ScriptStoreFile.decode(try #require(result.encoded())) == .file(result))
        #expect(!ScriptStoreFile().removingApprovals([:]).approvalsNeedRenewal)
    }
}
