//
//  DiagnosticsSheet.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import SwiftUI

/// Shows the bug report as it will be copied. Nothing is sent: the user reads it, then
/// copies it into a discussion. The pasteboard is written only by a click on a copy button.
struct DiagnosticsSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var report: String {
        DiagnosticsReport.make(DiagnosticsCollector.collect(from: appState))
    }

    var body: some View {
        let text = report
        VStack(alignment: .leading, spacing: HolzBarTheme.Spacing.md) {
            Text("Copy Diagnostics")
                .font(HolzBarTheme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Text("Nothing is sent. Read the report, then copy it into your discussion. It holds versions and counts only: no names of items, apps, profiles or networks, and no paths.")
                .font(HolzBarTheme.Typography.callout)
                .foregroundStyle(HolzBarTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(verbatim: text)
                    .font(HolzBarTheme.Typography.mono)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(HolzBarTheme.Spacing.sm)
            }
            .frame(height: 200)
            .background(HolzBarTheme.Palette.text.opacity(0.05), in: HolzBarTheme.shape(HolzBarTheme.Radius.control))
            HStack {
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Copy") {
                    copy(text)
                    dismiss()
                }
                Button("Copy and Open Discussions") {
                    copy(text)
                    openURL(Constants.discussionsURL)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(HolzBarTheme.Spacing.lg)
        .frame(width: 520)
        .task {
            // Opening the sheet is the event: derive the overflow state from a fresh read.
            if #available(macOS 27.0, *) {
                await appState.concealer27.refreshNativeOverflow()
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
