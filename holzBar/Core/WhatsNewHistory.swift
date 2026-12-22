//
//  WhatsNewHistory.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

// The release script reads this file line by line, so each release starts with its version on
// the first line of the call; that layout is not what these two rules want.
// swiftlint:disable multiline_arguments_brackets vertical_parameter_alignment_on_call

/// The release history the What's New window shows.
///
/// This file is the single source of the What's New texts. It is written by hand from
/// `docs/release-notes/vX.md`, newest first, with one entry per stable-numbered version (a
/// beta shares the entry of its stable version). Adding a release means adding its entry here
/// and its texts to the String Catalog through `python3 .github/scripts/translations.py
/// add-strings`; every title, sentence and fix is an English catalog key.
///
/// Keep the format a script can read: one `WhatsNewRelease` call per release, written with
/// `version:` and the version string on its first line, items as `WhatsNewItem` calls with
/// `symbol:`, `title:` and `detail:`, fixes as `WhatsNewFix` calls with `text:`, plain
/// one-line string literals, no interpolation and no escaped quotes.
nonisolated enum WhatsNewHistory {
    /// The releases, newest first.
    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(version: "2.1.0",
            new: [
                WhatsNewItem(
                    symbol: "rectangle.topthird.inset.filled",
                    title: "Hub only",
                    detail: "Turn the menu bar management off to use holzBar as the hub alone; your layout is kept."
                ),
                WhatsNewItem(
                    symbol: "arrow.up.arrow.down",
                    title: "Saved order",
                    detail: "On macOS 27, holzBar can put items back in their saved order."
                ),
                WhatsNewItem(
                    symbol: "macbook",
                    title: "Hub below the notch",
                    detail: "The hub can hang below the notch, or sit centred under the menu bar on a Mac without one."
                ),
                WhatsNewItem(
                    symbol: "wifi",
                    title: "Input and network",
                    detail: "System readouts show the sound input and the kind of network; an optional scan lists Wi-Fi networks nearby."
                ),
                WhatsNewItem(
                    symbol: "terminal",
                    title: "Scripts and assistants",
                    detail: "Shortcuts and AppleScript read holzBar's status; an optional local connection lets an AI assistant read it and show or hide sections."
                ),
            ],
            improved: [
                WhatsNewItem(
                    symbol: "tray.and.arrow.down",
                    title: "Drop on the Shelf",
                    detail: "Drop an item on the open holzBar Shelf to put it in the section it shows; items macOS keeps in place are marked as held."
                ),
            ],
            fixed: [
                WhatsNewFix(text: "A settings file with more layout profiles than holzBar takes is refused with a message."),
            ]
        ),
        WhatsNewRelease(version: "2.0.1",
            new: [],
            improved: [
                WhatsNewItem(
                    symbol: "leaf",
                    title: "Less work when idle",
                    detail: "holzBar reads the menu bar less often, watches drags and scrolling only where they matter and takes no wallpaper pictures while the Mac is not in use."
                ),
                WhatsNewItem(
                    symbol: "bolt",
                    title: "Faster panels",
                    detail: "The holzBar Shelf, search, group panels and Layout open with the pictures holzBar already has, and the Notch hub no longer waits for volume, brightness or devices."
                ),
                WhatsNewItem(
                    symbol: "timer",
                    title: "Faster launch",
                    detail: "The Notch hub, alerts and automation start before the first menu bar read, and on macOS 15 and later windows are built only when you open them."
                ),
                WhatsNewItem(
                    symbol: "memorychip",
                    title: "Less memory",
                    detail: "holzBar keeps the wallpaper and a custom icon no larger than needed, and releases closed panels and pictures it no longer uses."
                ),
                WhatsNewItem(
                    symbol: "shippingbox",
                    title: "Smaller app",
                    detail: "holzBar takes about a quarter of the space of 2.0.0, and its download is about a third as large."
                ),
                WhatsNewItem(
                    symbol: "cpu",
                    title: "Apple silicon",
                    detail: "holzBar needs a Mac with Apple silicon; Intel Macs keep 2.0.0."
                ),
                WhatsNewItem(
                    symbol: "doc.text.magnifyingglass",
                    title: "Crash reports",
                    detail: "Every release now publishes its debug symbols, so a crash report can be read; the documentation explains how under Read a crash report."
                ),
            ],
            fixed: [
                WhatsNewFix(text: "In the Notch hub, a timer preset such as 25 min no longer breaks onto two lines."),
            ]
        ),
        WhatsNewRelease(version: "2.0.0",
            new: [
                WhatsNewItem(
                    symbol: "gauge.with.dots.needle.67percent",
                    title: "System readouts",
                    detail: "Tiles for the CPU, memory, network, disk and battery, and for the GPU behind its own switch, with two-minute curves in the Notch hub."
                ),
                WhatsNewItem(
                    symbol: "network",
                    title: "Readout widgets",
                    detail: "Network Speed, Disk Activity, GPU Load and Thermal State widgets, and new formats for the CPU, memory and battery widgets."
                ),
                WhatsNewItem(
                    symbol: "exclamationmark.triangle",
                    title: "System alerts",
                    detail: "The notch warns when the CPU, memory pressure, thermal state, free disk space or the Mac's battery crosses a limit you set, with optional system notifications."
                ),
                WhatsNewItem(
                    symbol: "airpods",
                    title: "Devices",
                    detail: "Accessory alerts lists your devices with their battery levels, and the Lowest Device Battery widget shows the lowest one."
                ),
                WhatsNewItem(
                    symbol: "dial.medium",
                    title: "Indicators",
                    detail: "The closed notch flashes the input source and the volume or brightness, and can replace macOS's own display."
                ),
                WhatsNewItem(
                    symbol: "app.badge",
                    title: "Dock badges",
                    detail: "The unread counts of apps in your Dock as menu bar items, with groups."
                ),
                WhatsNewItem(
                    symbol: "arrow.down.circle",
                    title: "Import from Thaw and Hidden Bar",
                    detail: "Bring over their settings with a preview, a backup and Undo."
                ),
                WhatsNewItem(
                    symbol: "menubar.rectangle",
                    title: "Making room on macOS 27",
                    detail: "A notice when macOS folds menu bar icons away or they do not fit beside the notch, with Move to Hidden as one Undo step, or Automatic."
                ),
                WhatsNewItem(
                    symbol: "app.dashed",
                    title: "Ask where a new app goes",
                    detail: "An optional question for each new menu bar app."
                ),
                WhatsNewItem(
                    symbol: "eye.slash",
                    title: "Not shown by macOS",
                    detail: "On macOS 27, Layout lists the apps macOS does not show, each with a link to the fix."
                ),
                WhatsNewItem(
                    symbol: "circle.lefthalf.filled",
                    title: "Readable menu bar",
                    detail: "A built-in mood that gives the menu bar an opaque background."
                ),
                WhatsNewItem(
                    symbol: "magnifyingglass",
                    title: "Spotlight button",
                    detail: "A widget that opens Spotlight."
                ),
                WhatsNewItem(
                    symbol: "battery.75percent",
                    title: "Large Percent",
                    detail: "A Battery widget format with a larger percentage."
                ),
                WhatsNewItem(
                    symbol: "arrow.clockwise",
                    title: "Restart Menu Bar and Pause holzBar",
                    detail: "On macOS 27, in holzBar's menu and the command palette."
                ),
            ],
            improved: [
                WhatsNewItem(
                    symbol: "capsule.tophalf.filled",
                    title: "Notch hub",
                    detail: "Gestures, a pin, opening on the display with the pointer, a switch for the bounce, and the hotkey closes the hub too."
                ),
                WhatsNewItem(
                    symbol: "slider.horizontal.3",
                    title: "Display tab",
                    detail: "Choose the sound output, dim a monitor without brightness control, and no DDC request for three seconds after a wake."
                ),
                WhatsNewItem(
                    symbol: "bell.badge",
                    title: "Notifications and calendar in the notch",
                    detail: "A count and a card with a +N queue, and meeting details with a countdown to the next meeting."
                ),
                WhatsNewItem(
                    symbol: "rectangle.topthird.inset.filled",
                    title: "Dynamic Island",
                    detail: "The hub opens below Apple's island, and a setting overrides the detection."
                ),
            ],
            fixed: [
                WhatsNewFix(text: "On macOS 27, a click on Wi-Fi through holzBar opens Wi-Fi, not the item next to it."),
                WhatsNewFix(text: "holzBar opens Settings only when you open it from the Dock, the Finder, Spotlight or Launchpad, not for Siri on macOS 27."),
                WhatsNewFix(text: "On macOS 27.3, holzBar leaves the system's Live Activities on the bar and neither counts, moves nor lists them."),
                WhatsNewFix(text: "On macOS 27, a click on a system item through holzBar never leaves the mouse button down, and the click handling no longer waits on a busy holzBar."),
                WhatsNewFix(text: "On macOS 27, an app that launches into a hidden section keeps its full item until holzBar has read it, up to 45 seconds."),
                WhatsNewFix(text: "On macOS 27, after more than three MenuBarAgent restarts in ten minutes holzBar shows every item for 30 minutes instead of retrying in a loop."),
                WhatsNewFix(text: "Before macOS 27, the holzBar Shelf on a second display takes the colours of the display it is on."),
                WhatsNewFix(text: "On macOS 27, an item never shows another item's picture when two items claim the same place."),
                WhatsNewFix(text: "holzBar takes its hiding anew after a wake, an unlock or a display change, and saves your sections only from a settled bar."),
                WhatsNewFix(text: "Automatic rehide is no longer held back by thin windows at the screen edge, and a click inside an open menu or popup no longer starts it."),
                WhatsNewFix(text: "Where the menu bar is a little taller than the notch, the closed notch is as tall as the menu bar and meets the hardware notch."),
                WhatsNewFix(text: "A rule with a time window switches on time on the days the clocks change."),
                WhatsNewFix(text: "If holzBar cannot read an automation rule or item group, the others are no longer lost."),
                WhatsNewFix(text: "Rules about the sound output or Bluetooth, timers started from hidden items, volume changes and bursts of notifications use less energy."),
                WhatsNewFix(text: "The menu bar look removes its layers when they are no longer needed, follows the wallpaper reliably and uses the dark picture of a dynamic wallpaper in dark mode."),
                WhatsNewFix(text: "Settings again notices when macOS hides the menu bar automatically."),
                WhatsNewFix(text: "Two untitled items of one app are told apart in the search, in group panels and in Settings."),
                WhatsNewFix(text: "An item shown for a moment returns to its section even when the menu bar could not be read just then."),
                WhatsNewFix(text: "A move in Layout that fails no longer leaves an Undo entry."),
                WhatsNewFix(text: "On macOS 27, an item whose stored picture is lost is photographed again."),
                WhatsNewFix(text: "Before macOS 27, a cancelled move or click no longer leaves an item pressed."),
                WhatsNewFix(text: "Hotkeys keep working after a menu was open, even when one could not be registered at once."),
                WhatsNewFix(text: "Notifications in the notch keep working after Notification Center restarts."),
                WhatsNewFix(text: "Read all apps waits longer before each new start of a helper that keeps ending."),
                WhatsNewFix(text: "Downloads in the notch keep following the Downloads folder after it was briefly missing."),
                WhatsNewFix(text: "Brightness in Display controls no longer switches itself off when several displays wake up at once."),
                WhatsNewFix(text: "Network readouts also work on Macs with many virtual network interfaces."),
                WhatsNewFix(text: "Counts and sizes in Settings use the correct singular and plural forms."),
                WhatsNewFix(text: "Share Profile says when the file cannot be saved, and a new notice in Settings stays its full time."),
                WhatsNewFix(text: "The arrow keys and Return in other holzBar windows are no longer taken by the open search panel."),
                WhatsNewFix(text: "A settings export now includes which modules are on, so a restored backup switches them on again."),
                WhatsNewFix(text: "Read all apps checks its helper before every start and loads nothing from outside the system."),
                WhatsNewFix(text: "Now Playing artwork is read only as JPEG or PNG."),
                WhatsNewFix(text: "A profile file is read as carefully as a settings file, and a settings file can no longer turn off the camera and microphone dot on the holzBar icon."),
            ]
        ),
    ]
}

// swiftlint:enable multiline_arguments_brackets vertical_parameter_alignment_on_call
