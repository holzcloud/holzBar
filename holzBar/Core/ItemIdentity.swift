//
//  ItemIdentity.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The identity holzBar stores for a menu bar item: a key that stays the same when the
/// item's title changes.
///
/// An item is known by its namespace (the bundle identifier of its app) and its title. Many
/// apps put a live value in the title — a count of unread mail, the date, a CPU load — so a
/// key built from the raw title changed with every update: the item counted as new and was
/// moved into the new-items section, and profiles and groups lost it. The key is built from
/// the title with its numbers replaced (``canonicalTitle(_:)``); apps whose titles change
/// beyond that are learned (``learnTitleChangingOwners(previous:current:excluding:)``) and
/// their items are keyed by their position among the app's items. Several items of one app
/// with the same canonical title are told apart by a number.
///
/// Keys stored by earlier versions (`namespace:title`) still match through
/// ``storedKey(_:titleChangingOwners:)``.
nonisolated enum ItemIdentity {
    /// One item, as read from the bar: its namespace and its title.
    typealias Item = (namespace: String, title: String)

    /// Returns `title` without the parts that change while the item stays the same.
    ///
    /// The result is stored inside keys (sections, profiles, groups, rules, hotkeys, settings
    /// files), so its format must never change:
    ///
    /// 1. A title of several lines is known by its first line, trimmed of spaces and tabs
    ///    (`OneDrive - Personal\nSyncing 3 files` → `OneDrive - Personal`). An empty first
    ///    line leaves the whole title to the next steps.
    /// 2. A pinned Control Center control is known by its title without the instance UUID
    ///    (``ControlCenterControl/identityTitle(_:)``); its digits stay.
    /// 3. An identifier (``isIdentifier(_:)``: an autosave name such as `Item-0` or a bundle-style
    ///    name) is kept as it is: its digits tell items apart and never change.
    /// 4. Every number becomes `#`: an optional sign right before it, its digits (any Unicode
    ///    digit) and at most one decimal part after `.` or `,` (`Mail 12` → `Mail #`,
    ///    `-3 °C` → `# °C`, `Ver 1.2.3` → `Ver #.#`).
    /// 5. A byte count after it becomes `# B`, a byte rate `# B/s`, whatever the prefix
    ///    (`1.5 MB/s` → `# B/s`, `3KB` → `# B`); lowercase prefixes are not units.
    static func canonicalTitle(_ title: String) -> String {
        let identity = firstLine(of: title) ?? title
        if ControlCenterControl.isPinnedControlTitle(identity) {
            return ControlCenterControl.identityTitle(identity)
        }
        if isIdentifier(identity) {
            return identity
        }
        return replacingByteUnits(in: replacingNumbers(in: identity))
    }

    /// Returns the namespaces whose item titles changed beyond their numbers between two
    /// reads of the bar.
    ///
    /// A namespace is learned when it has the same, non-zero number of items in both reads
    /// and the canonical titles of those items differ. Namespaces in `excluding` (holzBar's
    /// own) and UUID namespaces (system items whose namespace changes on every launch) are
    /// never learned.
    ///
    /// The callers pass holzBar's own namespace in `excluding` and must keep doing so:
    /// holzBar's items are tagged by their autosave names, which are identifiers and never
    /// live titles, so learning them would key them by position and break the keys of
    /// profiles and rules.
    static func learnTitleChangingOwners(previous: [Item], current: [Item], excluding: Set<String>) -> Set<String> {
        let previousTitles = canonicalTitlesByNamespace(previous)
        let currentTitles = canonicalTitlesByNamespace(current)
        var learned = Set<String>()
        for (namespace, titles) in currentTitles {
            guard
                !excluding.contains(namespace),
                UUID(uuidString: namespace) == nil,
                let previousTitles = previousTitles[namespace],
                !titles.isEmpty,
                previousTitles.count == titles.count,
                previousTitles.sorted() != titles.sorted(),
                !changesPlaceholder(from: previousTitles, to: titles)
            else {
                continue
            }
            learned.insert(namespace)
        }
        return learned
    }

    /// Apps keyed by position from the start, because the learner cannot see their change.
    ///
    /// Each has one menu bar item whose whole title is an unread count:
    /// - QQ (`com.tencent.qq`): the item alternates between the launch placeholder `Item-0`
    ///   and a badge such as `99+`, a change the placeholder rule refuses to learn.
    /// - WeChat (`com.tencent.xinWeChat`): the title is only the count, and empty without one.
    ///
    /// The values are the apps' bundle identifiers as the Mac App Store lists them, with their
    /// exact case: they must equal the namespace holzBar reads for the item.
    static let knownTitleChangingOwners: Set<String> = [
        "com.tencent.qq",
        "com.tencent.xinWeChat",
    ]

    /// The apps keyed by position: the ones learned on this Mac and the known ones
    /// (``knownTitleChangingOwners``).
    static func titleChangingOwners(learned: Set<String>) -> Set<String> {
        learned.union(knownTitleChangingOwners)
    }

    /// Returns the key of each item, in the order of `items` (the bar's order, left to right).
    ///
    /// - The items of a namespace in `titleChangingOwners` are keyed by their position among
    ///   that namespace's items: `namespace:#1`, `namespace:#2`, …
    /// - Every other item is keyed `namespace:canonical title`; a second item of the same
    ///   namespace with the same canonical title gets `:2`, a third `:3`, and so on.
    static func keys(for items: [Item], titleChangingOwners: Set<String>) -> [String] {
        var positions = [String: Int]()
        var occurrences = [String: Int]()
        return items.map { item in
            if titleChangingOwners.contains(item.namespace) {
                let position = positions[item.namespace, default: 0] + 1
                positions[item.namespace] = position
                return "\(item.namespace):#\(position)"
            }
            let base = baseKey(namespace: item.namespace, canonicalTitle: canonicalTitle(item.title))
            let occurrence = occurrences[base, default: 0] + 1
            occurrences[base] = occurrence
            return occurrence == 1 ? base : "\(base):\(occurrence)"
        }
    }

    /// Returns the key a stored key matches today.
    ///
    /// Earlier versions stored `namespace:raw title`; such a key is canonicalised, and for a
    /// namespace in `titleChangingOwners` it matches the app's first item. Keys this version
    /// stored are returned unchanged, including `namespace:2`, `namespace:3`, … of the later
    /// items of an app whose items have no title.
    static func storedKey(_ stored: String, titleChangingOwners: Set<String>) -> String {
        guard let separator = stored.firstIndex(of: ":") else {
            // A namespace without a title.
            return titleChangingOwners.contains(stored) ? "\(stored):#1" : stored
        }
        let namespace = String(stored[..<separator])
        let title = String(stored[stored.index(after: separator)...])
        if titleChangingOwners.contains(namespace) {
            if title.wholeMatch(of: /#\d+/) != nil {
                return stored
            }
            return "\(namespace):#1"
        }
        // A key of this version for a later item without a title: `namespace:<occurrence>`,
        // which starts at 2 and has no leading zero. A raw title such as `0` or `01` is a
        // key of an earlier version and is canonicalised below.
        if title.wholeMatch(of: /[2-9]|[1-9]\d+/) != nil {
            return stored
        }
        // A key of the version before the first-line rule for a later item with a multi-line
        // title: `namespace:<canonical lines>:<occurrence>`, the lines without digits. The
        // occurrence goes onto the key of the first line, which is the item's key today; without
        // it, both items of the app would match the first one's key.
        if let match = multiLineOccurrence(of: title) {
            return "\(baseKey(namespace: namespace, canonicalTitle: canonicalTitle(match.lines))):\(match.occurrence)"
        }
        // A key of this version: a canonical title (no digits, or an identifier) with an
        // optional `:<occurrence>`.
        if let match = title.wholeMatch(of: /(.*):(\d+)/) {
            let base = String(match.1)
            if canonicalTitle(base) == base,
               !base.contains(where: \.isNumber) || isIdentifier(base) || ControlCenterControl.isPinnedControlTitle(base) {
                return stored
            }
        }
        return baseKey(namespace: namespace, canonicalTitle: canonicalTitle(title))
    }

    /// Returns the stored values keyed by the keys their stored keys match today
    /// (``storedKey(_:titleChangingOwners:)``).
    ///
    /// When several stored keys match one key (a key of an earlier read or version next to
    /// the current one), the value stored under exactly that key wins, else the one whose
    /// stored key sorts first, so the choice is the same on every launch.
    static func storedValues<Value>(_ stored: [String: Value], titleChangingOwners: Set<String>) -> [String: Value] {
        let keyMap = storedKeyMap(Array(stored.keys), titleChangingOwners: titleChangingOwners)
        var values = [String: Value]()
        for (storedKey, value) in stored.sorted(by: { $0.key < $1.key }) {
            let key = keyMap[storedKey] ?? Self.storedKey(storedKey, titleChangingOwners: titleChangingOwners)
            if storedKey == key || values[key] == nil {
                values[key] = value
            }
        }
        return values
    }

    /// The key each stored key matches today (``storedKey(_:titleChangingOwners:)``), for a whole
    /// stored set at once.
    ///
    /// Before the first-line rule, two items of one app whose titles differed only after the first
    /// line ("A\nB", "A\nC") were stored under different keys without an occurrence number. Today
    /// both have the first line's key and are told apart by position (`ns:A`, `ns:A:2`). So that
    /// both keep their values, such keys of one first line are numbered in sorted order, the first
    /// keeping the plain key and the others taking the next numbers no other stored key holds. The
    /// position on the bar is not stored, so the order is the best guess there is. Once a key of
    /// this version exists for the first line, the old keys are stale and nothing is numbered.
    static func storedKeyMap(_ stored: [String], titleChangingOwners: Set<String>) -> [String: String] {
        var result = [String: String]()
        var legacyGroups = [String: [String]]()
        for key in Set(stored) {
            let target = storedKey(key, titleChangingOwners: titleChangingOwners)
            if isUnnumberedMultiLineKey(key, matching: target) {
                legacyGroups[target, default: []].append(key)
            } else {
                result[key] = target
            }
        }
        let currentKeys = Set(result.filter { $0.key == $0.value }.keys)
        var used = Set(result.values)
        for (target, keys) in legacyGroups.sorted(by: { $0.key < $1.key }) {
            let ordered = keys.sorted()
            guard !currentKeys.contains(target) else {
                for key in ordered {
                    result[key] = target
                }
                continue
            }
            for (index, key) in ordered.enumerated() {
                if index == 0 {
                    result[key] = target
                    used.insert(target)
                    continue
                }
                var number = 2
                while used.contains("\(target):\(number)") {
                    number += 1
                }
                result[key] = "\(target):\(number)"
                used.insert("\(target):\(number)")
            }
        }
        return result
    }

    /// Whether `title` is the generic title macOS gives a status item that has no autosave
    /// name, or whose app has not finished launching: `Item-` and a number (`Item-0`, `Item-12`).
    ///
    /// AppKit names such items `Item-0`, `Item-1`, … in the order they are made.
    static func isPlaceholderTitle(_ title: String) -> Bool {
        let prefix = "Item-"
        guard title.hasPrefix(prefix) else {
            return false
        }
        let number = title.unicodeScalars.dropFirst(prefix.unicodeScalars.count)
        return !number.isEmpty && number.allSatisfy { ("0"..."9").contains($0) }
    }

    // MARK: Private

    /// Whether one app's titles changed to or from a launch placeholder between two reads.
    ///
    /// The titles are compared as multisets: a title that occurs a different number of times
    /// in the two reads came or went, and if any such title is a placeholder
    /// (``isPlaceholderTitle(_:)``), the change is the app finishing its launch, not a live
    /// title.
    private static func changesPlaceholder(from previous: [String], to current: [String]) -> Bool {
        var balance = [String: Int]()
        for title in previous {
            balance[title, default: 0] += 1
        }
        for title in current {
            balance[title, default: 0] -= 1
        }
        return balance.contains { $0.value != 0 && isPlaceholderTitle($0.key) }
    }

    /// The first line of a title of several lines, trimmed of horizontal whitespace, or `nil`
    /// when the title has one line or its first line is blank.
    private static func firstLine(of title: String) -> String? {
        guard let lineBreak = title.firstIndex(where: \.isNewline) else {
            return nil
        }
        let line = title[..<lineBreak].trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }

    /// Replaces every number in `title` by `#` (step 4 of ``canonicalTitle(_:)``).
    ///
    /// The title is scanned once from the left; each number found is the longest one starting
    /// there, so numbers never overlap.
    private static func replacingNumbers(in title: String) -> String {
        let characters = Array(title)
        var result = ""
        result.reserveCapacity(title.utf8.count)
        var index = 0
        while index < characters.count {
            if let end = endOfNumber(in: characters, from: index) {
                result.append("#")
                index = end
            } else {
                result.append(characters[index])
                index += 1
            }
        }
        return result
    }

    /// The index after the number that starts at `start`, or `nil` when none starts there.
    private static func endOfNumber(in characters: [Character], from start: Int) -> Int? {
        var index = start
        if characters[index] == "+" || characters[index] == "-" {
            index += 1
        }
        let digitsStart = index
        while index < characters.count, characters[index].isNumber {
            index += 1
        }
        guard index > digitsStart else {
            return nil
        }
        // One decimal part, only when a digit follows the separator.
        if index + 1 < characters.count,
           characters[index] == "." || characters[index] == ",",
           characters[index + 1].isNumber {
            index += 1
            while index < characters.count, characters[index].isNumber {
                index += 1
            }
        }
        return index
    }

    /// Replaces a byte count or rate after a `#` by `# B` or `# B/s` (step 5 of
    /// ``canonicalTitle(_:)``).
    private static func replacingByteUnits(in title: String) -> String {
        guard title.contains("#") else {
            return title
        }
        let characters = Array(title)
        var result = ""
        result.reserveCapacity(title.utf8.count)
        var index = 0
        while index < characters.count {
            guard characters[index] == "#", let unit = byteUnit(in: characters, after: index) else {
                result.append(characters[index])
                index += 1
                continue
            }
            result.append(unit.isRate ? "# B/s" : "# B")
            index = unit.end
        }
        return result
    }

    /// The byte unit after the `#` at `hash`: whitespace, an optional uppercase SI prefix,
    /// `B` or `b`, and `/s` for a rate. `end` is the index after the unit.
    private static func byteUnit(in characters: [Character], after hash: Int) -> (end: Int, isRate: Bool)? {
        var index = hash + 1
        while index < characters.count, characters[index].isWhitespace {
            index += 1
        }
        if index < characters.count, "KMGTPE".contains(characters[index]) {
            index += 1
        }
        guard index < characters.count, characters[index] == "B" || characters[index] == "b" else {
            return nil
        }
        index += 1
        if index + 1 < characters.count, characters[index] == "/", characters[index + 1] == "s" {
            return (index + 2, true)
        }
        return (index, false)
    }

    /// Whether a stored key is one of an earlier version for a multi-line title without an
    /// occurrence number, which today matches the first line's key `target`.
    private static func isUnnumberedMultiLineKey(_ stored: String, matching target: String) -> Bool {
        guard let separator = stored.firstIndex(of: ":"), stored != target, !target.contains(where: \.isNewline) else {
            return false
        }
        let title = String(stored[stored.index(after: separator)...])
        return title.contains(where: \.isNewline) && multiLineOccurrence(of: title) == nil
    }

    /// The lines and the occurrence of a stored title of the version before the first-line rule
    /// for a later item with a multi-line title (`<canonical lines>:<occurrence>`, the lines
    /// without digits, the occurrence 2 or more), or `nil`.
    private static func multiLineOccurrence(of title: String) -> (lines: String, occurrence: Substring)? {
        guard let match = title.wholeMatch(of: /(.*):([2-9]|[1-9]\d+)/.dotMatchesNewlines()),
              match.1.contains(where: \.isNewline),
              !match.1.contains(where: \.isNumber) else {
            return nil
        }
        return (String(match.1), match.2)
    }

    /// Whether `title` is an identifier: an ASCII letter followed only by ASCII letters, ASCII
    /// digits, `.`, `_` and `-` (`Item-0`, `com.apple.menuextra.clock`, `v1.2.3`).
    private static func isIdentifier(_ title: String) -> Bool {
        guard let first = title.unicodeScalars.first, first.isASCII, first.properties.isAlphabetic else {
            return false
        }
        return title.unicodeScalars.allSatisfy { scalar in
            guard scalar.isASCII else {
                return false
            }
            return scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || ".-_".unicodeScalars.contains(scalar)
        }
    }

    /// The key of an item without an occurrence number.
    private static func baseKey(namespace: String, canonicalTitle: String) -> String {
        canonicalTitle.isEmpty ? namespace : "\(namespace):\(canonicalTitle)"
    }

    /// The canonical titles of each namespace's items.
    private static func canonicalTitlesByNamespace(_ items: [Item]) -> [String: [String]] {
        items.reduce(into: [String: [String]]()) { result, item in
            result[item.namespace, default: []].append(canonicalTitle(item.title))
        }
    }
}
