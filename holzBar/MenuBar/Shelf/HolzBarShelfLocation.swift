//
//  HolzBarShelfLocation.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// Locations where the holzBar Shelf can appear.
enum HolzBarShelfLocation: Int, CaseIterable, Identifiable {
    /// The holzBar Shelf will appear in different locations based on context.
    case dynamic = 0

    /// The holzBar Shelf will appear centered below the mouse pointer.
    case mousePointer = 1

    /// The holzBar Shelf will appear centered below the holzBar icon.
    case holzBarIcon = 2

    /// The holzBar Shelf will appear at the right edge of the screen.
    case screenEdge = 3

    var id: Int { rawValue }

    /// Localized string key representation.
    var localized: LocalizedStringKey {
        switch self {
        case .dynamic: "Dynamic"
        case .mousePointer: "Mouse pointer"
        case .holzBarIcon: "holzBar icon"
        case .screenEdge: "Screen edge"
        }
    }
}
