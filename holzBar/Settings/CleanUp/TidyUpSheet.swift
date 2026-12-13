//
//  TidyUpSheet.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import SwiftUI

/// The clean-up assistant: proposes to hide the items that work in the background and are
/// rarely clicked, from static facts only (the system's own extras, the application's
/// category, a short list of known helpers). Nothing is observed or recorded. The user
/// decides item by item; before anything moves the arrangement is kept as a snapshot.
struct TidyUpSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [TidyUpEntry] = []
    @State private var kept = Set<String>()
    @State private var hasLoaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: HolzBarTheme.Spacing.md) {
            Text("Tidy Up")
                .font(HolzBarTheme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Text("holzBar looked at the apps in your menu bar on this Mac. Nothing leaves your Mac and nothing is recorded. It proposes to hide only visible items that work in the background, never the clock, the battery, Wi-Fi, Control Center, sound, an item that shows a changing value or a social or business app. Switch off what should stay visible.")
                .font(HolzBarTheme.Typography.callout)
                .foregroundStyle(HolzBarTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if hasLoaded && entries.isEmpty {
                Text("Nothing to propose: your menu bar is tidy already.")
                    .foregroundStyle(HolzBarTheme.Palette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                List(entries) { entry in
                    HStack(spacing: HolzBarTheme.Spacing.sm) {
                        if let icon = entry.icon {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 20, height: 20)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: entry.name)
                            Text(entry.reasonText)
                                .font(HolzBarTheme.Typography.caption)
                                .foregroundStyle(HolzBarTheme.Palette.textTertiary)
                        }
                        Spacer(minLength: 0)
                        SettingsSwitch(isOn: isHidden(entry.id), label: Text(verbatim: entry.name))
                    }
                }
                .frame(height: 240)
            }
            HStack {
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Hide Selected") {
                    apply()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(entries.isEmpty || kept.count == entries.count || !appState.canEditLayout)
            }
        }
        .padding(HolzBarTheme.Spacing.lg)
        .frame(width: 520)
        .onAppear {
            entries = TidyUpEntry.proposals(from: appState)
            hasLoaded = true
        }
    }

    /// Whether the item is checked to be hidden.
    private func isHidden(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !kept.contains(id) },
            set: { isOn in
                if isOn {
                    kept.remove(id)
                } else {
                    kept.insert(id)
                }
            }
        )
    }

    private func apply() {
        let chosen = entries.filter { !kept.contains($0.id) }
        guard !chosen.isEmpty else {
            return
        }
        let before = appState.layoutUndo.beforeSnapshot()
        appState.snapshots.willTidyUp()
        let layout = appState.profiles.currentLayout()
        var itemSections = layout.itemSections
        var applicationSections = layout.applicationSections
        for entry in chosen {
            itemSections[entry.proposal.item.key] = 1
            // On macOS 27 the layout is keyed by application. holzBar's own bundle never becomes
            // a key: it would conceal holzBar's own icon and dividers.
            if let key = OwnBundle.layoutKey(forItemKey: entry.proposal.item.key, bundleIdentifier: Constants.bundleIdentifier) {
                applicationSections[key] = 1
            }
        }
        appState.profiles.applyLayout(of: LayoutProfile(
            name: "",
            itemSections: itemSections,
            applicationSections: applicationSections,
            knownApplications: layout.knownApplications
        ))
        appState.layoutUndo.recordArrangementChange(String(localized: "\(chosen.count) items hidden"), before: before, place: .settings)
    }
}

/// One proposal with what the sheet shows of it.
struct TidyUpEntry: Identifiable {
    let proposal: CleanUpProposal
    let name: String
    let icon: NSImage?

    var id: String { proposal.item.key }

    var reasonText: LocalizedStringKey {
        switch proposal.reason {
        case .systemExtra: "A system extra you rarely need on the bar"
        case .backgroundTool: "A utility that works in the background"
        case .knownHelper: "A helper that works in the background"
        }
    }

    /// The proposals for the items in the menu bar now.
    @MainActor
    static func proposals(from appState: AppState) -> [TidyUpEntry] {
        let itemManager = appState.itemManager
        var byKey = [String: MenuBarItem]()
        var classifiable = [ClassifiableItem]()
        var reader = ItemFactsReader()
        for section in MenuBarSection.Name.allCases {
            for item in itemManager.itemCache[section] where !item.isControlItem {
                let facts = reader.classifiable(item, in: section, using: itemManager)
                byKey[facts.key] = item
                classifiable.append(facts)
            }
        }
        return ItemClassifier.proposals(for: classifiable).compactMap { proposal in
            guard let item = byKey[proposal.item.key] else {
                return nil
            }
            return TidyUpEntry(proposal: proposal, name: item.displayName, icon: appState.itemIconStore.appIcon(for: item))
        }
    }
}
