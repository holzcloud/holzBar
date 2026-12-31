<!--
SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
SPDX-FileCopyrightText: 2026 holzcloud
SPDX-License-Identifier: GPL-3.0-only
-->

<div align="center">

<img src="Resources/Logo/banner.png" alt="holzBar, the open source menu bar manager for macOS" width="100%">

<br>

[![Homebrew](https://img.shields.io/badge/brew-holzbar-D58C4A?style=for-the-badge&logo=homebrew&logoColor=white)](#install)
[![macOS](https://img.shields.io/badge/macOS-26%20%C2%B7%2027-111827?style=for-the-badge&logo=apple&logoColor=white)](docs/macos27.md)
[![Privacy](https://img.shields.io/badge/privacy-no%20network%20connections-0E7C66?style=for-the-badge)](docs/privacy-and-permissions.md)
[![SLSA 3](https://slsa.dev/images/gh-badge-level3.svg)](docs/signing.md)
[![License](https://img.shields.io/github/license/holzcloud/holzBar?style=for-the-badge&color=4B5563)](LICENSE)

**holzBar** is a free, open source menu bar manager for macOS. It hides the icons you don't need,<br>
shows them again when you do, and works with the notch on macOS 26 and 27.<br>
An alternative to Bartender and Hidden Bar.

**A new start:** holzBar's history begins with version 2.0.0. The code was reviewed in full, parts were rewritten in a documented clean-room process, and every file now names its copyright and license.

[Website](https://holzcloud.ch/holzbar) · [Install](#install) · [Features](docs/features.md) · [Privacy](docs/privacy-and-permissions.md) · [Discussions](https://github.com/holzcloud/holzBar/discussions) · [Credits](#credits)

</div>

---

> [!IMPORTANT]
> ### holzBar is a fork of [Ice](https://github.com/jordanbaird/Ice) by [Jordan Baird](https://github.com/jordanbaird)
> Ice is one of the best menu bar managers ever made for the Mac, and it is holzBar's foundation: the design and the core features are Jordan's.
> holzBar keeps it going on macOS 27 while upstream development is slow. **If you enjoy holzBar, please star
> [Ice](https://github.com/jordanbaird/Ice) and consider [sponsoring Jordan](https://github.com/sponsors/jordanbaird).**
> holzBar is independent and not affiliated with or endorsed by the Ice project.

<p align="center"><img src="Resources/Screenshots/shelf.png" alt="The macOS menu bar with the holzBar Shelf open below it, showing the hidden menu bar icons" width="560"></p>

## Why holzBar

- **Works on macOS 26 and 27.** A dedicated backend for the redesigned macOS 27 menu bar. Every pull request that changes code launches the app on both and runs the unit tests there. It needs macOS 14 or later and a Mac with Apple silicon; CI runs macOS 26 and 27.
- **Never online.** No update checks, telemetry or analytics, and a CI check proves the app contains no network code.
- **No dependencies, modern Swift.** Swift 6 language mode, built with Swift 6.4 and Xcode 27, no third-party packages.
- **Least privilege.** The first launch asks only for Accessibility (System & App Protection Override from macOS 27.3); Screen Recording is optional, for pictures of your items; Location Services only when you add a Wi-Fi-name condition to a rule, Bluetooth only when you add a Bluetooth condition or switch on the Accessory alerts module. Calendar access only when you switch on the Calendar module of the notch hub, and access to your Downloads folder only when you switch on its downloads source in the Live activities module (the camera and microphone source needs no permission). Notifications only when you switch on system notifications for System alerts. Dock badges and the volume and brightness keys of Indicators use the Accessibility access holzBar already has. No XPC service or helper app, only one signed library for the optional Read all apps of Now Playing, used only while the hub is open and that switch is on; one entitlement, `com.apple.security.personal-information.calendars`, which only lets macOS ask you for Calendar access, and no `get-task-allow`.
- **Verifiable releases.** Signed with holzBar's own certificate, with GitHub build provenance and SLSA Build Level 3 provenance.
- **Much more.** A notch hub with nine optional modules, a system monitor with readouts and alerts, Dock badges, an import from Thaw and Hidden Bar, rules, scripts and widgets, profiles, folders, spacers, Shortcuts actions, URL commands, a command palette and moods, a black menu bar, a camera and microphone dot on macOS 27, a search over every setting, and Undo after every layout change. Available in 20 languages: English and nineteen translations, all machine-made and not yet checked by a native speaker ([how they are made and reviewed](docs/translations.md)).

<table>
<tr>
<td width="50%" valign="top"><b>Showing &amp; Hiding</b>: click, hover, scroll, rehide<br><img src="Resources/Screenshots/settings-showing-hiding.png" alt="holzBar settings, Showing & Hiding pane: show on click, hover or scroll, open hidden items in the menu bar, automatic rehide with the Smart strategy, a choice per display, Touch ID and the animation styles"></td>
<td width="50%" valign="top"><b>Appearance</b>: moods, tint, border, shapes, a black bar<br><img src="Resources/Screenshots/settings-appearance.png" alt="holzBar settings, Appearance pane: moods, the menu bar shape, light and dark, tint, shadow and border"></td>
</tr>
<tr>
<td width="50%" valign="top"><b>Notch hub</b>: one black shape that grows out of the notch<br><img src="Resources/Screenshots/hub-display.png" alt="The Display controls module in the notch hub: the volume of the Mac's speakers, the brightness of the built-in display and an external monitor that can be controlled once External monitors is on in Settings, with the round module buttons below"></td>
<td width="50%" valign="top"><b>Modules</b>: every module with its own switch<br><img src="Resources/Screenshots/settings-modules.png" alt="holzBar settings, Modules pane: Widgets, Drag in the Menu Bar, Apple Items, Dock badges, then the Notch hub and its modules, each with its own switch"></td>
</tr>
</table>

More screenshots in the [gallery](docs/features.md#gallery).

## Install

Two Homebrew channels from the same tap. **Stable** (`holzbar`) is the newest plain release. **Beta** (`holzbar@beta`) is the newest alpha, beta or plain release, whichever is newest:

```sh
brew tap holzcloud/holzbar https://github.com/holzcloud/holzBar
brew trust --cask holzcloud/holzbar/holzbar
brew install --cask holzcloud/holzbar/holzbar
```

holzBar needs a Mac with Apple silicon. On an Intel Mac, 2.0.0 is the last version; [what that means for Homebrew](docs/build-and-troubleshooting.md#install-update-and-switch-channel).

Quit Ice, Thaw, Bartender or Hidden Bar first; your Ice settings are imported on the first launch, and those of Thaw or Hidden Bar through Settings → Advanced. Update with `brew update && brew upgrade --cask holzbar`.

If macOS says holzBar "can't be opened", run `xattr -dr com.apple.quarantine /Applications/holzBar.app` and open it again. The release certificate has the SHA-256 `e55f0df15060b8c06c6842ccee85e6bc9f86cbbda3bd408abf991457840b1d95`; how to verify a download is in [docs/signing.md](docs/signing.md#for-users-verify-a-download). Switching channels and building from source are in [Build and troubleshooting](docs/build-and-troubleshooting.md).

> [!WARNING]
> **macOS 27:** while holzBar hides menu bar items, Control Centre does not draw its camera, microphone and screen recording indicator. holzBar cannot prevent this, so it puts a dot on its own icon while the microphone (orange) or camera (green) is in use. [Details](docs/macos27.md#camera-and-microphone-indicator)

## More

[Features and gallery](docs/features.md) · [macOS 27 notes](docs/macos27.md) · [Privacy and permissions](docs/privacy-and-permissions.md) · [Troubleshooting](docs/build-and-troubleshooting.md) · [Contributing](CONTRIBUTING.md)

## Credits

- [**Ice**](https://github.com/jordanbaird/Ice) by [Jordan Baird](https://github.com/jordanbaird): the app holzBar is built on, the foundation of its design and core features. Thank you, Jordan! If you like it, [sponsor Jordan](https://github.com/sponsors/jordanbaird) or [buy him a coffee](https://www.buymeacoffee.com/jordanbaird).
- [**RabenkoYevhenii**](https://github.com/RabenkoYevhenii): the macOS 27 backend, with the other contributors of [jordanbaird/Ice#995](https://github.com/jordanbaird/Ice/pull/995). Later previews of that branch were a reference for fixes on macOS 27.
- [**Abin Madathil**](https://github.com/AbinMadathil07): the holzBar Shelf taking its colour from the display it is on, adapted from [jordanbaird/Ice#1021](https://github.com/jordanbaird/Ice/pull/1021).
- [**Thaw**](https://github.com/thaw-app/Thaw) by [thaw-app](https://github.com/thaw-app): holzBar's macOS 27 approach is based on Thaw's work; its maintainers worked out in public, during the macOS 27 betas, how the rebuilt menu bar can be managed ([thaw-app/Thaw#687](https://github.com/thaw-app/Thaw/issues/687)). Many fixes and features are also based on Thaw's work, among them item identity when titles change, the saved order of items inside a section, the recovery of event taps, the backoff of automatic moves, the handling of display changes, the hardening of URL commands and profile import, Shortcuts actions, hotkeys per profile and item, profiles per display or Space, keyboard control of the layout, custom item images and the border and tint styles; the code that once followed Thaw was rewritten in a documented clean-room process.
- [**MonitorControl**](https://github.com/MonitorControl/MonitorControl) by its contributors, among them [JoniVR](https://github.com/JoniVR), [theOneyouseek](https://github.com/theOneyouseek) and [waydabber](https://github.com/waydabber) (MIT License): holzBar's control of external displays over DDC/CI on Apple silicon, and its ignoring of reopen requests that do not come from the user, follow MonitorControl's ideas; holzBar's code for them was written in a documented clean-room process.
- [**m1ddc**](https://github.com/waydabber/m1ddc) by [waydabber](https://github.com/waydabber) (MIT License): holzBar's DDC/CI on Apple silicon, with the alternative chip address some external display paths answer at, follows m1ddc's idea; holzBar's code for it was written in a documented clean-room process.
- [**mediaremote-adapter**](https://github.com/ungive/mediaremote-adapter) by [Jonas van den Berg](https://github.com/ungive) (BSD 3-Clause License): the Read all apps of Now Playing, which reads what is playing through Apple's perl loading a helper library, follows mediaremote-adapter's idea; holzBar's code for it was written in a documented clean-room process.
- **Ideas from other apps:** holzBar also follows ideas of [Dimble](https://github.com/fif7y/dimble), [Vorssaint](https://github.com/vorssaint/vorssaint-utils), [Brow](https://brow-app.com), [boring.notch](https://github.com/TheBoredTeam/boring.notch), [Atoll](https://github.com/Ebullioscopic/Atoll), [Alcove](https://tryalcove.com), [MediaMate](https://github.com/Wouter01/MediaMate-Releases), [Seam](https://getseam.app), [Stats](https://github.com/exelban/stats), [iStat Menus](https://bjango.com/mac/istatmenus/), [Bartender](https://www.macbartender.com), [SaneBar](https://github.com/sane-apps/SaneBar), [Glow](https://macglow.app), [Barbee](https://apps.apple.com/app/id1548711022), [Hidden Bar](https://github.com/dwarvesf/hidden), [Tuck](https://appsbymo.app/tuck/), [Vanilla](https://matthewpalmer.net/vanilla/), [OverflowBar](https://github.com/EvanProgramming/OverflowBar) and [Badgeify](https://badgeify.app), and takes no code from them. [NOTICE](NOTICE) says which features follow which.

holzBar links no third-party package. The adapted projects, the projects whose ideas it follows and their licenses are listed in the app under **Settings → About → Acknowledgements**.

## License

holzBar is available under the [GPL-3.0 license](LICENSE) (version 3 only), like Ice. The names holzBar and holzcloud, the logos and icons, the banner and the screenshots are not part of that license; see [TRADEMARKS.md](TRADEMARKS.md). Every file names its copyright holders and license ([REUSE](https://reuse.software)). See [NOTICE](NOTICE) for attribution and a summary of the changes made in this fork. Like holzBar? [Sponsor holzcloud](https://github.com/sponsors/holzcloud).
