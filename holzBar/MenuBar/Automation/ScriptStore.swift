//
//  ScriptStore.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import CryptoKit
import Darwin
import Observation
import OSLog

/// What holzBar knows about scripts on this Mac: the scripts folder and the scripts in it, what
/// the user approved, the time limits, the rules that use a script and the profile hooks.
///
/// All of it is in `Scripts.json` next to the app's other data, mode 0600, and stays on this
/// Mac: it is not in `Defaults`, so no export, import or sync carries it, and no URL command or
/// Shortcut reaches this class. A script runs only after the user saw its name,
/// size and checksum and allowed that exact content: the approval binds the full SHA-256, and a
/// changed file needs a new one. A scripts folder that is a link, is not the user's or that
/// others can write to runs nothing (T-22).
///
/// Any process of the user can write `Scripts.json`, so the file is sealed with a key in the
/// keychain (``ScriptStoreSeal``). The approvals of a file that was read are held back until
/// the seal is checked: a file holzBar did not write loses them, and while the key cannot be
/// read, no script runs and nothing is written.
@MainActor
@Observable
final class ScriptStore {
    /// One script file in the folder.
    struct Entry: Identifiable, Equatable {
        let name: String
        let size: Int
        /// The full SHA-256 of the contents the user is shown. An approval binds this value, not
        /// the prefix.
        let sha256: String
        let decision: ScriptGate.Decision

        /// The first characters of the SHA-256, shown when the user decides.
        var checksumPrefix: String {
            String(sha256.prefix(8))
        }

        var id: String { name }
    }

    /// Why the store holds back.
    enum Problem: Equatable {
        /// `Scripts.json` was written by a newer holzBar. It is not read and not overwritten, and
        /// no script runs until that version is back.
        case newerVersion
        /// `Scripts.json` was read and is not a store. It was moved to `Scripts-unreadable.json`
        /// (or a numbered name when that exists) and the store started empty.
        case setAside
        /// `Scripts.json` could not be opened or read just now (too many open files, no
        /// permission, an I/O error), or a file that is not a store could not be moved away. It
        /// is left as it is: nothing runs and nothing is written until holzBar starts again.
        case unavailable
        /// The key of the seal could not be read from the keychain. Nothing runs and nothing is
        /// written until it can (``retryKeyAccess()``).
        case keyUnavailable
    }

    /// Whether the store is only read: nothing is written and no script runs. That is also so
    /// while the seal of the file is not checked yet.
    private var isReadOnly: Bool {
        problem == .newerVersion || problem == .unavailable || unchecked != nil
    }

    /// The scripts, sorted by name. Empty while the folder is refused.
    private(set) var scripts = [Entry]()
    /// The scripts folder in use: the one the user chose, or the default.
    private(set) var folderURL = ScriptStore.defaultFolder
    /// Why the folder runs nothing, or `nil` when it is a folder the user owns and nobody else
    /// can write to.
    private(set) var folderRefusal: ScriptGate.FolderRefusal?
    private(set) var problem: Problem?
    private(set) var profileHooks = [ProfileHook]()
    /// The script each script widget runs, by the widget's identifier (the uppercase UUID
    /// string). Observable, so a pane that shows the choice follows a change. Kept on this Mac
    /// only, like every script binding.
    private(set) var widgetScripts = [String: String]()
    /// Whether ``performSetup()`` has read `Scripts.json`: before it, no binding and no approval
    /// is known, so nothing that asks for them says "not allowed".
    private(set) var isLoaded = false
    /// Whether the last write of `Scripts.json` failed (disk full, folder not writable). The
    /// changes are kept in memory and written again at the next change; while this is `true`
    /// the rules that use a script also stay in the settings, so a failed write loses nothing.
    private(set) var saveFailed = false
    /// Whether approvals were removed because the seal of `Scripts.json` did not hold, and no
    /// script was allowed since.
    private(set) var approvalsWereReset = false
    /// Whether the last approval was not stored because the key of the seal could not be used.
    private(set) var approvalFailed = false

    @ObservationIgnored private let logger = Logger(category: "ScriptStore")
    @ObservationIgnored private var file = ScriptStoreFile()
    /// Whether `Scripts.json` was not there when it was loaded: the only time the data of the
    /// betas may move in.
    @ObservationIgnored private var storeWasMissing = false
    /// A file that was read and whose seal is not checked yet, with the approvals held back.
    @ObservationIgnored private var unchecked: UncheckedFile?
    /// The key of the seal, once it was read or made. There is one whenever the store holds an
    /// approval.
    @ObservationIgnored private var sealKey: SymmetricKey?
    /// The check of the seal, which waits for the keychain.
    @ObservationIgnored private var sealCheck: Task<Void, Never>?

