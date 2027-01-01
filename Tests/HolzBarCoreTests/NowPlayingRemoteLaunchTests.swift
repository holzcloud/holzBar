//
//  NowPlayingRemoteLaunchTests.swift
//  holzBarTests
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation
import Testing
@testable import HolzBarCore

@Suite("NowPlayingRemoteLaunch")
struct NowPlayingRemoteLaunchTests {
    private let bundle = "/Applications/holzBar.app"
    private var helper: String {
        bundle + "/Contents/Frameworks/NowPlayingRemote.framework/Versions/A/NowPlayingRemote"
    }

    // MARK: Arguments

    @Test("The arguments are the switches, the program, the separator, the helper and the entry point")
    func argumentsForEachEntryPoint() throws {
        for entryPoint in NowPlayingRemoteLaunch.EntryPoint.allCases {
            let arguments = try #require(
                NowPlayingRemoteLaunch.arguments(helperPath: helper, bundlePath: bundle, entryPoint: entryPoint)
            )
            #expect(arguments == ["-f", "-e", NowPlayingRemoteLaunch.program, "--", helper, entryPoint.rawValue])
        }
        #expect(NowPlayingRemoteLaunch.EntryPoint.stream.rawValue == "holzbar_now_playing_stream")
    }

    @Test("The helper path is given in its clean form")
    func cleanForm() {
        let messy = bundle + "//Contents/./Frameworks/NowPlayingRemote.framework/Versions/A/../A/NowPlayingRemote"
        #expect(NowPlayingRemoteLaunch.acceptedHelperPath(messy, bundlePath: bundle + "/") == helper)
    }

    @Test("A helper outside the bundle, climbing out of it or in a look-alike folder is refused")
    func outsidePathsAreRefused() {
        let refused = [
            "/tmp/NowPlayingRemote",
            "/Applications/Other.app/Contents/Frameworks/NowPlayingRemote.framework/NowPlayingRemote",
            bundle + "/../Evil/NowPlayingRemote",
            bundle + "/Contents/../../NowPlayingRemote",
            bundle + "/../../../../../NowPlayingRemote",
            "/Applications/holzBar.appendix/Contents/Frameworks/NowPlayingRemote.framework/NowPlayingRemote",
            "/Applications/holzBar.app.evil/NowPlayingRemote",
            bundle,
            bundle + "/.",
        ]
        for path in refused {
            #expect(NowPlayingRemoteLaunch.acceptedHelperPath(path, bundlePath: bundle) == nil, "\(path)")
            #expect(
                NowPlayingRemoteLaunch.arguments(helperPath: path, bundlePath: bundle, entryPoint: .stream) == nil,
                "\(path)"
            )
        }
    }

    @Test("Relative paths, control characters and another executable name are refused")
    func malformedPathsAreRefused() {
        let framework = "/Contents/Frameworks/NowPlayingRemote.framework/"
        let refused = [
            "Contents/Frameworks/NowPlayingRemote.framework/NowPlayingRemote",
            "./NowPlayingRemote",
            "",
            bundle + framework + "NowPlayingRemote\n",
            bundle + "/Contents\u{0}/Frameworks/NowPlayingRemote",
            bundle + "/Contents\u{1B}/NowPlayingRemote",
            bundle + "/Contents\u{85}/NowPlayingRemote",
            bundle + framework + "Other",
            bundle + framework + "nowplayingremote",
            bundle + framework + "NowPlayingRemote.dylib",
            bundle + framework + "NowPlayingRemote/..",
        ]
        for path in refused {
            #expect(NowPlayingRemoteLaunch.acceptedHelperPath(path, bundlePath: bundle) == nil, "\(path.debugDescription)")
        }
    }

    @Test("An empty, relative, root or control-character bundle path refuses every helper")
    func badBundlePaths() {
        for bundlePath in ["", "/", "//", "/.", "/Applications/..", "Applications/holzBar.app", "/Applications/holz\tBar.app"] {
            #expect(NowPlayingRemoteLaunch.acceptedHelperPath(helper, bundlePath: bundlePath) == nil, "\(bundlePath)")
        }
    }

    // MARK: Environment and limits

    @Test("The environment is exactly the system tool folders and the C locale")
    func environment() {
        #expect(NowPlayingRemoteLaunch.environment == ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"])
    }

    @Test("The line limit is the parser's and the names match the helper target")
    func limitsAndNames() {
        #expect(NowPlayingRemoteLaunch.maxLineBytes == NowPlayingRemoteMessage.maxLineBytes)
        #expect(NowPlayingRemoteLaunch.helperIdentifier == "com.holzcloud.holzBar.NowPlayingRemote")
        #expect(NowPlayingRemoteLaunch.executableName == "NowPlayingRemote")
        #expect(NowPlayingRemoteLaunch.frameworkName == "NowPlayingRemote.framework")
    }

    // MARK: Program

    @Test("The program contains none of the forbidden words")
    func programAvoidsForbiddenWords() {
        let forbidden = [
            "system", "exec", "open", "eval", "require", "use ", "do ", "`", "qx", "fork", "kill",
            "unlink", "%ENV", "$ENV", "@INC", "perl",
        ]
        let program = NowPlayingRemoteLaunch.program
        for word in forbidden {
            #expect(!program.contains(word), "\(word)")
        }
        #expect(!program.lowercased().contains("perl"))
    }

    @Test("The program boots the loader, loads, finds and calls, and exits 3 and 4 on failure")
    func programBehaviour() throws {
        let program = NowPlayingRemoteLaunch.program
        #expect(program.contains("DynaLoader::boot_DynaLoader("))
        #expect(program.contains("@ARGV"))
        #expect(program.contains("DynaLoader::dl_load_file($path, 0) or exit 3;"))
        #expect(program.contains("DynaLoader::dl_find_symbol($library, $name) or exit 4;"))
        #expect(program.contains("DynaLoader::dl_install_xsub("))
        #expect(program.contains("->()"))
        #expect(NowPlayingRemoteLaunch.libraryMissingStatus == 3)
        #expect(NowPlayingRemoteLaunch.symbolMissingStatus == 4)
        // The loader must be booted before it is used.
        let boot = try #require(program.range(of: "boot_DynaLoader")).lowerBound
        let load = try #require(program.range(of: "dl_load_file")).lowerBound
        #expect(boot < load)
        #expect(NowPlayingRemoteLaunch.switches == ["-f", "-e"])
    }

    // MARK: Requirement

    private let hash: [UInt8] = Array(0..<20)
    private let hashHex = "000102030405060708090a0b0c0d0e0f10111213"

    private var releaseDigest: [UInt8] {
        let text = Array(NowPlayingRemoteLaunch.releaseCertificateSHA256)
        return stride(from: 0, to: text.count, by: 2).compactMap { UInt8(String(text[$0...$0 + 1]), radix: 16) }
    }

    @Test("In a release the helper needs the release certificate and the pinned code hash")
    func releaseHelperRequirement() {
        #expect(
            NowPlayingRemoteLaunch.requirement(codeDirectoryHash: hash, signer: .release)
                == "identifier \"com.holzcloud.holzBar.NowPlayingRemote\""
                + " and certificate leaf = H\"\(NowPlayingRemoteLaunch.releaseCertificateSHA1)\" and cdhash H\"\(hashHex)\""
        )
        #expect(
            NowPlayingRemoteLaunch.releaseRequirement(identifier: NowPlayingRemoteLaunch.appIdentifier)
                == "identifier \"com.holzcloud.holzBar\" and certificate leaf = H\"c06b72cc76bcfc1c57a00ba5c6bcd59e2a4e7e7e\""
        )
    }

    @Test("In an ad hoc build the helper needs its identifier and the pinned code hash")
    func adHocHelperRequirement() {
        #expect(
            NowPlayingRemoteLaunch.requirement(codeDirectoryHash: hash, signer: .adHoc)
                == "identifier \"com.holzcloud.holzBar.NowPlayingRemote\" and cdhash H\"\(hashHex)\""
        )
    }

    @Test("A code hash of the wrong length gives no requirement")
    func wrongLengths() {
        for bad in [[], Array(hash.prefix(19)), hash + [0], Array(repeating: UInt8(1), count: 32)] {
            #expect(NowPlayingRemoteLaunch.requirement(codeDirectoryHash: bad, signer: .release) == nil)
            #expect(NowPlayingRemoteLaunch.requirement(codeDirectoryHash: bad, signer: .adHoc) == nil)
        }
    }

    @Test("Only the release certificate or an ad hoc code directory lets the helper be used")
    func signers() {
        let runtime: UInt32 = 0x10000
        func signer(flags: UInt32, meets: Bool, digest: [UInt8]?) -> NowPlayingRemoteLaunch.Signer? {
            NowPlayingRemoteLaunch.signer(
                codeDirectoryFlags: flags,
                meetsReleaseRequirement: meets,
                leafCertificateSHA256: digest
            )
        }
        #expect(releaseDigest.count == 32)
        #expect(signer(flags: runtime, meets: true, digest: releaseDigest) == .release)
        #expect(signer(flags: runtime | NowPlayingRemoteLaunch.adHocFlag, meets: false, digest: nil) == .adHoc)
        // A release build whose files on disk no longer match never counts as ad hoc.
        #expect(signer(flags: runtime, meets: false, digest: nil) == nil)
        #expect(signer(flags: runtime, meets: false, digest: releaseDigest) == nil)
        // Another certificate.
        #expect(signer(flags: runtime, meets: true, digest: Array(repeating: 0xAB, count: 32)) == nil)
        #expect(signer(flags: runtime, meets: true, digest: nil) == nil)
    }

    @Test("The compiled-in certificate is the one the release workflow signs with")
    func certificateMatchesTheReleaseWorkflow() throws {
        // The Linux script links the tests into a scratch package; the links lead back here.
        var root = URL(filePath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<3 {
            root.deleteLastPathComponent()
        }
        let workflow = try String(contentsOf: root.appending(path: ".github/workflows/release.yml"), encoding: .utf8)
        #expect(workflow.contains("EXPECTED_CERT_SHA256: \(NowPlayingRemoteLaunch.releaseCertificateSHA256)"))
    }

    @Test("Hexadecimal digits are lowercase, two per byte")
    func hex() {
        #expect(NowPlayingRemoteLaunch.hex([0x00, 0x0F, 0xA0, 0xFF]) == "000fa0ff")
        #expect(NowPlayingRemoteLaunch.hex([]).isEmpty)
    }

    // MARK: The helper's lines

    /// 2026-12-04 00:00:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_796_342_400)

    /// Lines in the exact form the helper prints them: keys in its order, numbers as Swift
    /// prints a `Double`, texts escaped as JSON.
    @Test("Every line the helper can print parses as an event, none or a named failure")
    func helperLinesParse() throws {
        let playing = #"{"v":1,"bundle":"com.example.player","playing":true,"title":"A Title","artist":"An Artist","album":"An Album","duration":65.66408163265307,"elapsed":1.5,"rate":1.0,"at":1796341999.003752}"#
        let event = try #require(parsedEvent(playing))
        #expect(event.player == NowPlayingPlayer(bundleIdentifier: "com.example.player"))
        #expect(event.state == .playing)
        #expect(event.track?.title == "A Title")
        #expect(event.track?.album == "An Album")
        #expect(event.track?.duration == 65.66408163265307)

        let paused = #"{"v":1,"bundle":"com.example.player","playing":false,"title":"A Title","elapsed":12.0,"rate":0.0,"at":1796341999.0}"#
        #expect(parsedEvent(paused)?.state == .paused)
        #expect(parsedEvent(paused)?.position == 12)

        let onlyArtist = #"{"v":1,"bundle":"com.example.player","playing":false,"artist":"An Artist"}"#
        #expect(parsedEvent(onlyArtist)?.state == .stopped)

        let bare = #"{"v":1,"bundle":"com.example.player","playing":true}"#
        #expect(parsedEvent(bare)?.state == .playing)
        #expect(parsedEvent(bare)?.track == nil)

        let escaped = #"{"v":1,"bundle":"a_b-c.D9","playing":true,"title":"Quote \" slash \\ line\nend \u0001 tab\t","rate":1e-05,"at":1.7e+20}"#
        #expect(parsedEvent(escaped)?.track?.title == "Quote \" slash \\ line\nend \u{1} tab")

        let longText = String(repeating: "é", count: 500)
        let long = #"{"v":1,"bundle":"a.b","playing":true,"title":"\#(longText)","artist":"\#(longText)","album":"\#(longText)"}"#
        #expect(parsedEvent(long)?.track?.title?.count == 500)

        #expect(NowPlayingRemoteMessage.parse(line: #"{"v":1,"none":true}"#, now: now) == .none)
        for failure in ["framework", "symbol", "timeout", "unavailable"] {
            let line = #"{"v":1,"error":"\#(failure)"}"#
            #expect(
                NowPlayingRemoteMessage.parse(line: line, now: now)
                    == .unavailable(try #require(NowPlayingRemoteMessage.Failure(rawValue: failure)))
            )
        }
    }

    private func parsedEvent(_ line: String) -> NowPlayingEvent? {
        if case .event(let event) = NowPlayingRemoteMessage.parse(line: line, now: now) {
            return event
        }
        return nil
    }
}
