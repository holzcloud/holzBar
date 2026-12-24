// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("Acknowledgements")
struct AcknowledgementsTests {
    private struct Resolved: Decodable {
        struct Pin: Decodable {
            struct State: Decodable {
                let version: String?
            }

            let location: String
            let state: State
        }

        let pins: [Pin]
    }

    /// The root of the repository, three levels above this file.
    private static let repositoryRoot = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static let packageResolvedURL = repositoryRoot
        .appending(path: "holzBar.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")

    private static let licenseDirectory = repositoryRoot
        .appending(path: "holzBar/Resources/Acknowledgements")

    /// A repository URL, lowercased and without a trailing ".git" or "/".
    private static func normalized(_ location: String) -> String {
        var location = location.lowercased()
        while location.hasSuffix("/") {
            location.removeLast()
        }
        if location.hasSuffix(".git") {
            location.removeLast(4)
        }
        while location.hasSuffix("/") {
            location.removeLast()
        }
        return location
    }

    /// The pins of `Package.resolved`; none when the file is missing (no package is linked).
    private static func resolvedPins() throws -> [Resolved.Pin] {
        guard FileManager.default.fileExists(atPath: packageResolvedURL.path(percentEncoded: false)) else {
            return []
        }
        let data = try Data(contentsOf: packageResolvedURL)
        return try JSONDecoder().decode(Resolved.self, from: data).pins
    }

    @Test("The acknowledgements list exactly the resolved packages")
    func listsExactlyTheResolvedPackages() throws {
        let pins = try Self.resolvedPins()

        let pinVersions = Dictionary(
            pins.map { (Self.normalized($0.location), $0.state.version) },
            uniquingKeysWith: { first, _ in first }
        )
        let packageVersions = Dictionary(
            Acknowledgements.packages.map { (Self.normalized($0.repository), $0.version) },
            uniquingKeysWith: { first, _ in first }
        )

        #expect(Set(packageVersions.keys) == Set(pinVersions.keys))
        #expect(Acknowledgements.packages.count == pins.count)
        for (repository, version) in packageVersions {
            #expect(version != nil, "\(repository) has no version")
            #expect(version == pinVersions[repository] ?? nil, "\(repository) differs from Package.resolved")
        }
    }

    @Test("Every package has its license text")
    func everyPackageHasItsLicenseText() throws {
        for package in Acknowledgements.packages {
            let file = try #require(package.licenseFile, "\(package.name) has no license file")
            let url = Self.licenseDirectory.appending(path: file).appendingPathExtension("txt")
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(!text.isEmpty, "\(file).txt is empty")
            #expect(text.contains("Copyright"), "\(file).txt has no copyright notice")
        }
    }

    @Test("Every license file belongs to a package")
    func everyLicenseFileBelongsToAPackage() throws {
        // A missing license folder means there are no license files.
        let files: [String]
        if FileManager.default.fileExists(atPath: Self.licenseDirectory.path(percentEncoded: false)) {
            files = try FileManager.default.contentsOfDirectory(atPath: Self.licenseDirectory.path(percentEncoded: false))
                .filter { $0.hasSuffix(".txt") }
        } else {
            files = []
        }
        let expected = Acknowledgements.packages.compactMap(\.licenseFile).map { "\($0).txt" }
        #expect(Set(files) == Set(expected))
        #expect(files.count == expected.count)
    }

    private struct Catalog: Decodable {
        struct Entry: Decodable {}

        let strings: [String: Entry]
    }

    @Test("Every use sentence is in the string catalog")
    func everyUseSentenceIsTranslatable() throws {
        let url = Self.repositoryRoot.appending(path: "holzBar/Resources/Localizable.xcstrings")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        for acknowledgement in Acknowledgements.adaptedCode + Acknowledgements.ideas + Acknowledgements.packages {
            #expect(catalog.strings[acknowledgement.use] != nil, "\(acknowledgement.name) has an untranslated sentence")
        }
    }

