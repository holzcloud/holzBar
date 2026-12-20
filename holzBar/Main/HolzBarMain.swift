//
//  HolzBarMain.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

/// The entry point of the one executable.
@main
enum HolzBarMain {
    static func main() {
        // The first thing the program does: an AI assistant starts this executable with
        // `--mcp` to talk to the running holzBar. Before this line nothing of AppKit, SwiftUI,
        // the app delegate or the check for conflicting apps has run, and the relay never
        // returns, so that start opens no second app, no window and no menu bar item.
        if LocalAccessLaunch.isRelay(CommandLine.arguments) {
            LocalAccessRelay.run()
        }
        HolzBarApp.main()
    }
}
