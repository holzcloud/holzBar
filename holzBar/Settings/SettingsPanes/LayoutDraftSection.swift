//
//  LayoutDraftSection.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The group Changes of the Layout pane: the changes that wait for Apply, the outcome of the last
/// Apply, and the settings for how changes apply.
struct LayoutDraftSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let editor = appState.layoutEditor
        let general = Bindable(appState.settings.general)
        SettingsGroup(SettingsCatalog.LayoutPane.changes) {
            if editor.isChanged || editor.isApplying {
                waitingRow(of: editor)
            } else if let outcome = editor.outcome {
                SettingsStateLine(.success, Text("Changes applied: \(outcome.applied)"))
                if outcome.leftToRules > 0 {
                    SettingsStateLine(.info, Text("Left to their rules: \(outcome.leftToRules)"))
                }
                if outcome.failed > 0 {
                    SettingsStateLine(.warning, Text("Could not be moved: \(outcome.failed)"))
                }
            } else if appState.settings.general.appliesLayoutChangesImmediately {
                SettingsStateLine(.info, Text("Every move happens at once."))
            }
            SettingsToggleRow(.layoutApplyImmediately, isOn: general.appliesLayoutChangesImmediately)
                .onChange(of: appState.settings.general.appliesLayoutChangesImmediately) { _, isImmediate in
                    // What waits is applied, so no change is left behind a switch.
                    if isImmediate {
                        editor.apply()
                    }
                }
            if MenuBarBackendKind.current == .accessibility27 {
                SettingsToggleRow(
                    .layoutCommandDragSetsSection,
                    isOn: general.commandDragSetsSection,
                    badge: .preview
                )
                SettingsToggleRow(.layoutStandInIcons, isOn: general.standInIcons)
            }
        }
    }

    private func waitingRow(of editor: LayoutEditor) -> some View {
        SettingsButtonRow(
            editor.isApplying ? Text("Applying…") : Text("Changes waiting: \(editor.changeCount)")
        ) {
            if editor.isApplying {
                ProgressView()
                    .controlSize(.small)
            }
            Button("Discard") {
                editor.discard()
            }
            .disabled(editor.isApplying)
            Button("Apply") {
                editor.apply()
            }
            .buttonStyle(.borderedProminent)
            .disabled(editor.isApplying || !appState.canEditLayout)
        }
    }
}

/// The tile New items in the bar where items holzBar has never seen land; the pop-up New items go
/// to chooses the section.
struct NewItemsTile: View {
    var body: some View {
        Label("New items", systemImage: "sparkles")
            .font(HolzBarTheme.Typography.callout)
            .foregroundStyle(HolzBarTheme.Palette.textSecondary)
            .padding(HolzBarTheme.Spacing.md)
            .accessibilityElement(children: .combine)
    }
}
