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

    // MARK: Code requirement

    /// The length of a code directory hash and of a certificate's SHA-1 digest, in bytes.
    static let digestLength = 20

    /// The code requirement the helper must meet before every start: its identifier, the code
    /// directory hash pinned at the start of the session and, when holzBar is signed with a
    /// certificate, the same leaf certificate. `nil` when a digest has the wrong length.
    ///
    /// - Parameters:
    ///   - codeDirectoryHash: The helper's code directory hash.
    ///   - leafCertificateDigest: The SHA-1 of the leaf certificate that signs the running app,
    ///     or `nil` when it is signed without one (ad hoc).
    static func requirement(codeDirectoryHash: [UInt8], leafCertificateDigest: [UInt8]?) -> String? {
        guard codeDirectoryHash.count == digestLength else {
            return nil
        }
        var text = "identifier \"\(helperIdentifier)\" and cdhash H\"\(hex(codeDirectoryHash))\""
        if let leafCertificateDigest {
            guard leafCertificateDigest.count == digestLength else {
                return nil
            }
            text += " and certificate leaf = H\"\(hex(leafCertificateDigest))\""
        }
        return text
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