    @Test("Sparkle is not acknowledged")
    func sparkleIsNotAcknowledged() {
        for acknowledgement in Acknowledgements.adaptedCode + Acknowledgements.ideas + Acknowledgements.packages {
            let fields = [acknowledgement.name, acknowledgement.repository, acknowledgement.licenseFile ?? ""]
            for field in fields {
                #expect(!field.lowercased().contains("sparkle"), "\(acknowledgement.name) mentions Sparkle")
            }
        }
    }

    @Test("The adapted code is credited")
    func adaptedCodeIsCredited() {
        let adapted = Acknowledgements.adaptedCode
        #expect(adapted.map(\.name) == ["Ice", "Ice #995: RabenkoYevhenii", "Ice #1021: Abin Madathil", "Thaw"])
        #expect(adapted.map(\.repository) == [
            "https://github.com/jordanbaird/Ice",
            "https://github.com/jordanbaird/Ice/pull/995",
            "https://github.com/jordanbaird/Ice/pull/1021",
            "https://github.com/thaw-app/Thaw",
        ])
        for acknowledgement in adapted {
            #expect(acknowledgement.license == "GNU General Public License v3.0")
            #expect(acknowledgement.version == nil)
            #expect(acknowledgement.licenseFile == nil)
        }
    }

    @Test("The projects whose ideas holzBar follows are credited")
    func ideasAreCredited() {
        let ideas = Acknowledgements.ideas
        #expect(ideas.map(\.name) == [
            "MonitorControl",
            "m1ddc",
            "mediaremote-adapter",
            "Dimble",
            "Vorssaint",
            "Fire from Ice",
            "Brow",
            "boring.notch",
            "Atoll",
            "Alcove",
            "MediaMate",
            "Seam",
            "Stats",
            "iStat Menus",
            "Bartender",
            "SaneBar",
            "Glow",
            "Barbee",
            "Hidden Bar",
            "Tuck",
            "Vanilla",
            "OverflowBar",
            "Badgeify",
        ])
        #expect(ideas.map(\.repository) == [
            "https://github.com/MonitorControl/MonitorControl",
            "https://github.com/waydabber/m1ddc",
            "https://github.com/ungive/mediaremote-adapter",
            "https://github.com/fif7y/dimble",
            "https://github.com/vorssaint/vorssaint-utils",
            "https://github.com/pdurlej/fire-from-ice",
            "https://brow-app.com",
            "https://github.com/TheBoredTeam/boring.notch",
            "https://github.com/Ebullioscopic/Atoll",
            "https://tryalcove.com",
            "https://github.com/Wouter01/MediaMate-Releases",
            "https://getseam.app",
            "https://github.com/exelban/stats",
            "https://bjango.com/mac/istatmenus/",
            "https://www.macbartender.com",
            "https://github.com/sane-apps/SaneBar",
            "https://macglow.app",
            "https://apps.apple.com/app/id1548711022",
            "https://github.com/dwarvesf/hidden",
            "https://appsbymo.app/tuck/",
            "https://matthewpalmer.net/vanilla/",
            "https://github.com/EvanProgramming/OverflowBar",
            "https://badgeify.app",
        ])
        #expect(ideas.map(\.license) == [
            "MIT License",
            "MIT License",
            "BSD 3-Clause License",
            "GNU General Public License v3.0",
            "GNU General Public License v3.0 or later",
            "GNU General Public License v3.0",
            "Proprietary",
            "GNU General Public License v3.0",
            "GNU General Public License v3.0",
            "Proprietary",
            "Proprietary",
            "Proprietary",
            "MIT License",
            "Proprietary",
            "Proprietary",
            "MIT License",
            "Proprietary",
            "Proprietary",
            "MIT License",
            "Proprietary",
            "Proprietary",
            "GNU General Public License v3.0",
            "Proprietary",
        ])
        for acknowledgement in ideas {
            #expect(acknowledgement.version == nil)
            #expect(acknowledgement.licenseFile == nil)
        }
        // Only these three were written clean-room; the others claim no more than that no code is taken.
        for acknowledgement in ideas.prefix(3) {
            #expect(acknowledgement.use.hasSuffix("in a documented clean-room process."))
        }
        for acknowledgement in ideas.dropFirst(3) {
            #expect(acknowledgement.use == Acknowledgements.noCodeTaken)
        }
    }
}
