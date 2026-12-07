//
//  Logging.swift
//  Shared
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import OSLog

nonisolated extension Logger {
    private static let subsystem = Bundle.main.bundleIdentifier ?? ""

    /// Creates a logger using the specified category.
    init(category: String) {
        self.init(subsystem: Self.subsystem, category: category)
    }
}

// MARK: - Shared Loggers

nonisolated extension Logger {
    /// The default logger.
    static let `default` = Logger(.default)

    /// The logger for hotkey operations.
    static let hotkeys = Logger(category: "Hotkeys")

    /// The logger for serialization operations.
    static let serialization = Logger(category: "Serialization")
}