    private struct UncheckedFile {
        let data: Data
        let approvals: [String: String]
        /// The file as it was read, without the approvals, to see what changed meanwhile.
        let file: ScriptStoreFile
    }

    private static let supportFolder: URL = URL.applicationSupportDirectory
        .appending(path: "holzBar", directoryHint: .isDirectory)

    /// `~/Library/Application Support/holzBar/Scripts`, the folder used until the user chooses
    /// another one. It is the only folder holzBar ever creates.
    static let defaultFolder: URL = supportFolder.appending(path: "Scripts", directoryHint: .isDirectory)

    /// `~/Library/Application Support/holzBar/Scripts.json`.
    private static let storeFile: URL = supportFolder.appending(path: "Scripts.json", directoryHint: .notDirectory)

    /// Where a store that could not be read is moved to.
    private static let unreadableFile: URL = supportFolder
        .appending(path: "Scripts-unreadable.json", directoryHint: .notDirectory)

    // MARK: Loading

    func performSetup() {
        loadStoreFile()
        folderURL = file.folderPath.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? Self.defaultFolder
        profileHooks = file.profileHooks
        widgetScripts = file.widgetScripts
        approvalsWereReset = file.approvalsNeedRenewal
        refresh()
        isLoaded = true
        startSealCheck()
    }

    private func loadStoreFile() {
        switch Self.readRegularFile(at: Self.storeFile, maximumSize: ScriptStoreFile.maximumSize) {
        case .missing:
            file = ScriptStoreFile()
            storeWasMissing = true
        case .unavailable:
            // The file may be fine: it is not moved, not read and not overwritten.
            file = ScriptStoreFile()
            problem = .unavailable
            logger.error("Scripts.json could not be opened or read; scripts are off until holzBar starts again")
        case .notAStore:
            setStoreAside()
        case .data(let data):
            switch ScriptStoreFile.decode(data) {
            case .file(let decoded):
                read(decoded, from: data)
            case .unsupportedVersion:
                file = ScriptStoreFile()
                problem = .newerVersion
                logger.error("Scripts.json is from a newer version; scripts are off until that version is back")
            case .unreadable:
                setStoreAside()
            }
        }
    }

    // MARK: The seal

    /// Takes a decoded file over. Approvals of a file without a seal go at once; those of a
    /// sealed file are held back until the seal is checked.
    private func read(_ decoded: ScriptStoreFile, from data: Data) {
        file = decoded
        guard !decoded.approvals.isEmpty else {
            return
        }
        guard ScriptStoreSeal.hasSeal(data) else {
            logger.notice("Scripts.json has no seal: its approvals are removed and the scripts need to be allowed again")
            file = decoded.removingApprovals(decoded.approvals)
            save()
            return
        }
        file.approvals = [:]
        unchecked = UncheckedFile(data: data, approvals: decoded.approvals, file: file)
    }

    private func startSealCheck() {
        guard unchecked != nil else {
            return
        }
        sealCheck = Task { [weak self] in
            await self?.checkSeal()
        }
    }

    /// Reads the key and gives the held approvals back, or removes them.
    private func checkSeal() async {
        let key = await ScriptStoreKeychain.readKey()
        guard let held = unchecked else {
            return
        }
        switch ScriptStoreSeal.verdict(on: held.data, key: key) {
        case .unavailable:
            problem = .keyUnavailable
            logger.error("The key of the script approvals could not be read; scripts are off until it can")
        case .verified:
            if case .found(let key) = key {
                sealKey = key
            }
            // What changed while the key was awaited is written now.
            let isChanged = file != held.file
            file.approvals = held.approvals
            unchecked = nil
            if isChanged {
                save()
            }
        case .rejected:
            if case .found(let key) = key {
                sealKey = key
            }
            logger.notice("The seal of Scripts.json does not hold: its approvals are removed and the scripts need to be allowed again")
            file = file.removingApprovals(held.approvals)
            approvalsWereReset = file.approvalsNeedRenewal
            unchecked = nil
            save()
        }
        refresh()
    }

    /// Returns once the seal was checked, so that a run right after launch does not find a
    /// script unapproved only because the keychain had not answered yet.
    func waitForSealCheck() async {
        await sealCheck?.value
    }

