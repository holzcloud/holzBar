//
//  ScriptsSection.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import SwiftUI

/// The scripts of the scripts folder: the folder the user chose, what each script is, the
/// user's approval of its exact content, how it last ran and how long it may run. A script runs
/// only after an approval; a changed file needs a new one.
struct ScriptsSection: View {
    let store: ScriptStore
    let manager: AutomationManager
    @State private var pending: Confirmation?

    /// What the open sheet asks the user to confirm.
    private enum Confirmation: Identifiable {
        case allow(ScriptStore.Entry)
        case folder(URL)
        case revoke(ScriptStore.Entry)

        var id: String {
            switch self {
            case .allow(let entry): "allow:\(entry.name):\(entry.sha256)"
            case .revoke(let entry): "revoke:\(entry.name):\(entry.sha256)"
            case .folder(let url): "folder:\(url.path(percentEncoded: false))"
            }
        }
    }

    var body: some View {
        SettingsGroup(SettingsCatalog.AutomationPane.scripts) {
            SettingsValueRow(.automationScriptsFolder, value: Text(verbatim: Self.shortenedPath(of: store.folderURL)))
            if let refusal = store.folderRefusal {
                SettingsStateLine(.warning, refusalText(refusal))
            }
            if let problem = store.problem {
                if problem == .keyUnavailable {
                    SettingsStateLine(.warning, problemText(problem)) {
                        Button("Try Again") {
                            store.retryKeyAccess()
                        }
                    }
                } else {
                    SettingsStateLine(.warning, problemText(problem))
                }
            }
            if store.approvalsWereReset {
                SettingsStateLine(.warning, Text("holzBar could not verify your script approvals, so it removed them. Allow your scripts again."))
            }
            if store.approvalFailed {
                SettingsStateLine(.warning, Text("holzBar could not use its key in your keychain, so the script was not allowed."))
            }
            if store.saveFailed {
                SettingsStateLine(.warning, Text("Your script settings could not be saved on this Mac. holzBar tries again at the next change."))
            }
            SettingsButtonRow(unlabeled: .automationChooseScriptsFolder) {
                Button("Choose Folder…") {
                    chooseFolder()
                }
            }
            .settingsSubRow()
            SettingsButtonRow(unlabeled: .automationOpenScriptsFolder) {
                Button("Open Scripts Folder") {
                    store.openFolder()
                }
            }
            .settingsSubRow()
            ForEach(store.scripts) { entry in
                row(for: entry)
            }
            SettingsButtonRow(.automationCheckScripts) {
                Button("Check Now") {
                    manager.checkScriptsNow()
                }
            }
        }
        .onAppear {
            store.refresh()
        }
        .sheet(item: $pending) { confirmation in
            sheet(for: confirmation)
        }
    }

    // MARK: Folder

    /// The path of a folder as one line: the home folder as "~", and every name cleaned and
    /// shortened, because a folder name is text from outside holzBar (T-30).
    private static func shortenedPath(of url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        let shown = if path == home {
            "~"
        } else if path.hasPrefix(home + "/") {
            "~" + String(path.dropFirst(home.count))
        } else {
            path
        }
        return shown
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { $0 == "~" ? "~" : URLPrompt.displayName(String($0)) }
            .joined(separator: "/")
    }

