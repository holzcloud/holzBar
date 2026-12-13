<!--
SPDX-FileCopyrightText: 2026 holzcloud
SPDX-License-Identifier: GPL-3.0-only
-->

# Build and troubleshooting

## Install, update and switch channel

Two Homebrew channels, stable `holzbar` and beta `holzbar@beta`. Both channels come from the same tap and install the same `holzBar.app`, so they conflict. `brew trust` is needed once per cask, because Homebrew only installs casks from third-party taps that you have trusted. Quit Ice, Thaw, Bartender or Hidden Bar first; your Ice settings are imported on the first launch.

**Apple silicon:** holzBar needs a Mac with Apple silicon. On an Intel Mac, 2.0.0 is the last version: `brew upgrade` stops at the architecture and leaves 2.0.0 installed, and `brew pin --cask holzbar` (or `holzbar@beta`) keeps it from trying. Homebrew cannot install a newer version there, so if you uninstall holzBar, download 2.0.0 from its [release page](https://github.com/holzcloud/holzBar/releases/tag/v2.0.0).

**Update:** `brew update && brew upgrade --cask holzbar` (or `holzbar@beta`). Without `brew update` Homebrew may not have fetched the tap yet.

**Switch channel:** uninstall one cask and install the other; your settings stay.

```sh
brew uninstall --cask holzbar
brew trust --cask holzcloud/holzbar/holzbar@beta
brew install --cask holzcloud/holzbar/holzbar@beta
```

The other way round: `brew uninstall --cask holzbar@beta`, then trust and install `holzcloud/holzbar/holzbar`.

**If macOS says holzBar "can't be opened":** `xattr -dr com.apple.quarantine /Applications/holzBar.app`, then open it again. The release is signed with holzBar's own certificate (SHA-256 `e55f0df15060b8c06c6842ccee85e6bc9f86cbbda3bd408abf991457840b1d95`) rather than a Developer ID.

## Troubleshooting

**"The menu bar hides automatically."** holzBar can only arrange the items, and change the look of the bar, while the menu bar stays visible; Layout and Appearance then show this one sentence with **Open System Settings**. Open **System Settings → Control Center**, set **Automatically hide and show the menu bar** to **Never**, arrange your items in holzBar, then set the option back to what you had.

**New items end up in the always-hidden section.** macOS puts new menu bar items at the far left of the bar, which is where the always-hidden section is. Choose where they go in **Settings → Layout → New items go to**.

**holzBar is stuck on the permissions window.** After replacing the app with a build signed by another key, macOS may no longer accept the old permission. Click **Reset and Grant Again** under the permission in the permissions window (it shows while the permission is missing) and grant the permission once more.

**Layout says "holzBar has not read the menu bar items yet."** Reading them takes a few seconds; after 15 seconds holzBar stops waiting and offers **Read Again**. If that does not help, quit and reopen holzBar.

**A layout change went wrong.** Every change of the layout can be taken back: **Undo** in the notice that shows for five seconds, **Undo** in Layout, or ⌘Z in the Settings window (the last 20 changes, until holzBar quits).

**An item is listed as "Menu Bar Item" (macOS 26).** On macOS 26 every item window belongs to Control Center, so holzBar asks the running apps, off the main thread and with time limits, which item is theirs. An app that does not answer in time is asked again at a later read. Apps signed by Apple are asked first, and the first of them to claim an item gets it. An item that two other apps claim stays "Menu Bar Item", and holzBar never moves it by itself.

## Read a crash report

holzBar ships without its symbol names, so a crash report shows addresses where the names of its functions would be. Every release from 2.0.1 on publishes the debug symbols that turn them back into functions and source lines; earlier releases have none. macOS lists the reports in Console under **Crash Reports** and keeps them in `~/Library/Logs/DiagnosticReports`. The tools below come with Xcode.

1. Take the version from the report, download `holzBar-<version>-dSYMs.zip` from that [release](https://github.com/holzcloud/holzBar/releases), and verify it like the app zip ([what this checks](signing.md#the-build-provenance)):

   ```sh
   gh attestation verify holzBar-<version>-dSYMs.zip -R holzcloud/holzBar \
     --signer-workflow holzcloud/holzBar/.github/workflows/release.yml \
     --source-ref refs/tags/v<version> \
     --deny-self-hosted-runners
   ```

2. Unzip it into a new folder, for example in Downloads, where Spotlight finds it. It holds the folder `holzBar-dSYMs`.
3. Check that the symbols belong to the build that crashed: the UUID that `dwarfdump --uuid holzBar-dSYMs/holzBar.app.dSYM` prints must be the one the report gives for holzBar (under **Binary Images**, or in `usedImages` of the `.ips` file; upper and lower case do not matter).
4. Symbolicate the whole report with one of these:

   ```sh
   xcrun crashlog <report>.ips
   python3 /Applications/Xcode.app/Contents/SharedFrameworks/CoreSymbolicationDT.framework/Resources/CrashSymbolicator.py \
     <report>.ips -d holzBar-dSYMs
   ```

5. Or look up single addresses, with holzBar's load address from **Binary Images**:

   ```sh
   xcrun atos -arch arm64 -o holzBar-dSYMs/holzBar.app.dSYM/Contents/Resources/DWARF/holzBar \
     -l <load address> <address> <address>
   ```

   The `.ips` file stores the load address (`base`) and the offset of each frame (`imageOffset`) as decimal numbers, and `atos` reads hexadecimal ones, so convert them first:

   ```sh
   printf '0x%x' <base>; echo                        # the load address
   printf '0x%x' $((<base> + <imageOffset>)); echo   # the address of a frame
   ```

6. A crash of the Now Playing helper (Read all apps) is a report of the process `perl`. Use the symbols of the holzBar version that was installed, with `holzBar-dSYMs/NowPlayingRemote.framework.dSYM` in step 3 and its file `Contents/Resources/DWARF/NowPlayingRemote` in step 5.

**Read a report before you attach it to a public issue:** it names your Mac, your system and other apps.

## Build from source

holzBar is built for Apple silicon only, so building needs a Mac with Apple silicon too. Use Xcode 27 (macOS 27 SDK), as CI does; holzBar itself runs on macOS 14 or later. Every pull request that changes code launches the built app on macOS 26 and 27 and runs the unit tests there, so a crash at launch fails the build. Older macOS versions (14 and 15) are supported; CI runs macOS 26 and 27. CI builds with Xcode 27.2 for the SDK and the official Swift 6.4 toolchain from [swift.org](https://www.swift.org/install/macos/) as the compiler (both pinned in `.github/actions/select-xcode`).

```sh
git clone https://github.com/holzcloud/holzBar
cd holzBar
Scripts/install.sh            # installs to ~/Applications
```

`Scripts/install.sh` builds with Xcode's own Swift. To build with Swift 6.4 like CI (optional), install `swift-6.4.3-RELEASE-osx.pkg` from swift.org for your user only, then select it with `TOOLCHAINS`:

```sh
installer -pkg swift-6.4.3-RELEASE-osx.pkg -target CurrentUserHomeDirectory
TOOLCHAINS=$(plutil -extract CFBundleIdentifier raw -o - \
  ~/Library/Developer/Toolchains/swift-6.4.3-RELEASE.xctoolchain/Info.plist) Scripts/install.sh
```

`Scripts/install.sh` builds without the `get-task-allow` entitlement Xcode adds for debugging and installs nothing that fails `Scripts/check-signature.sh`, the check CI and the release run too: the app must carry the hardened runtime and no entitlement but `com.apple.security.personal-information.calendars` (Calendar access of the notch hub), and `Contents/MacOS/holzBar` must be its only code besides `Contents/Frameworks/NowPlayingRemote.framework`, the library of the optional Read all apps, which the same Xcode build produces and embeds. holzBar ships no XPC service or helper app; on macOS 26 it looks up each item's app itself.

Before it builds, `Scripts/install.sh` also runs CI's checks of the sources for network code and unlisted private interfaces (`.github/scripts/privacy-check.py`), and after the signature check it runs `Scripts/check-shipped-form.sh`: the app and the library are built for Apple silicon only, the app is stripped, its string tables are UTF-8 and the library carries no headers. CI also checks that Apple's `perl` still loads the library.

If Read all apps in the Now Playing module says "Read all apps is not available on this Mac", macOS may have changed the private interface it uses; the Music and Spotify sources keep working.

Two hidden defaults show how holzBar recovers before macOS 27: `DebugDropsBarrierExitEvent` loses the whole round trip of every item move and click, so no event reaches the item and holzBar gives up after about two seconds; `DebugHangsItemImageCapture` makes every item image capture hang, so each is given up after two seconds and capture stops after three until holzBar is relaunched. Turn one on with `defaults write com.holzcloud.holzBar <name> -bool true` and off with `defaults delete com.holzcloud.holzBar <name>`.