    /// Asks the keychain again after it did not give the key.
    func retryKeyAccess() {
        guard problem == .keyUnavailable else {
            return
        }
        problem = nil
        startSealCheck()
    }

    /// Moves a store that was read and is not a store out of the way, so it is never overwritten
    /// by accident and nothing runs from it. A fresh empty store starts. An earlier set-aside file
    /// is kept: the new one gets a name with the time. When the file cannot be moved, nothing is
    /// written, so the file stays as it is.
    private func setStoreAside() {
        file = ScriptStoreFile()
        problem = .setAside
        let path = Self.storeFile.path(percentEncoded: false)
        var target = Self.unreadableFile.path(percentEncoded: false)
        var status = stat()
        if lstat(target, &status) == 0 {
            let name = "Scripts-unreadable-\(Int(Date.now.timeIntervalSince1970)).json"
            target = Self.supportFolder.appending(path: name, directoryHint: .notDirectory).path(percentEncoded: false)
            if lstat(target, &status) == 0 {
                // Nothing may be replaced: not even a file of the same second.
                problem = .unavailable
                logger.error("Could not set the unreadable Scripts.json aside")
                return
            }
        }
        if rename(path, target) != 0 {
            problem = .unavailable
            logger.error("Could not set the unreadable Scripts.json aside")
        } else {
            logger.notice("Set an unreadable Scripts.json aside")
            // The fresh store says at once that the betas' data is not to move in again.
            file.hasMigratedLegacyData = true
            save()
        }
    }

    /// Moves the script rules of 0.0.8-beta1 and beta2 into the store, once.
    ///
    /// It happens only when `Scripts.json` was not there at all, and the store is saved with the
    /// "moved" flag at once, even when there was nothing to move, so a later launch never takes
    /// rules from the settings again. A store that was set aside or cannot be read takes
    /// nothing: a rule of the settings that uses a script is left out and reported like one from
    /// an import. The betas' approvals are not taken over: their file has no seal.
    ///
    /// - Parameters:
    ///   - rules: The rules of the settings that use a script.
    ///   - order: The order of every rule of the settings, so the rules keep their place.
    func adoptLegacyData(rules: [AutomationRule], order: [UUID]) {
        guard !isReadOnly, problem == nil, storeWasMissing, !file.hasMigratedLegacyData else {
            return
        }
        file = file.adoptingLegacy(rules: rules, order: order)
        save()
        if !rules.isEmpty {
            logger.notice("Moved \(rules.count, privacy: .public) script rules into the local store")
        }
        refresh()
    }

    // MARK: The rules that use a script

    /// The rules that use a script, as stored on this Mac.
    var scriptRules: [AutomationRule] {
        file.rules
    }

    /// The order of every rule, as stored on this Mac.
    var ruleOrder: [UUID] {
        file.ruleOrder
    }

    /// Stores the rules that use a script and the order of all rules. Nothing is written when
    /// nothing changed, unless an earlier write failed: then it is tried again.
    ///
    /// - Returns: Whether this Mac's store now holds the rules on disk. `false` when the write
    ///   failed or the store is read-only; the caller keeps its own copy until it is `true`.
    @discardableResult
    func setScriptRules(_ rules: [AutomationRule], order: [UUID]) -> Bool {
        var candidate = file
        candidate.rules = rules
        candidate.ruleOrder = order
        candidate = candidate.validated()
        guard candidate != file else {
            return saveFailed ? save() : !isReadOnly
        }
        file = candidate
        return save()
    }

    // MARK: The folder

    /// Uses the folder the user chose. The approvals and time limits of the old folder are
    /// cleared: a name in another folder is another file.
    func setFolder(_ url: URL) {
        guard !isReadOnly else {
            return
        }
        let path = url.standardizedFileURL.path(percentEncoded: false)
        var candidate = file
        candidate.folderPath = path == Self.defaultFolder.path(percentEncoded: false) ? nil : path
        candidate.approvals = [:]
        candidate.timeLimits = [:]
        file = candidate.validated()
        folderURL = file.folderPath.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? Self.defaultFolder
        save()
        refresh()
    }

    /// Why the folder is refused right now, read from the file system without following a link.
    private func currentFolderRefusal() -> ScriptGate.FolderRefusal? {
        // `lstat` gets the path without its trailing slash, or it would follow a link.
        guard let info = ScriptGate.folderInfo(atPath: folderURL.path(percentEncoded: false)) else {
            return .notDirectory
        }
        return ScriptGate.folderRefusal(info)
    }

