//
//  BetaBadge.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// A view that displays a badge indicating a beta feature.
struct BetaBadge: View {
    private var backgroundShape: some Shape {
        if #available(macOS 26.0, *) {
            Capsule(style: .continuous)
        } else {
            Capsule(style: .circular)
        }
    }

    var body: some View {
        Text("BETA")
            .font(HolzBarTheme.Typography.micro)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background {
                backgroundShape
                    .fill(.foreground.opacity(0.25))
            }
            .foregroundStyle(.green)
    }
}
