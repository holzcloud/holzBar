//
//  Acknowledgements.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// A project holzBar is based on, follows or links, shown under Settings, About, Acknowledgements.
nonisolated struct Acknowledgement: Identifiable, Hashable, Sendable {
    /// The name of the project.
    let name: String
    /// The project's repository, or a product's website, as an https URL string.
    let repository: String
    /// The version holzBar links, or `nil` for adapted code.
    let version: String?
    /// One sentence on what holzBar uses the project for, in English. It is also the key of its
    /// translations in the string catalog.
    let use: String
    /// The names of the project's licenses.
    let license: String
    /// The base name of the project's license text in `holzBar/Resources/Acknowledgements`
    /// (with the `txt` extension), or `nil` when its license is holzBar's own.
    let licenseFile: String?

    var id: String { repository }

    /// Whether the link leads to a repository; a product without one links to its website.
    var hasRepository: Bool { repository.hasPrefix("https://github.com/") }
}

/// The code holzBar is adapted from, the projects whose ideas it follows and the Swift
/// packages it links (none).
///
/// The lists are pure data so `swift test` can check them against `Package.resolved` and
/// the license files; the app shows them in `AcknowledgementsView`.
nonisolated enum Acknowledgements {
    /// The name of holzBar's own license, which the adapted code shares.
    static let gplLicense = "GNU General Public License v3.0"

    /// The projects holzBar adapts code from, all licensed under the GNU GPL v3.
    static let adaptedCode: [Acknowledgement] = [
        Acknowledgement(
            name: "Ice",
            repository: "https://github.com/jordanbaird/Ice",
            version: nil,
            use: "holzBar is a fork of Ice by Jordan Baird, which is its foundation: design and core features.",
            license: gplLicense,
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Ice #995: RabenkoYevhenii",
            repository: "https://github.com/jordanbaird/Ice/pull/995",
            version: nil,
            use: "holzBar's macOS 27 support is adapted from a pull request to Ice by RabenkoYevhenii and other contributors.",
            license: gplLicense,
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Ice #1021: Abin Madathil",
            repository: "https://github.com/jordanbaird/Ice/pull/1021",
            version: nil,
            use: "The holzBar Shelf takes its color from the display it is on, adapted from a pull request to Ice by Abin Madathil.",
            license: gplLicense,
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Thaw",
            repository: "https://github.com/thaw-app/Thaw",
            version: nil,
            use: "holzBar's macOS 27 approach and many of its fixes and features are based on the work of Thaw by thaw-app, whose maintainers researched the rebuilt menu bar in public. Among those fixes and features are item identity when titles change, the saved order of items inside a section, the recovery of event taps, the backoff of automatic moves, the handling of display changes, the hardening of URL commands and profile import, Shortcuts actions, hotkeys per profile and item, profiles per display or Space, keyboard control of the layout, custom item images and the border and tint styles. The code that once followed Thaw was rewritten in a documented clean-room process.",
            license: gplLicense,
            licenseFile: nil
        ),
    ]

    /// The sentence of every app whose ideas holzBar follows without a clean-room process;
    /// `NOTICE` says which features follow which.
    static let noCodeTaken = "holzBar follows ideas of this app and takes no code from it."

    /// The projects whose ideas holzBar follows; no code is taken from them.
    static let ideas: [Acknowledgement] = [
        Acknowledgement(
            name: "MonitorControl",
            repository: "https://github.com/MonitorControl/MonitorControl",
            version: nil,
            use: "holzBar's control of external displays over DDC/CI on Apple silicon, and its ignoring of reopen requests that do not come from the user, follow the ideas of MonitorControl by its contributors; holzBar's code for them was written in a documented clean-room process.",
            license: "MIT License",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "m1ddc",
            repository: "https://github.com/waydabber/m1ddc",
            version: nil,
            use: "holzBar's DDC/CI on Apple silicon, with the alternative chip address some external display paths answer at, follows the idea of m1ddc by waydabber; holzBar's code for it was written in a documented clean-room process.",
            license: "MIT License",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "mediaremote-adapter",
            repository: "https://github.com/ungive/mediaremote-adapter",
            version: nil,
            use: "holzBar's Read all apps of Now Playing, which reads what is playing through Apple's perl loading a helper library, follows the idea of mediaremote-adapter by Jonas van den Berg; holzBar's code for it was written in a documented clean-room process.",
            license: "BSD 3-Clause License",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Dimble",
            repository: "https://github.com/fif7y/dimble",
            version: nil,
            use: noCodeTaken,
            license: gplLicense,
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Vorssaint",
            repository: "https://github.com/vorssaint/vorssaint-utils",
            version: nil,
            use: noCodeTaken,
            license: "GNU General Public License v3.0 or later",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Fire from Ice",
            repository: "https://github.com/pdurlej/fire-from-ice",
            version: nil,
            use: noCodeTaken,
            license: gplLicense,
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Brow",
            repository: "https://brow-app.com",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "boring.notch",
            repository: "https://github.com/TheBoredTeam/boring.notch",
            version: nil,
            use: noCodeTaken,
            license: gplLicense,
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Atoll",
            repository: "https://github.com/Ebullioscopic/Atoll",
            version: nil,
            use: noCodeTaken,
            license: gplLicense,
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Alcove",
            repository: "https://tryalcove.com",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "MediaMate",
            repository: "https://github.com/Wouter01/MediaMate-Releases",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Seam",
            repository: "https://getseam.app",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Stats",
            repository: "https://github.com/exelban/stats",
            version: nil,
            use: noCodeTaken,
            license: "MIT License",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "iStat Menus",
            repository: "https://bjango.com/mac/istatmenus/",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Bartender",
            repository: "https://www.macbartender.com",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "SaneBar",
            repository: "https://github.com/sane-apps/SaneBar",
            version: nil,
            use: noCodeTaken,
            license: "MIT License",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Glow",
            repository: "https://macglow.app",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Barbee",
            repository: "https://apps.apple.com/app/id1548711022",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Hidden Bar",
            repository: "https://github.com/dwarvesf/hidden",
            version: nil,
            use: noCodeTaken,
            license: "MIT License",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Tuck",
            repository: "https://appsbymo.app/tuck/",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Vanilla",
            repository: "https://matthewpalmer.net/vanilla/",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
        Acknowledgement(
            name: "OverflowBar",
            repository: "https://github.com/EvanProgramming/OverflowBar",
            version: nil,
            use: noCodeTaken,
            license: gplLicense,
            licenseFile: nil
        ),
        Acknowledgement(
            name: "Badgeify",
            repository: "https://badgeify.app",
            version: nil,
            use: noCodeTaken,
            license: "Proprietary",
            licenseFile: nil
        ),
    ]

    /// The Swift packages holzBar links, sorted by name, with the versions in `Package.resolved`.
    ///
    /// Empty: holzBar links no Swift package (its sliders, launch at login and
    /// event lock are its own or the system's). The list stays so a package added later
    /// must be acknowledged here; `swift test` checks it against `Package.resolved`.
    static let packages: [Acknowledgement] = []
}