    /// Creates the default folder when it does not exist. A folder the user chose is never
    /// created or changed.
    private func createDefaultFolderIfNeeded() {
        guard folderURL == Self.defaultFolder else {
            return
        }
        // Without a trailing slash, a link in the folder's place is seen as the link it is.
        let path = ScriptGate.pathForLinkCheck(Self.defaultFolder.path(percentEncoded: false))
        var status = stat()
        guard lstat(path, &status) != 0, errno == ENOENT else {
            return
        }
        try? FileManager.default.createDirectory(
            at: Self.defaultFolder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    // MARK: Reading the folder

    /// Reads the folder again.
    func refresh() {
        createDefaultFolderIfNeeded()
        folderRefusal = currentFolderRefusal()
        guard folderRefusal == nil, !isReadOnly else {
            scripts = []
            return
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path(percentEncoded: false))) ?? []
        let plainNames = names.filter(ScriptGate.isPlainName).sorted().prefix(ScriptStoreFile.maximumEntries)
        scripts = plainNames.compactMap { name in
            guard let info = fileInfo(for: name) else {
                return nil
            }
            return Entry(
                name: name,
                size: info.size,
                sha256: info.sha256,
                decision: ScriptGate.decide(info, approvedHash: file.approvals[name])
            )
        }
    }

    /// The facts of a script file, or `nil` when it must not be looked at: the store is
    /// read-only, the folder is refused, the name is not plain or the file cannot be opened.
    ///
    /// The file is opened once, without following a link and without blocking on a pipe, and
    /// the type, owner, mode, size, quarantine attribute and contents are all read from that
    /// descriptor, so they describe the same file (T-24). The runner reads them again right
    /// before each run. The window between this read and the start of the process stays; it is
    /// documented in SECURITY.md.
    func fileInfo(for name: String) -> ScriptFileInfo? {
        guard !isReadOnly, ScriptGate.isPlainName(name), currentFolderRefusal() == nil else {
            return nil
        }
        let path = folderURL.appending(path: name, directoryHint: .notDirectory).path(percentEncoded: false)
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            guard errno == ELOOP else {
                return nil
            }
            // A link in the file's place: the gate refuses it by name.
            return ScriptFileInfo(
                name: name,
                isRegularFile: false,
                isSymbolicLink: true,
                isOwnedByCurrentUser: false,
                mode: 0,
                hasQuarantineAttribute: false,
                size: 0,
                sha256: ""
            )
        }
        defer {
            close(descriptor)
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            return nil
        }
        let isRegular = status.st_mode & S_IFMT == S_IFREG
        var size = Int(status.st_size)
        // The contents are read, from the same descriptor, only for a plain file of a sensible
        // size.
        var hash = ""
        if isRegular, size <= ScriptGate.maximumSize {
            if let data = Self.read(from: descriptor, upTo: ScriptGate.maximumSize + 1) {
                if data.count > ScriptGate.maximumSize {
                    size = data.count
                } else {
                    hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                }
            }
        }
        return ScriptFileInfo(
            name: name,
            isRegularFile: isRegular,
            isSymbolicLink: false,
            isOwnedByCurrentUser: status.st_uid == getuid(),
            mode: UInt16(status.st_mode & 0o7777),
            hasQuarantineAttribute: fgetxattr(descriptor, "com.apple.quarantine", nil, 0, 0, 0) >= 0,
            size: size,
            sha256: hash
        )
    }

    /// The checksum the user approved for the file, if any.
    func approvedHash(for name: String) -> String? {
        file.approvals[name]
    }

    // MARK: Approving

    /// Approves the contents the file has now, when they are the contents of `entry`: the full
    /// SHA-256 must be the one the user was shown, not only its first characters (T-23).
    /// Called only after the user confirmed.
    ///
    /// The approval is stored only with a seal, so the key is read or made first.
    func approve(_ entry: Entry) async {
        guard !isReadOnly else {
            return
        }
        if sealKey == nil {
            guard case .found(let key) = await ScriptStoreKeychain.readOrCreateKey() else {
                approvalFailed = true
                return
            }
            sealKey = key
        }
        approvalFailed = false
        guard
            !isReadOnly,
            ScriptStoreFile.isValidHash(entry.sha256),
            let info = fileInfo(for: entry.name),
            info.sha256 == entry.sha256,
            ScriptGate.decide(info, approvedHash: nil) == .needsApproval,
            file.approvals[entry.name] != nil || file.approvals.count < ScriptStoreFile.maximumEntries
        else {
            // The file changed while the sheet was open, or it is not one that may be
            // approved: the user decides again.
            refresh()
            return
        }
        file.approvals[entry.name] = entry.sha256
        file.approvalsNeedRenewal = false
        approvalsWereReset = false
        save()
        refresh()
    }

