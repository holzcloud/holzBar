//
//  MenuBarAppearanceSettingsPane.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

struct MenuBarAppearanceSettingsPane: View {
    var appearanceManager: MenuBarAppearanceManager

    var body: some View {
        SettingsPaneHost(.appearance) {
            MenuBarAppearanceEditor(appearanceManager: appearanceManager, location: .settings)
        }
    }
}
