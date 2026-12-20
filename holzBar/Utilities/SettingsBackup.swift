//
//  SettingsBackup.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import OSLog
import UniformTypeIdentifiers

/// Exports holzBar's settings to a file and imports them from one
/// (jordanbaird/Ice#326).
///
/// The file is a property list of holzBar's own settings (the `Defaults.Key` keys), so it
/// holds the layout, hotkeys, appearance and the macOS 27 layout, but no window frames or
/// other keys AppKit keeps in the defaults domain. Importing replaces the current settings
/// with the ones that are holzBar's and have the expected kind (``SettingsSchema``), and
/// relaunches the app, as every model reads its settings once at launch.
@MainActor
enum SettingsBackup {
    private static let logger = Logger(category: "SettingsBackup")

    /// More layout profiles than a settings file takes, in an export or an import. Nothing is
    /// written and nothing is applied.
    private struct TooManyProfilesError: LocalizedError {
        /// The reason, for the heading's second line.
        private var message: String {
            String(localized: "A settings file takes at most \(LayoutProfileList.maximumProfiles) layout profiles. Delete some in Profiles & History, then export the settings again.")
        }

        var errorDescription: String? {
            message
        }

        var recoverySuggestion: String? {
            message
        }
    }

    /// Keys that describe this Mac or a particular app's windows rather than
    /// the user's choices.
    static let excludedKeyPrefixes = [
        "NSWindow Frame",
        "NSStatusItem Preferred Position",
        "NSStatusItem Visible",
        // The original Ice updated itself with Sparkle, whose keys start with "SU"; holzBar
        // updates through Homebrew, so they are neither exported nor imported from Ice.
        "SU",
    ]

    /// Returns a Boolean value that indicates whether the key is never exported,
    /// imported or replaced: a key of this Mac's windows, or a safety switch that a file must
    /// not turn off without a word (`Defaults.Key.settingsFileExcludedKeys`).
    private static func isExcluded(_ key: String) -> Bool {
        excludedKeyPrefixes.contains { key.hasPrefix($0) } || Defaults.Key.staysOutOfSettingsFiles(key)
    }