    func revokeApproval(_ entry: Entry) {
        guard !isReadOnly, file.approvals.removeValue(forKey: entry.name) != nil else {
            return
        }
        save()
        refresh()
    }

    // MARK: Time limits

    /// The time limit of a script in seconds: the stored value, or the default.
    func timeLimit(for name: String) -> Int {
        ScriptLimits.timeLimit(file.timeLimits[name])
    }

    /// Stores the time limit of a script, from 1 through 60 seconds.
    func setTimeLimit(_ seconds: Int, for name: String) {
        guard
            !isReadOnly,
            ScriptGate.isPlainName(name),
            file.timeLimits[name] != nil || file.timeLimits.count < ScriptStoreFile.maximumEntries
        else {
            return
        }
        file.timeLimits[name] = ScriptLimits.timeLimit(seconds)
        save()
    }

    // MARK: Profile hooks

    func addProfileHook(_ hook: ProfileHook) {
        guard
            !isReadOnly,
            hook.isValid,
            file.profileHooks.count < ProfileHooks.maximumCount,
            !file.profileHooks.contains(where: { $0.id == hook.id })
        else {
            return
        }
        file.profileHooks.append(hook)
        hooksChanged()
    }

    /// Puts a deleted hook back at its former index, under the same rules as adding one.
    func insertProfileHook(_ hook: ProfileHook, at index: Int) {
        guard
            !isReadOnly,
            hook.isValid,
            file.profileHooks.count < ProfileHooks.maximumCount,
            !file.profileHooks.contains(where: { $0.id == hook.id })
        else {
            return
        }
        DeletionUndo.reinsert(hook, at: index, into: &file.profileHooks)
        hooksChanged()
    }

    func updateProfileHook(_ hook: ProfileHook) {
        guard
            !isReadOnly,
            hook.isValid,
            let index = file.profileHooks.firstIndex(where: { $0.id == hook.id })
        else {
            return
        }
        file.profileHooks[index] = hook
        hooksChanged()
    }

    func removeProfileHook(id: UUID) {
        guard !isReadOnly, file.profileHooks.contains(where: { $0.id == id }) else {
            return
        }
        file.profileHooks.removeAll { $0.id == id }
        hooksChanged()
    }

    /// The hooks of a renamed profile follow it.
    func renameProfileHooks(from oldName: String, to newName: String) {
        guard !isReadOnly, file.profileHooks.contains(where: { $0.profileName == oldName }) else {
            return
        }
        file.profileHooks = ProfileHooks.renaming(file.profileHooks, from: oldName, to: newName)
        hooksChanged()
    }

    /// The hooks of a deleted profile go with it.
    func removeProfileHooks(named name: String) {
        guard !isReadOnly, file.profileHooks.contains(where: { $0.profileName == name }) else {
            return
        }
        file.profileHooks = ProfileHooks.removing(file.profileHooks, profileName: name)
        hooksChanged()
    }

    private func hooksChanged() {
        file = file.validated()
        profileHooks = file.profileHooks
        save()
    }

    // MARK: Script widgets

    /// The script a script widget runs, or `nil` while none is chosen.
    func widgetScript(for id: UUID) -> String? {
        widgetScripts[id.uuidString]
    }

    /// Binds a script widget to a script of the scripts folder, or removes the binding with
    /// `nil`. Only a name that is listed in the folder is bound, and at most
    /// ``WidgetDefinition/maximumCount`` widgets are. The binding is stored here, in the store of
    /// this Mac, and nowhere else: nothing from outside holzBar's own pane calls this, so no URL
    /// command, intent, import or shared profile sets one (T-42, T-43).
    ///
    /// Binding a script does not allow it: the gate still needs the user's approval of its exact
    /// content before it runs.
    ///
    /// - Parameters:
    ///   - name: The script's file name, or `nil` to remove the binding.
    ///   - id: The widget.
    ///   - liveWidgets: The widgets that exist, when the caller knows them. The bindings of other
    ///     widgets (a list that an import replaced) are dropped first, so a full store of stale
    ///     bindings never refuses the choice.
    func setWidgetScript(_ name: String?, for id: UUID, liveWidgets: Set<UUID>? = nil) {
        guard !isReadOnly else {
            return
        }
        if let name, !scripts.contains(where: { $0.name == name }) {
            return
        }
        guard let bindings = ScriptStoreFile.bindingWidgetScript(
            name,
            for: id,
            in: file.widgetScripts,
            liveWidgets: liveWidgets
        ) else {
            return
        }
        guard bindings != file.widgetScripts else {
            return
        }
        file.widgetScripts = bindings
        widgetScripts = bindings
        save()
    }