    /// Asks for a folder. The folder is used only after the user confirmed, because every
    /// approval is removed with it.
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = store.folderURL
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        let chosen = url.standardizedFileURL.path(percentEncoded: false)
        guard chosen != store.folderURL.standardizedFileURL.path(percentEncoded: false) else {
            return
        }
        pending = .folder(url)
    }

    private func refusalText(_ refusal: ScriptGate.FolderRefusal) -> Text {
        switch refusal {
        case .symbolicLink: Text("This folder is a link, so no script in it runs.")
        case .notDirectory: Text("This is not a folder, so no script runs.")
        case .notOwnedByUser: Text("This folder is not yours, so no script in it runs.")
        case .writableByOthers: Text("Others can write to this folder, so no script in it runs.")
        }
    }

    private func problemText(_ problem: ScriptStore.Problem) -> Text {
        switch problem {
        case .newerVersion: Text("Your scripts were set up by a newer holzBar. Nothing runs until you update holzBar.")
        case .setAside: Text("The scripts file could not be read and was set aside. Allow your scripts again.")
        case .unavailable:
            Text("The scripts file could not be opened just now. Nothing runs and nothing is saved until holzBar starts again.")
        case .keyUnavailable:
            Text("holzBar could not read its key from your keychain, so no script runs and nothing about scripts is saved.")
        }
    }

    // MARK: Confirmation

    @ViewBuilder
    private func sheet(for confirmation: Confirmation) -> some View {
        switch confirmation {
        case .allow(let entry):
            ConfirmSheet(
                title: Text("Allow this script?"),
                message: Text(verbatim: approvalMessage(for: entry)),
                confirmTitle: "Allow",
                cancelTitle: "Cancel",
                isCareful: true,
                onConfirm: {
                    pending = nil
                    Task {
                        await store.approve(entry)
                    }
                },
                onCancel: {
                    pending = nil
                }
            )
        case .folder(let url):
            ConfirmSheet(
                title: Text("Use this folder for scripts?"),
                message: Text("Every approval is removed. Each script in the new folder needs your approval again."),
                confirmTitle: "Use Folder",
                cancelTitle: "Cancel",
                isDestructive: true,
                onConfirm: {
                    pending = nil
                    store.setFolder(url)
                },
                onCancel: {
                    pending = nil
                }
            )
        case .revoke(let entry):
            ConfirmSheet(
                title: Text("Revoke this script's approval?"),
                message: Text(verbatim: revocationMessage(for: entry)),
                confirmTitle: "Revoke Approval",
                cancelTitle: "Cancel",
                onConfirm: {
                    pending = nil
                    store.revokeApproval(entry)
                },
                onCancel: {
                    pending = nil
                }
            )
        }
    }

    /// What the sheet says about a script, in fixed wording around the file's name, its folder,
    /// its size and the start of its checksum. The names are cleaned and shortened, and the text
    /// is shown as it is, never as markup (T-30).
    private func approvalMessage(for entry: ScriptStore.Entry) -> String {
        let name = URLPrompt.displayName(entry.name)
        let folder = URLPrompt.displayName(store.folderURL.lastPathComponent)
        // The size in the user's units and language, such as "2 KB" or "1 byte".
        let size = ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file)
        return String(
            localized: "\u{201C}\(name)\u{201D} in the folder \u{201C}\(folder)\u{201D}, \(size), checksum starts with \(entry.checksumPrefix). It runs as you, with holzBar's permissions, including Accessibility. macOS asks separately before it controls another app. Allow it only if you wrote it or read it."
        )
    }

    /// What the revoke sheet says about a script. The name is cleaned and shortened, and the
    /// text is shown as it is, never as markup (T-30).
    private func revocationMessage(for entry: ScriptStore.Entry) -> String {
        let name = URLPrompt.displayName(entry.name)
        return String(localized: "\u{201C}\(name)\u{201D} no longer runs until you allow it again.")
    }

    // MARK: Scripts

    private func row(for entry: ScriptStore.Entry) -> some View {
        let name = Text(verbatim: URLPrompt.displayName(entry.name))
        return VStack(alignment: .leading, spacing: 0) {
            switch entry.decision {
            case .needsApproval:
                SettingsButtonRow(
                    name,
                    small: Text("Needs your approval"),
                    info: Text("holzBar shows the folder, size and checksum and asks. Allow a script only if you wrote it or read it. macOS asks separately before it controls another app.")
                ) {
                    Button("Allow…") {
                        pending = .allow(entry)
                    }
                }
            case .allowed:
                SettingsButtonRow(name, small: Text("Allowed")) {
                    Button("Revoke approval…", role: .destructive) {
                        pending = .revoke(entry)
                    }
                }
                lastRun(of: entry)
                ScriptTimeLimitStepper(store: store, name: entry.name)
                    .id(store.folderURL)
                    .settingsSubRow()
            case .refused:
                SettingsValueRow(name, value: statusText(for: entry.decision))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: URLPrompt.displayName(entry.name)))
    }

    /// How the script last ran in this session, and the first line it printed. The line is
    /// text from the script: it is shown as it is, never as a link, markup or a styled string
    /// (T-26).
    @ViewBuilder
    private func lastRun(of entry: ScriptStore.Entry) -> some View {
        if let record = manager.lastScriptRuns[entry.name] {
            SettingsStateLine(lastRunKind(for: record.termination), lastRunText(for: record.termination))
                .settingsSubRow()
            if !record.displayLine.isEmpty {
                SettingsStateLine(.info, Text(verbatim: record.displayLine))
                    .settingsSubRow()
            }
        }
    }

    private func lastRunKind(for termination: ScriptTermination) -> SettingsStateKind {
        switch termination {
        case .exited(0): .success
        case .skipped: .info
        case .exited, .signaled, .timedOut, .notLaunched: .warning
        }
    }

    private func lastRunText(for termination: ScriptTermination) -> Text {
        switch termination {
        case .exited(0): Text("Last run: succeeded")
        case .exited: Text("Last run: failed")
        case .signaled: Text("Last run: stopped by a signal")
        case .timedOut: Text("Last run: timed out")
        case .notLaunched: Text("Last run: could not start")
        case .skipped(.busy): Text("Last run: skipped, it was still running")
        case .skipped(.rateLimited): Text("Last run: skipped, too many runs in a minute")
        }
    }

    private func statusText(for decision: ScriptGate.Decision) -> Text {
        switch decision {
        case .allowed: Text("Allowed")
        case .needsApproval: Text("Needs your approval")
        case .refused(.badName): Text("Not a plain file name")
        case .refused(.notRegularFile): Text("Not a regular file")
        case .refused(.symbolicLink): Text("A link, not a file")
        case .refused(.notOwnedByUser): Text("Not owned by you")
        case .refused(.writableByOthers): Text("Others can write to it")
        case .refused(.quarantined): Text("Downloaded: remove the quarantine first")
        case .refused(.tooLarge): Text("Too large")
        case .refused(.notExecutable): Text("Not executable")
        }
    }
}

/// The time limit of one script, from 1 to 60 seconds. The value is kept here while the
/// stepper is used, and written to the store when it changes.
private struct ScriptTimeLimitStepper: View {
    let store: ScriptStore
    let name: String
    @State private var seconds: Int

    init(store: ScriptStore, name: String) {
        self.store = store
        self.name = name
        _seconds = State(initialValue: store.timeLimit(for: name))
    }

    var body: some View {
        SettingsStepperRow(
            Text("Time limit"),
            value: $seconds,
            in: ScriptLimits.minimumTimeLimit...ScriptLimits.maximumTimeLimit,
            info: Text("From 1 to 60 seconds. Then holzBar stops the script.")
        ) { value in
            Text("\(value) s")
        }
        .onChange(of: seconds) { _, newValue in
            store.setTimeLimit(newValue, for: name)
        }
    }
}