    /// The settings that are exported: holzBar's own keys only.
    static func currentSettings() -> [String: Any] {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            return [:]
        }
        let domain = UserDefaults.standard.persistentDomain(forName: bundleIdentifier) ?? [:]
        var settings = domain.filter { key, _ in
            Defaults.Key.importableKinds[key] != nil && !isExcluded(key)
        }
        // Rules that use a script never leave this Mac, even while a failed write of the script
        // store keeps them in the settings for now (T-18).
        let rulesKey = Defaults.Key.automationRules.rawValue
        if let data = settings[rulesKey] as? Data {
            if let stripped = AutomationRule.removingScriptRules(from: data) {
                settings[rulesKey] = stripped
            } else {
                settings.removeValue(forKey: rulesKey)
            }
        }
        // Widgets travel as normalised definitions (kind, source, format, order) and never carry
        // a Shortcut name: the names are a local-only key. A widget's place in the menu bar
        // stays on this Mac too: its NSStatusItem keys are excluded by the prefixes above.
        let widgetsKey = Defaults.Key.widgets.rawValue
        if let data = settings[widgetsKey] as? Data {
            if let normalized = WidgetList.normalized(data) {
                settings[widgetsKey] = normalized
            } else {
                settings.removeValue(forKey: widgetsKey)
            }
        }
        return settings
    }

    /// Applies the settings of an imported file and removes the settings the file lacks.
    ///
    /// Only holzBar's own keys with a value of the expected kind are applied; every other
    /// key is ignored, counted in the log and returned.
    ///
    /// - Parameter settings: The settings from the file.
    /// - Returns: The keys that were ignored, sorted.
    @discardableResult
    static func apply(_ settings: [String: Any]) -> [String] {
        let defaults = UserDefaults.standard
        let incoming = settings.filter { key, _ in !isExcluded(key) }
        let (accepted, ignored) = Defaults.Key.validatedSettings(incoming, ownBundleIdentifier: Constants.bundleIdentifier)
        let removed = Defaults.Key.keysRemoved(
            applying: accepted,
            over: currentSettings()
        )
        for key in removed {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in accepted {
            defaults.set(value, forKey: key)
        }
        // Don't import a previous app's settings again on the next launch.
        defaults.set(true, forKey: Defaults.Key.hasImportedPreviousSettings.rawValue)
        if !ignored.isEmpty {
            let names = ignored.joined(separator: ", ")
            logger.warning(
                "Ignored \(ignored.count, privacy: .public) settings that are not holzBar's or have an unexpected type: \(names, privacy: .private)"
            )
        }
        return ignored
    }

    /// Asks for a location and writes the settings there.
    ///
    /// - Parameter window: The window that shows an error as a sheet.
    static func exportToFile(attachedTo window: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.propertyList]
        panel.nameFieldStringValue = "holzBar Settings.plist"
        panel.title = String(localized: "Export holzBar Settings")
        NSApp.activate()
        let settings = currentSettings()
        // A file holzBar writes must be one it takes back: a longer list is refused, never cut,
        // so no profile is lost from a backup without a word.
        if let profiles = settings[Defaults.Key.layoutProfiles.rawValue] as? Data,
           LayoutProfileList.isOverTransferLimit(profiles) {
            logger.notice("The export was refused: more profiles than a settings file takes")
            Task {
                await show(
                    TooManyProfilesError(),
                    message: String(localized: "The settings could not be exported."),
                    attachedTo: window
                )
            }
            return
        }
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: settings, format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
            logger.notice("Exported settings to \(url.path(percentEncoded: false), privacy: .private)")
        } catch {
            Task {
                await show(error, message: String(localized: "The settings could not be exported."), attachedTo: window)
            }
        }
    }

    /// Asks for a settings file, applies it and relaunches the app.
    ///
    /// The open panel runs in the button's action; the question and errors that follow are
    /// sheets on the given window, so they pause nothing else in holzBar.
    ///
    /// - Parameter window: The window that shows the question and errors as sheets.
    static func importFromFile(attachedTo window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        panel.title = String(localized: "Import holzBar Settings")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        Task {
            do {
                // Data(contentsOf:) would fetch an http(s) URL; holzBar reads only files.
                guard url.isFileURL else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                // A settings file is read whole into memory: one over the limit is refused unread.
                if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                   !SettingsSchema.acceptsImport(ofSize: size) {
                    throw CocoaError(.fileReadTooLarge)
                }
                // The size above is nil or 0 for a file that is not a regular one, so the read
                // itself stops one byte past the limit.
                let handle = try FileHandle(forReadingFrom: url)
                defer {
                    try? handle.close()
                }
                let data = try handle.read(upToCount: SettingsSchema.maximumImportSize + 1) ?? Data()
                guard SettingsSchema.acceptsImport(ofSize: data.count) else {
                    throw CocoaError(.fileReadTooLarge)
                }
                guard let settings = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                // A list with more profiles than the limit is refused whole, before the question
                // and before anything is replaced; the load's own cap stays as a safety net.
                if let profiles = settings[Defaults.Key.layoutProfiles.rawValue] as? Data,
                   LayoutProfileList.isOverTransferLimit(profiles) {
                    logger.notice("The import was refused: the file holds more profiles than the limit")
                    throw TooManyProfilesError()
                }
                var informativeText = String(localized: "holzBar will replace its current settings with the ones from “\(url.lastPathComponent)” and restart.")
                // Scripts are set up only on this Mac, so the file's rules that use one are left
                // out (T-18). The question says how many, so nothing is dropped silently.
                let leftOut = (settings[Defaults.Key.automationRules.rawValue] as? Data)
                    .map(AutomationRule.scriptRuleCount(in:)) ?? 0
                if leftOut > 0 {
                    informativeText += "\n\n" + String(localized: "\(leftOut) rules that use a script will not be imported. Scripts are set up only on this Mac.")
                    logger.notice("The import leaves out \(leftOut, privacy: .public) rules that use a script")
                }
                let alert = NSAlert()
                alert.messageText = String(localized: "Replace your settings?")
                alert.informativeText = informativeText
                let importButton = alert.addButton(withTitle: String(localized: "Import and Restart"))
                let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
                // Replacing the settings cannot be undone: the button says so (HIG).
                importButton.hasDestructiveAction = true
                // Escape in every language, not only for the English title "Cancel".
                cancel.keyEquivalent = "\u{1B}"
                guard await alert.present(attachedTo: window) == .alertFirstButtonReturn else {
                    return
                }
                apply(settings)
                logger.notice("Imported settings from \(url.path(percentEncoded: false), privacy: .private)")
                relaunch()
            } catch {
                await show(error, message: String(localized: "The settings could not be imported."), attachedTo: window)
            }
        }
    }

    /// Starts a new instance of the app and quits this one.
    ///
    /// The new instance gets this one's process identifier (``Relaunch``) and waits until
    /// this one has quit before it sets up. When the new instance cannot be started, this one
    /// keeps running and says so.
    ///
    /// - Parameter onFailure: Called before the message when the new instance could not be
    ///   started, so a caller that waits for the restart (a sheet that locks itself) can let go.
    static func relaunch(onFailure: (@MainActor () -> Void)? = nil) {
        // The new instance reads the settings at once, so write them out first.
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.addsToRecentItems = false
        configuration.environment = Relaunch.environment(previousPID: ProcessInfo.processInfo.processIdentifier)

        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { @Sendable _, error in
            Task { @MainActor in
                if let error {
                    onFailure?()
                    await Self.show(
                        error,
                        message: String(localized: "holzBar could not restart itself. Quit holzBar and open it again."),
                        attachedTo: nil
                    )
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// Logs the error and shows it as a sheet on the given window, or as a dialog without one.
    private static func show(_ error: Error, message: String, attachedTo window: NSWindow?) async {
        logger.error("\(message, privacy: .private) \(error, privacy: .private)")
        let alert = NSAlert(error: error)
        alert.messageText = message
        await alert.present(attachedTo: window)
    }
}