    /// Drops the bindings of widgets that are gone: only the widgets named here keep theirs.
    func keepWidgetScripts(for ids: Set<UUID>) {
        let kept = ScriptStoreFile.widgetScripts(file.widgetScripts, keeping: ids)
        guard !isReadOnly, kept.count != file.widgetScripts.count else {
            return
        }
        file.widgetScripts = kept
        widgetScripts = kept
        save()
    }

    // MARK: Folder in Finder

    func openFolder() {
        refresh()
        NSWorkspace.shared.open(folderURL)
    }

    // MARK: Files

    /// What reading a small file found.
    private enum ReadResult {
        /// Nothing is there.
        case missing
        /// It was read (or its type or size looked at) and it is not a store: a link, a pipe, a
        /// folder or a file that is too large.
        case notAStore
        /// It could not be opened or read for a reason that may pass.
        case unavailable
        case data(Data)
    }

    /// Reads a regular file of at most `maximumSize` bytes through one descriptor opened without
    /// following a link. A link, a pipe, a folder or a larger file is not a store; a failure to
    /// open or to read is only unavailable.
    private static func readRegularFile(at url: URL, maximumSize: Int) -> ReadResult {
        let descriptor = open(url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch ScriptFileOpenFailure(errno: errno) {
            case .missing: return .missing
            case .notAStore: return .notAStore
            case .unavailable: return .unavailable
            }
        }
        defer {
            close(descriptor)
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            return .unavailable
        }
        guard status.st_mode & S_IFMT == S_IFREG, Int(status.st_size) <= maximumSize else {
            return .notAStore
        }
        guard let data = read(from: descriptor, upTo: maximumSize + 1) else {
            return .unavailable
        }
        return data.count <= maximumSize ? .data(data) : .notAStore
    }

    /// Reads up to `limit` bytes from a descriptor, or `nil` on an error.
    private static func read(from descriptor: Int32, upTo limit: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while data.count < limit {
            let wanted = min(buffer.count, limit - data.count)
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, wanted) }
            if count < 0 {
                if errno == EINTR {
                    continue
                }
                return nil
            }
            if count == 0 {
                break
            }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }

    /// Writes `Scripts.json`, sealed when it holds approvals: to a new temporary file that is
    /// created with mode 0600 in the holzBar folder (mode 0700), then moved over the old file
    /// with `rename`, so the store is never half written and never readable by others, not even
    /// for a moment (T-31). Never while the store is read-only.
    ///
    /// - Returns: `true` when the file on disk now holds the store; `false` when the store is
    ///   read-only or the write failed (``saveFailed``).
    @discardableResult
    private func save() -> Bool {
        guard !isReadOnly else {
            return false
        }
        guard var data = file.encoded() else {
            logger.error("The script store is too large to save")
            saveFailed = true
            return false
        }
        // Without approvals there is nothing a seal protects, so the keychain is not needed.
        if !file.approvals.isEmpty, let sealKey, let sealed = ScriptStoreSeal.sealed(data, key: sealKey) {
            data = sealed
        }
        let folder = Self.storeFile.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: folder,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let temporary = folder
                .appending(path: "Scripts.json.\(UUID().uuidString).tmp", directoryHint: .notDirectory)
                .path(percentEncoded: false)
            let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            var isComplete = false
            defer {
                close(descriptor)
                if !isComplete {
                    unlink(temporary)
                }
            }
            try data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let written = Darwin.write(descriptor, bytes.baseAddress.map { $0 + offset }, bytes.count - offset)
                    if written < 0 {
                        if errno == EINTR {
                            continue
                        }
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    offset += written
                }
            }
            guard fsync(descriptor) == 0, rename(temporary, Self.storeFile.path(percentEncoded: false)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            isComplete = true
            saveFailed = false
            return true
        } catch {
            logger.error("Could not save the script store: \(error.localizedDescription, privacy: .private)")
            saveFailed = true
            return false
        }
    }
}
