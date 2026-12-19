//
//  ReadoutStatusRowsView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AppKit
import SwiftUI

/// The status rows under the tiles of the System readouts tab: the sound input, which a click
/// switches when there is more than one, the kind of the network and, while its switch is on, the
/// Wi-Fi scan with its Scan button.
///
/// A row is a card in the hub's tile look with a symbol, a title, the Preview badge and the value.
/// The input's value is a button with a chevron when two or more inputs exist; it opens an inline
/// list in place (no system menu, which would take the pointer out of the island). Esc closes it
/// and the arrow keys move between rows. The hub is always dark, so the rows use fixed white tints.
struct ReadoutStatusRowsView: View {
    let runtime: SystemReadoutsRuntime

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Whether the input card shows the list of inputs.
    @State private var isInputListOpen = false

    /// The input row that has keyboard focus.
    @FocusState private var focusedInput: String?

    /// The height of one card (the row and the card's padding) and the space between cards, for
    /// the runtime to size the tab.
    static let cardHeight = Row.height + 2 * Double(HolzBarTheme.Spacing.xs)
    static let gap = Double(HolzBarTheme.Spacing.xxs)

    /// The sizes of a row: 28 pt high with a 28 pt symbol slot, and the picker's rows.
    private enum Row {
        static let height: Double = 28
        static let slot: CGFloat = 28
        static let inputRowHeight: CGFloat = 28
        static let symbolColumn: CGFloat = 24
        static let spinner: CGFloat = 16
        static let hoverAlpha = 0.07
        static let hoverRadius: CGFloat = 8
    }

