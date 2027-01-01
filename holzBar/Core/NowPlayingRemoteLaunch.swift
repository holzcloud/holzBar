//
//  NowPlayingRemoteLaunch.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The launch protocol of Read all apps of the Now Playing module: everything the bridge needs
/// to start Apple's script interpreter with holzBar's helper library, and nothing else.
///
/// The interpreter gets a fixed program, the helper's path and the name of one entry point of
/// the helper, a fixed environment of two variables, and nothing from holzBar's own
/// environment. The program loads no module and reads no file from the interpreter's library
/// path: it boots the interpreter's built-in dynamic loader itself, loads the helper, finds the
/// entry point and calls it. The bridge starts the process; this type only describes it.
nonisolated enum NowPlayingRemoteLaunch {
    /// An entry point of the helper library. The raw value is the exported C symbol.
    enum EntryPoint: String, CaseIterable, Sendable {
        /// Prints the playback state at once and again after every change, until the app ends.
        case stream = "holzbar_now_playing_stream"
    }

    /// The longest output line the bridge accepts, in bytes: the parser's limit.
    static let maxLineBytes = NowPlayingRemoteMessage.maxLineBytes

    /// The signing identifier of the helper library.
    static let helperIdentifier = "com.holzcloud.holzBar.NowPlayingRemote"
    /// The name of the helper's framework folder in the app's Frameworks folder.
    static let frameworkName = "NowPlayingRemote.framework"
    /// The name of the helper's executable inside its framework.
    static let executableName = "NowPlayingRemote"

    /// The whole environment of the interpreter: the system tool folders and the plain C locale.
    static let environment: [String: String] = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "LC_ALL": "C",
    ]

    /// Exit status of the program when the helper library cannot be loaded.
    static let libraryMissingStatus: Int32 = 3
    /// Exit status of the program when the entry point is missing from the library.
    static let symbolMissingStatus: Int32 = 4
    /// Exit status of the program when it was not given exactly a path and a symbol name.
    static let usageStatus: Int32 = 2

    /// The program the interpreter runs. It boots the dynamic loader that is compiled into the
    /// interpreter (so no module file is read), takes the library path and the symbol name from
    /// its two arguments, loads the library, finds the symbol, installs it as a subroutine and
    /// calls it. A missing library ends it with status 3, a missing symbol with status 4.
    static let program = [
        "DynaLoader::boot_DynaLoader('DynaLoader');",
        "@ARGV == 2 or exit \(usageStatus);",
        "my ($path, $name) = @ARGV;",
        "my $library = DynaLoader::dl_load_file($path, 0) or exit \(libraryMissingStatus);",
        "my $symbol = DynaLoader::dl_find_symbol($library, $name) or exit \(symbolMissingStatus);",
        "DynaLoader::dl_install_xsub('main::helper', $symbol)->();",
        "exit 0;",
    ].joined(separator: "\n")

    /// The interpreter's switches before the program: `-f` skips the site customisation file,
    /// `-e` takes the program from the next argument.
    static let switches = ["-f", "-e"]

    /// The arguments of the interpreter for one run, or `nil` when the helper path is not
    /// acceptable (see ``acceptedHelperPath(_:bundlePath:)``).
    ///
    /// - Parameters:
    ///   - helperPath: The helper's executable, every symbolic link resolved.
    ///   - bundlePath: The app bundle, resolved the same way.
    ///   - entryPoint: What the helper does.
    static func arguments(helperPath: String, bundlePath: String, entryPoint: EntryPoint) -> [String]? {
        guard let path = acceptedHelperPath(helperPath, bundlePath: bundlePath) else {
            return nil
        }
        return switches + [program, "--", path, entryPoint.rawValue]
    }

    /// The helper path in a clean form, when it may be given to the interpreter: both paths are
    /// absolute and free of control characters, the bundle is not the root, the helper lies
    /// strictly inside the bundle once `.` and `..` are resolved as text, and its last
    /// component is ``executableName``. `nil` otherwise.
    static func acceptedHelperPath(_ helperPath: String, bundlePath: String) -> String? {
        guard let helper = components(of: helperPath),
              let bundle = components(of: bundlePath),
              !bundle.isEmpty,
              helper.count > bundle.count,
              Array(helper.prefix(bundle.count)) == bundle,
              helper.last == executableName else {
            return nil
        }
        return "/" + helper.joined(separator: "/")
    }

    /// The components of an absolute path with `.`, `..` and empty parts resolved, or `nil`
    /// when the path is relative, contains a control character or climbs above the root.
    private static func components(of path: String) -> [String]? {
        guard path.hasPrefix("/"), !path.unicodeScalars.contains(where: isControl) else {
            return nil
        }
        var result: [String] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".":
                continue
            case "..":
                guard !result.isEmpty else {
                    return nil
                }
                result.removeLast()
            default:
                result.append(String(part))
            }
        }
        return result
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
    }

    // MARK: Code requirements

    /// The length of a code directory hash, in bytes.
    static let digestLength = 20

    /// holzBar's signing identifier.
    static let appIdentifier = "com.holzcloud.holzBar"

    /// The SHA-256 of holzBar's release certificate, the one `release.yml` signs with and
    /// `docs/signing.md` names. It is compiled in: which certificate signed the files on disk
    /// says nothing about which one should have.
    static let releaseCertificateSHA256 = "e55f0df15060b8c06c6842ccee85e6bc9f86cbbda3bd408abf991457840b1d95"

    /// The SHA-1 of the same certificate, by which a code requirement names a certificate.
    static let releaseCertificateSHA1 = "c06b72cc76bcfc1c57a00ba5c6bcd59e2a4e7e7e"

    /// The flag of a code directory that was signed without a certificate
    /// (`kSecCodeSignatureAdhoc`).
    static let adHocFlag: UInt32 = 0x2

    /// How the running app is signed, which decides what the helper has to prove.
    enum Signer: Equatable, Sendable {
        /// With holzBar's release certificate.
        case release
        /// Without a certificate: a build from source.
        case adHoc
    }

    /// How the running app is signed, or `nil` when it is signed in no way that lets the
    /// helper be trusted.
    ///
    /// Only a code directory that says so counts as ad hoc. The flag is part of what the
    /// running process's code hash covers, so a release build cannot be made to look ad hoc by
    /// changing files on disk; a build signed with any other certificate is refused.
    ///
    /// - Parameters:
    ///   - codeDirectoryFlags: The flags of the running app's code directory.
    ///   - meetsReleaseRequirement: Whether the running process meets
    ///     ``releaseRequirement(identifier:)`` for holzBar.
    ///   - leafCertificateSHA256: The SHA-256 of the certificate that signs the app.
    static func signer(
        codeDirectoryFlags: UInt32,
        meetsReleaseRequirement: Bool,
        leafCertificateSHA256: [UInt8]?
    ) -> Signer? {
        guard codeDirectoryFlags & adHocFlag == 0 else {
            return .adHoc
        }
        guard meetsReleaseRequirement, leafCertificateSHA256.map(hex) == releaseCertificateSHA256 else {
            return nil
        }
        return .release
    }

    /// The code requirement of code with the given identifier that holzBar's release
    /// certificate signed.
    static func releaseRequirement(identifier: String) -> String {
        "identifier \"\(identifier)\" and certificate leaf = H\"\(releaseCertificateSHA1)\""
    }

    /// The code requirement the helper must meet before every start: its identifier, the code
    /// directory hash pinned at the start of the session and, in a release, holzBar's release
    /// certificate. `nil` when the hash has the wrong length.
    ///
    /// - Parameters:
    ///   - codeDirectoryHash: The helper's code directory hash.
    ///   - signer: How the running app is signed.
    static func requirement(codeDirectoryHash: [UInt8], signer: Signer) -> String? {
        guard codeDirectoryHash.count == digestLength else {
            return nil
        }
        let pin = "cdhash H\"\(hex(codeDirectoryHash))\""
        switch signer {
        case .release: return "\(releaseRequirement(identifier: helperIdentifier)) and \(pin)"
        case .adHoc: return "identifier \"\(helperIdentifier)\" and \(pin)"
        }
    }

    /// Lowercase hexadecimal digits of `bytes`, two per byte.
    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        var text = ""
        text.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0x0F)])
        }
        return text
    }
}
