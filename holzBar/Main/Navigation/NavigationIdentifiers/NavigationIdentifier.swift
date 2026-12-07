//
//  NavigationIdentifier.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// A type that represents an identifier for a navigation destination.
nonisolated protocol NavigationIdentifier: CaseIterable, Hashable, Identifiable, RawRepresentable {
    /// An icon for the identifier's navigation destination.
    @MainActor var iconResource: IconResource { get }

    /// A localized description for the identifier's navigation destination.
    var localized: LocalizedStringKey { get }
}

nonisolated extension NavigationIdentifier where ID == Int {
    var id: Int { hashValue }
}

nonisolated extension NavigationIdentifier where RawValue == String {
    var localized: LocalizedStringKey { LocalizedStringKey(rawValue) }
}