    var body: some View {
        VStack(spacing: CGFloat(Self.gap)) {
            if runtime.showsInputRow {
                inputCard
            }
            if runtime.showsNetworkTypeRow {
                networkCard
            }
            if runtime.showsWiFiScan {
                scanCard
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    // MARK: Card

    /// The row's chrome: the hub's tile fill and hairline border around the content.
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(HolzBarTheme.Spacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                .white.opacity(reduceTransparency ? DesignTokens.Hub.tileFillAlphaOpaque : DesignTokens.Hub.tileFillAlpha),
                in: HolzBarTheme.shape(CGFloat(DesignTokens.Hub.tileRadius))
            )
            .overlay {
                HolzBarTheme.shape(CGFloat(DesignTokens.Hub.tileRadius))
                    .stroke(.white.opacity(DesignTokens.Hub.fileTileBorderAlpha), lineWidth: HolzBarTheme.Spacing.hairline)
            }
    }

    // MARK: Network

    /// The network row: a symbol of the kind, the title, the Preview badge and the kind in words, a
    /// dash until the first update. It is one element for VoiceOver.
    private var networkCard: some View {
        card {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Image(systemName: networkSymbol)
                    .font(HolzBarTheme.Hub.compactSymbolFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .frame(width: Row.slot, height: Row.slot)
                    .accessibilityHidden(true)
                Text("Network")
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .lineLimit(1)
                    .fixedSize()
                PreviewBadge()
                    .fixedSize()
                    .layoutPriority(1)
                Spacer(minLength: HolzBarTheme.Spacing.xs)
                networkTypeText
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(height: CGFloat(Row.height))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Network"))
        .accessibilityValue(networkTypeText)
    }

    private var networkSymbol: String {
        switch runtime.networkType {
        case .wifi: "wifi"
        case .ethernet: "cable.connector"
        case .offline: "wifi.slash"
        case .other, nil: "network"
        }
    }

    private var networkTypeText: Text {
        switch runtime.networkType {
        case .wifi: Text("Wi-Fi")
        case .ethernet: Text("Ethernet")
        case .other: Text("Other")
        case .offline: Text("No network")
        case nil: Text(verbatim: "–")
        }
    }

    // MARK: Wi-Fi scan

    /// The scan area: a row with the title, the Preview badge and the Scan button, and under it
    /// what the last scan brought, the permission line or the other answers. The names are shown as
    /// they are, one line each, cut at the end, and are never selectable.
    private var scanCard: some View {
        card {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Image(systemName: "wifi")
                    .font(HolzBarTheme.Hub.compactSymbolFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .frame(width: Row.slot, height: Row.slot)
                    .accessibilityHidden(true)
                Text("Wi-Fi networks")
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .lineLimit(1)
                    .fixedSize()
                PreviewBadge()
                    .fixedSize()
                    .layoutPriority(1)
                Spacer(minLength: HolzBarTheme.Spacing.xs)
                scanButton
            }
            .frame(height: CGFloat(Row.height))
            scanContent
        }
    }

    private var isScanning: Bool {
        runtime.wifiScan == .scanning
    }

    /// The Scan button, replaced by a spinner while a scan runs.
    @ViewBuilder
    private var scanButton: some View {
        if isScanning {
            ProgressView()
                .controlSize(.small)
                .frame(width: Row.spinner, height: Row.spinner)
                .accessibilityLabel(Text("Scanning"))
        } else {
            Button {
                runtime.startWiFiScan()
            } label: {
                Text("Scan")
                    .font(HolzBarTheme.Hub.pillFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .padding(.horizontal, HolzBarTheme.Spacing.xs)
                    .frame(minHeight: HolzBarTheme.Hub.pillHeight)
                    .background(HolzBarTheme.Hub.pillFill, in: Capsule())
                    .frame(minHeight: HolzBarTheme.minimumTargetSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var scanContent: some View {
        switch runtime.wifiScan {
        case .idle, .scanning:
            EmptyView()
        case .rows(let rows):
            if rows.isEmpty {
                scanNote(Text("No networks found"))
            } else {
                VStack(spacing: HolzBarTheme.Spacing.xxs) {
                    ForEach(rows) { row in
                        scanRow(row)
                    }
                }
                .padding(.bottom, HolzBarTheme.Spacing.xxs)
            }
        case .needsPermission:
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Text("Needs Location Services")
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .lineLimit(1)
                Spacer(minLength: HolzBarTheme.Spacing.xs)
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Text("Open Location Settings")
                        .font(HolzBarTheme.Hub.pillFont)
                        .foregroundStyle(HolzBarTheme.Hub.pillText)
                        .lineLimit(1)
                        .padding(.horizontal, HolzBarTheme.Spacing.xs)
                        .frame(minHeight: HolzBarTheme.Hub.pillHeight)
                        .background(HolzBarTheme.Hub.pillFill, in: Capsule())
                        .frame(minHeight: HolzBarTheme.minimumTargetSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, HolzBarTheme.Spacing.xxs)
        case .unavailable:
            scanNote(Text("Wi-Fi is not available on this Mac"))
        }
    }

    private func scanNote(_ text: Text) -> some View {
        text
            .font(HolzBarTheme.Typography.callout)
            .foregroundStyle(HolzBarTheme.Hub.neutral)
            .lineLimit(1)
            .padding(.horizontal, HolzBarTheme.Spacing.xxs)
            .padding(.bottom, HolzBarTheme.Spacing.xxs)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One network: its signal as bars, its name or "Hidden network". One element for VoiceOver
    /// that reads the name and the signal.
    private func scanRow(_ row: WiFiScanRow) -> some View {
        HStack(spacing: HolzBarTheme.Spacing.xs) {
            Image(systemName: "cellularbars", variableValue: Double(row.bars) / 4)
                .font(HolzBarTheme.Hub.compactSymbolFont)
                .foregroundStyle(HolzBarTheme.Hub.pillText)
                .frame(width: Row.symbolColumn)
                .accessibilityHidden(true)
            if let name = row.name {
                Text(verbatim: name)
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text("Hidden network")
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, HolzBarTheme.Spacing.xxs)
        .frame(maxWidth: .infinity, minHeight: Row.inputRowHeight, maxHeight: Row.inputRowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.name.map { Text(verbatim: $0) } ?? Text("Hidden network"))
        .accessibilityValue(Text("Signal strength: \(row.bars) of 4"))
    }

    // MARK: Input

    private var offersInputPicker: Bool {
        AudioInputList.offersPicker(runtime.inputRows)
    }

    private var inputCard: some View {
        card {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Image(systemName: "mic")
                    .font(HolzBarTheme.Hub.compactSymbolFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .frame(width: Row.slot, height: Row.slot)
                    .accessibilityHidden(true)
                Text("Input")
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .lineLimit(1)
                    .fixedSize()
                PreviewBadge()
                    .fixedSize()
                    .layoutPriority(1)
                Spacer(minLength: HolzBarTheme.Spacing.xs)
                inputValue
            }
            .frame(height: CGFloat(Row.height))
            if offersInputPicker, isInputListOpen {
                inputList
            }
        }
        .onChange(of: runtime.inputSwitch) { _, new in
            // The list stays open while a choice is being confirmed, so the spinner is seen, and
            // closes when the system has settled it.
            if new == nil {
                isInputListOpen = false
            }
        }
        .onChange(of: offersInputPicker) { _, offers in
            if !offers {
                isInputListOpen = false
            }
        }
    }

    /// The current input's name: plain text with one input, else a button with a chevron that
    /// opens the list. The name truncates first.
    @ViewBuilder
    private var inputValue: some View {
        let name = runtime.inputName ?? String(localized: "No input device")
        if offersInputPicker {
            Button {
                isInputListOpen.toggle()
                if isInputListOpen {
                    focusedInput = runtime.inputRows.first(where: \.isCurrent)?.id ?? runtime.inputRows.first?.id
                }
            } label: {
                HStack(spacing: HolzBarTheme.Spacing.xxs) {
                    Text(verbatim: name)
                        .font(HolzBarTheme.Typography.callout)
                        .foregroundStyle(HolzBarTheme.Hub.neutral)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(HolzBarTheme.Hub.chevronFont)
                        .foregroundStyle(HolzBarTheme.Hub.neutral)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                .frame(minHeight: HolzBarTheme.minimumTargetSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Sound input"))
            .accessibilityValue(Text(verbatim: name))
        } else {
            Text(verbatim: name)
                .font(HolzBarTheme.Typography.callout)
                .foregroundStyle(HolzBarTheme.Hub.neutral)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    /// The inline list of inputs, in place on the card: no system menu and no glass. Esc collapses
    /// it, the arrow keys move between rows.
    private var inputList: some View {
        VStack(spacing: HolzBarTheme.Spacing.xxs) {
            ForEach(runtime.inputRows) { row in
                inputRow(row)
            }
        }
        .padding(.bottom, HolzBarTheme.Spacing.xxs)
        .onKeyPress(.escape) {
            isInputListOpen = false
            return .handled
        }
        .onKeyPress(.downArrow) { moveInputFocus(1) }
        .onKeyPress(.upArrow) { moveInputFocus(-1) }
    }

    /// One row of the list: the transport symbol, the device's name and, on the right, a checkmark
    /// on the default input or a spinner on the input being switched to.
    private func inputRow(_ row: AudioInputRow) -> some View {
        let isSwitching = runtime.inputSwitch?.targetUID == row.id && !row.isCurrent
        return Button {
            runtime.selectInput(uid: row.id)
            if runtime.inputSwitch == nil {
                isInputListOpen = false
            }
        } label: {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Image(systemName: row.symbol)
                    .font(HolzBarTheme.Hub.compactSymbolFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .frame(width: Row.symbolColumn)
                    .accessibilityHidden(true)
                Text(verbatim: row.name)
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if isSwitching {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: Row.spinner, height: Row.spinner)
                        .accessibilityLabel(Text("Switching"))
                } else if row.isCurrent {
                    Image(systemName: "checkmark")
                        .font(HolzBarTheme.Hub.checkmarkFont)
                        .foregroundStyle(HolzBarTheme.Hub.pillText)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, HolzBarTheme.Spacing.xxs)
            .frame(maxWidth: .infinity, minHeight: Row.inputRowHeight, maxHeight: Row.inputRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(InputRowButtonStyle(isFocused: focusedInput == row.id))
        .focused($focusedInput, equals: row.id)
        .focusEffectDisabled()
        .accessibilityLabel(Text(verbatim: row.name))
        .accessibilityAddTraits(row.isCurrent ? .isSelected : [])
    }

    /// Moves the keyboard focus to the next or previous row of the list.
    private func moveInputFocus(_ offset: Int) -> KeyPress.Result {
        let ids = runtime.inputRows.map(\.id)
        guard !ids.isEmpty else {
            return .ignored
        }
        let index = focusedInput.flatMap(ids.firstIndex(of:)) ?? (offset > 0 ? -1 : ids.count)
        focusedInput = ids[min(max(index + offset, 0), ids.count - 1)]
        return .handled
    }

    /// The row of the input list: plain on the card, white 7 % at radius 8 while the pointer is
    /// over it or it has keyboard focus.
    private struct InputRowButtonStyle: ButtonStyle {
        let isFocused: Bool
        @State private var isHovered = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(
                    .white.opacity(isHovered || isFocused || configuration.isPressed ? Row.hoverAlpha : 0),
                    in: HolzBarTheme.shape(Row.hoverRadius)
                )
                .onHover { isHovered = $0 }
        }
    }
}
