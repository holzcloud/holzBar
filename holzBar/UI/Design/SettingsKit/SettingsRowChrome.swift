//
//  SettingsRowChrome.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

private nonisolated struct SettingsRowLeadingPaddingKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

private nonisolated struct SettingsParentIsOnKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// The leading padding of kit rows; `nil` means the row padding. Sub rows and a module row's
    /// open area raise it, and the raises add up.
    nonisolated var settingsRowLeadingPadding: CGFloat? {
        get { self[SettingsRowLeadingPaddingKey.self] }
        set { self[SettingsRowLeadingPaddingKey.self] = newValue }
    }

    /// False inside a dependent row whose parent switch is off; the rows then dim and disable
    /// their controls.
    nonisolated var settingsParentIsOn: Bool {
        get { self[SettingsParentIsOnKey.self] }
        set { self[SettingsParentIsOnKey.self] = newValue }
    }
}

/// The chrome of one row of a settings group: the hairline above it, the paddings,
/// the minimum height and the leading inset. The hairline is part of the layout, not an overlay,
/// and the group pulls the first one out of view.
struct SettingsRowChrome: ViewModifier {
    /// The id of the catalogue entry the row shows: it is the row's scroll id and the key of its
    /// highlight after a found setting led to it.
    let entryID: String?
    let minHeight: CGFloat
    let verticalPadding: CGFloat
    let trailingPadding: CGFloat

    @Environment(\.settingsRowLeadingPadding) private var leadingPadding
    @Environment(\.colorScheme) private var colorScheme
    @Environment(SettingsSearchModel.self) private var search: SettingsSearchModel?

    /// Whether the row is the one a found setting led to, for the moment its highlight shows.
    private var isHighlighted: Bool {
        entryID != nil && search?.highlightedEntry == entryID
    }

    private var highlightOpacity: Double {
        colorScheme == .dark
            ? HolzBarTheme.SettingsKit.accentFillDark
            : HolzBarTheme.SettingsKit.accentFillLight
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let row = VStack(spacing: 0) {
            Rectangle()
                .fill(HolzBarTheme.Palette.stroke)
                .frame(height: HolzBarTheme.Spacing.hairline)
                .accessibilityHidden(true)
            content
                .padding(.vertical, verticalPadding)
                .padding(.leading, leadingPadding ?? HolzBarTheme.SettingsKit.rowPaddingHorizontal)
                .padding(.trailing, trailingPadding)
                .frame(minHeight: minHeight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    // Below the hairline and inside the group's clip; opacity, not presence, so a
                    // change inside an animation fades.
                    HolzBarTheme.Palette.accent
                        .opacity(isHighlighted ? highlightOpacity : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        }
        if let entryID {
            row.id(entryID)
        } else {
            row
        }
    }
}

extension View {
    /// Makes any content one row of a settings group: the hairline above it, the paddings, the
    /// minimum height and the leading inset of sub rows and open areas. Panes use it only for
    /// content no kit row expresses; content inside a group that does not use it loses its top
    /// point to the group's first-hairline clip.
    func settingsRowChrome(
        entryID: String? = nil,
        minHeight: CGFloat = HolzBarTheme.SettingsKit.rowMinHeight,
        verticalPadding: CGFloat = HolzBarTheme.SettingsKit.rowPaddingVertical,
        trailingPadding: CGFloat = HolzBarTheme.SettingsKit.rowPaddingHorizontal
    ) -> some View {
        modifier(SettingsRowChrome(
            entryID: entryID,
            minHeight: minHeight,
            verticalPadding: verticalPadding,
            trailingPadding: trailingPadding
        ))
    }
}

/// Starts the rows inside further in: adds the sub row inset to whatever the leading
/// padding is, so nested insets add up. Every kit row, the module row and the picture card row
/// honour it.
private struct SettingsSubRowModifier: ViewModifier {
    @Environment(\.settingsRowLeadingPadding) private var current

    func body(content: Content) -> some View {
        content.environment(
            \.settingsRowLeadingPadding,
            (current ?? HolzBarTheme.SettingsKit.rowPaddingHorizontal) + HolzBarTheme.SettingsKit.subRowInset
        )
    }
}

/// Makes the rows inside depend on a parent switch: while it is off they stay visible at
/// reduced opacity with only their controls disabled. A row inside two dependencies is off when
/// either parent is. Every kit row, the module row and the picture card row honour it.
private struct SettingsDependentModifier: ViewModifier {
    let parentIsOn: Bool

    @Environment(\.settingsParentIsOn) private var current

    func body(content: Content) -> some View {
        content.environment(\.settingsParentIsOn, current && parentIsOn)
    }
}

extension View {
    /// Starts this row or block 18 pt further in, like a sub row of a setting.
    func settingsSubRow() -> some View {
        modifier(SettingsSubRowModifier())
    }

    /// Dims this row or block and disables its controls while `parentIsOn` is false.
    func settingsDependent(on parentIsOn: Bool) -> some View {
        modifier(SettingsDependentModifier(parentIsOn: parentIsOn))
    }
}
