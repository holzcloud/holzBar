//
//  KeyCombination.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Carbon.HIToolbox
import Cocoa
import OSLog

struct KeyCombination: Hashable {
    let key: KeyCode
    let modifiers: Modifiers

    /// The modifiers as symbols, such as "⌃⌥⇧⌘".
    var modifierSymbols: String {
        modifiers.symbolicValue
    }

    /// The name of the key, capitalized.
    var keyName: String {
        key.stringValue.capitalized
    }

    /// A string representation for the key combination suitable
    /// for display.
    var displayValue: String {
        modifierSymbols + " " + keyName
    }

    /// Returns a Boolean value that indicates whether this key
    /// combination is reserved for system use.
    var isSystemReserved: Bool {
        getSystemReservedKeyCombinations().contains(self)
    }

    /// The combinations the system reserves, as the pairs `[key, modifiers]` that
    /// ``HotkeyStorage`` stores, for a check that cannot touch this type from another isolation.
    static func systemReservedPairs() -> Set<[Int]> {
        Set(getSystemReservedKeyCombinations().map { [$0.key.rawValue, $0.modifiers.rawValue] })
    }

    init(key: KeyCode, modifiers: Modifiers) {
        self.key = key
        self.modifiers = modifiers
    }

    init(event: NSEvent) {
        let key = KeyCode(rawValue: Int(event.keyCode))
        let modifiers = Modifiers(nsEventFlags: event.modifierFlags)
        self.init(key: key, modifiers: modifiers)
    }
}

private func getSystemReservedKeyCombinations() -> [KeyCombination] {
    var symbolicHotkeys: Unmanaged<CFArray>?
    let status = CopySymbolicHotKeys(&symbolicHotkeys)

    guard status == noErr else {
        Logger.hotkeys.error("CopySymbolicHotKeys returned invalid status: \(status, privacy: .public)")
        return []
    }
    guard let reservedHotkeys = symbolicHotkeys?.takeRetainedValue() as? [[String: Any]] else {
        Logger.hotkeys.error("Failed to retrieve symbolic hotkeys")
        return []
    }

    return reservedHotkeys.compactMap { hotkey in
        guard
            hotkey[kHISymbolicHotKeyEnabled] as? Bool == true,
            let keyCode = hotkey[kHISymbolicHotKeyCode] as? Int,
            let modifiers = hotkey[kHISymbolicHotKeyModifiers] as? Int
        else {
            return nil
        }
        return KeyCombination(
            key: KeyCode(rawValue: keyCode),
            modifiers: Modifiers(carbonFlags: modifiers)
        )
    }
}

// MARK: KeyCombination: Codable
extension KeyCombination: Codable {
    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        guard container.count == 2 else {
            let description = "Expected 2 encoded values, found \(container.count ?? 0)"
            throw DecodingError.dataCorruptedError(in: container, debugDescription: description)
        }
        let key = try container.decode(Int.self)
        let modifiers = try container.decode(Int.self)
        // Anything can write holzBar's preferences; a key code out of range trapped in the
        // conversions for the system at every launch (jordanbaird/Ice#985).
        guard HotkeyStorage.isValid(key: key, modifiers: modifiers) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Key code \(key) or modifiers \(modifiers) cannot be a hotkey"
            )
        }
        self.key = KeyCode(rawValue: key)
        self.modifiers = Modifiers(rawValue: modifiers)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(key.rawValue)
        try container.encode(modifiers.rawValue)
    }
}
