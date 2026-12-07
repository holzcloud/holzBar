//
//  DisplayControlsBodyView.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI

/// The Display controls tab: the volume of the Mac's sound output on top, then one card for each
/// display, the one the hub opened on first: a brightness slider for a display macOS can change,
/// a slider for each control of an external monitor that answers DDC/CI, or, while the External
/// monitors setting is off, a hint with a button that opens the setting.
///
/// The row follows the concept's slider row: a 28 pt slot with a 16 pt symbol, the name, the
/// system slider and the value in a 44 pt column. The hub is always dark, so the row uses fixed
/// white tints. Nothing here repeats: the state is read when the tab appears and the runtime
/// reads it again when the hub opens.
struct DisplayControlsBodyView: View {
    let runtime: DisplayControlsRuntime
    let host: any HubHost

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    /// Whether the volume card shows the list of outputs.
    @State private var isOutputListOpen = false

    /// The output row that has keyboard focus.
    @FocusState private var focusedOutput: String?

    var body: some View {
        ScrollView {
            VStack(spacing: Row.gap) {
                volumeRow
                displayCards
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            runtime.refresh()
        }
    }

    /// The sizes of the slider row.
    private enum Row {
        static let height: CGFloat = 36
        static let slot: CGFloat = 28
        static let valueWidth: CGFloat = 44
        static let gap = HolzBarTheme.Spacing.xxs
        static let disabledOpacity = 0.4
        /// The dim slider moves by 5 percent for VoiceOver and the arrow keys.
        static let dimStep = 0.05
        /// The picker's rows: 28 pt high, 4 pt apart, a 24 pt symbol column, a 16 pt spinner.
        static let outputRowHeight: CGFloat = 28
        static let outputSymbolColumn: CGFloat = 24
        static let outputSpinner: CGFloat = 16
        static let outputHoverAlpha = 0.07
        static let outputHoverRadius: CGFloat = 8
    }

    /// Whether the output has a volume the app can show and set.
    private var isAvailable: Bool {
        runtime.plan != .unsupported && runtime.volume != nil
    }

    /// The display cards in the tab's order: an external monitor's card where the module controls
    /// it over DDC, else the display's brightness row; a sentence when the brightness part is
    /// unavailable, nothing for a display while the Brightness setting is off.
    @ViewBuilder
    private var displayCards: some View {
        if runtime.showsBrightness, !runtime.gate.isAvailable {
            card {
                Text("Brightness is not available on this Mac")
                    .font(HolzBarTheme.Typography.caption)
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
            }
        }
        ForEach(runtime.displayOrder, id: \.self) { id in
            if let monitor = runtime.externals.first(where: { $0.id == id }) {
                externalCard(monitor)
            } else if runtime.showsBrightness, runtime.gate.isAvailable,
                      let display = runtime.displays.first(where: { $0.id == id }) {
                brightnessRow(display)
            }
        }
    }

    /// An external monitor's card: a header with its name, then the rows
    /// of the controls it reported. The rows carry no visible name; the symbol says which control
    /// it is and the name is the accessibility label and the tooltip. The card is one group that
    /// VoiceOver reads as the monitor's name.
    private func externalCard(_ monitor: DisplayControlsRuntime.ExternalMonitor) -> some View {
        card {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Text(verbatim: monitor.name)
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if monitor.showsReadingIndicator {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("Reading this display"))
                }
            }
            .frame(height: Row.slot)
            switch monitor.state {
            case .reading, .ready:
                ForEach(DDCCapabilities.rows(confirmed: Set(monitor.values.keys)), id: \.self) { control in
                    externalRow(control, monitor: monitor)
                }
            case .doesNotAnswer:
                caption(Text("This display does not answer DDC. Turn on DDC/CI in the display's own menu."))
            case .notPaired, .indistinguishable:
                caption(Text("macOS cannot change this display from here"))
            case .unavailable:
                caption(unavailableText)
            case .switchedOff:
                caption(Text("Turn on External monitors in Settings to control this display"))
                openSettingsButton
            }
            if runtime.offersDimming(monitor) {
                dimRow(monitor)
            }
        }
        .accessibilityLabel(Text(verbatim: monitor.name))
    }

    /// The dim row, the card's last row: the 28 pt slot with the dim symbol, the slider from 0 to
    /// the floor, the value in the 44 pt column, the reset button (enabled above 0 percent) and
    /// the Preview badge 8 pt after it. It carries no visible name; the accessibility label names
    /// the monitor. The value shown is the value set: there is nothing to read back.
    @ViewBuilder
    private func dimRow(_ monitor: DisplayControlsRuntime.ExternalMonitor) -> some View {
        if let dimmer = runtime.softwareDimmer {
            let shown = dimmer.level(for: monitor.id)
            // A layer that cannot be put on its display is paused, never silently gone.
            let isPaused = shown > 0 && !dimmer.isPlaced(monitor.id)
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Image(systemName: "sun.min.fill")
                    .font(HolzBarTheme.Hub.compactSymbolFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .frame(width: Row.slot, height: Row.slot)
                    .help(Text("Dims this display with a dark layer. It can show in screenshots."))
                    .accessibilityHidden(true)
                Slider(value: dimLevel(dimmer, monitor: monitor), in: 0...SoftwareDimming.maximum)
                    .tint(HolzBarTheme.Palette.accent)
                    .disabled(isPaused)
                    .opacity(isPaused ? Row.disabledOpacity : 1)
                    .accessibilityLabel(Text("Dim, \(monitor.name)"))
                    .accessibilityValue(Text("\(DisplayControlsLevel.percent(shown)) percent"))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: stepDim(1, dimmer, monitor)
                        case .decrement: stepDim(-1, dimmer, monitor)
                        @unknown default: break
                        }
                    }
                    .onKeyPress(.leftArrow) { stepDimKey(-1, dimmer, monitor) }
                    .onKeyPress(.downArrow) { stepDimKey(-1, dimmer, monitor) }
                    .onKeyPress(.rightArrow) { stepDimKey(1, dimmer, monitor) }
                    .onKeyPress(.upArrow) { stepDimKey(1, dimmer, monitor) }
                Text(verbatim: "\(DisplayControlsLevel.percent(shown)) %")
                    .font(HolzBarTheme.Typography.mono.monospacedDigit())
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .frame(width: Row.valueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
                Button {
                    dimmer.reset(monitor.id)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(HolzBarTheme.Hub.resetSymbolFont)
                        .foregroundStyle(HolzBarTheme.Hub.neutral)
                        .frame(width: HolzBarTheme.minimumTargetSize, height: HolzBarTheme.minimumTargetSize)
                        .frame(width: Row.slot, height: Row.slot)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(shown <= 0)
                .accessibilityLabel(Text("Reset dimming"))
                PreviewBadge()
                    .fixedSize()
                    .layoutPriority(1)
            }
            .frame(height: Row.height)
            if isPaused {
                caption(Text("Dimming is paused until this display is available again"))
            }
        }
    }

    /// The dim slider's value: the level set, set through the dimmer.
    private func dimLevel(_ dimmer: SoftwareDimmer, monitor: DisplayControlsRuntime.ExternalMonitor) -> Binding<Double> {
        Binding(
            get: { dimmer.level(for: monitor.id) },
            set: { dimmer.setLevel($0, for: monitor.id) }
        )
    }

    /// Moves the dim level by 5 percent steps, held between 0 and the floor.
    private func stepDim(_ steps: Int, _ dimmer: SoftwareDimmer, _ monitor: DisplayControlsRuntime.ExternalMonitor) {
        let moved = dimmer.level(for: monitor.id) + Double(steps) * Row.dimStep
        // Rounded to two decimals so that many steps in a row do not drift.
        dimmer.setLevel((moved * 100).rounded() / 100, for: monitor.id)
    }

    /// An arrow key steps the dim level by 5 percent when its slider has focus.
    private func stepDimKey(
        _ steps: Int,
        _ dimmer: SoftwareDimmer,
        _ monitor: DisplayControlsRuntime.ExternalMonitor
    ) -> KeyPress.Result {
        stepDim(steps, dimmer, monitor)
        return .handled
    }

    /// The line of a card while the external part is unavailable. Only a part that switched itself
    /// off after repeated failures asks for a restart, which starts it afresh; where this Mac or
    /// its macOS cannot run it at all, a restart cannot help, so the line only says so.
    private var unavailableText: Text {
        if runtime.ddcGate.state == .unavailable(.failedRepeatedly) {
            return Text("External monitor control is not available on this Mac. Restart holzBar to try again.")
        }
        return Text("External monitor control is not available on this Mac")
    }

    /// The row of one confirmed control of an external monitor. Brightness and contrast have a
    /// floor of 2 percent, so a slip cannot make the screen unreadable.
    @ViewBuilder
    private func externalRow(_ control: DDCControl, monitor: DisplayControlsRuntime.ExternalMonitor) -> some View {
        switch control {
        case .brightness:
            levelRow(
                symbol: "sun.max.fill",
                label: String(localized: "Brightness"),
                control: .brightness,
                monitor: monitor,
                range: DDCLevel.brightnessFloor...1
            )
        case .contrast:
            levelRow(
                symbol: "circle.lefthalf.filled",
                label: String(localized: "Contrast"),
                control: .contrast,
                monitor: monitor,
                range: DDCLevel.contrastFloor...1
            )
        case .volume:
            levelRow(
                symbol: "speaker.wave.2.fill",
                label: String(localized: "Volume"),
                control: .volume,
                monitor: monitor,
                range: 0...1,
                showsMute: DDCCapabilities.showsMute(confirmed: Set(monitor.values.keys))
            )
        case .mute:
            EmptyView()
        }
    }

    /// The mute button of an external monitor's volume row, in the 28 pt slot. The state is the
    /// symbol, never the colour; the button is selected for VoiceOver while the monitor is muted.
    /// While a survey runs the controls are disabled, as the sliders are, because the runtime
    /// sets nothing until the monitor has answered.
    private func externalMuteButton(_ monitor: DisplayControlsRuntime.ExternalMonitor) -> some View {
        let isMuted = runtime.isExternalMuted(display: monitor.id)
        return Button {
            runtime.setExternalMuted(!isMuted, display: monitor.id)
        } label: {
            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(HolzBarTheme.Hub.compactSymbolFont)
                .foregroundStyle(HolzBarTheme.Hub.pillText)
                .frame(width: Row.slot, height: Row.slot)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(monitor.state == .reading)
        .accessibilityLabel(isMuted ? Text("Unmute") : Text("Mute"))
        .accessibilityAddTraits(isMuted ? .isSelected : [])
    }

    /// The one line a card shows instead of rows: the state and, where there is one, its next
    /// step. It wraps, so a long translation never clips; a state is never shown by dimming alone.
    private func caption(_ text: Text) -> some View {
        text
            .font(HolzBarTheme.Typography.caption)
            .foregroundStyle(HolzBarTheme.Hub.neutral)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Row.slot + HolzBarTheme.Spacing.xs)
            .padding(.bottom, HolzBarTheme.Spacing.xxs)
    }

    /// The button of a switched-off card: the hub's pill, which closes the hub and opens the
    /// module's settings, where External monitors is. It changes no setting.
    private var openSettingsButton: some View {
        Button {
            host.openSettings(for: DisplayControlsRuntime.identifier)
        } label: {
            Text("Open Settings")
                .font(HolzBarTheme.Hub.pillFont)
                .foregroundStyle(HolzBarTheme.Hub.pillText)
                .padding(.horizontal, HolzBarTheme.Spacing.sm)
                .frame(height: HolzBarTheme.Hub.pillHeight)
                .background(HolzBarTheme.Hub.pillFill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.leading, Row.slot + HolzBarTheme.Spacing.xs)
        .padding(.bottom, HolzBarTheme.Spacing.xxs)
    }

    /// One level row of an external monitor: the control's symbol in the 28 pt slot (the mute
    /// button in the volume row of a monitor that reports mute), the slider and the value. The slider shows the level requested while it moves and the level the
    /// monitor reports afterwards.
    private func levelRow(
        symbol: String,
        label: String,
        control: DDCControl,
        monitor: DisplayControlsRuntime.ExternalMonitor,
        range: ClosedRange<Double>,
        showsMute: Bool = false
    ) -> some View {
        let shown = runtime.externalLevel(control: control, display: monitor.id) ?? range.lowerBound
        return HStack(spacing: HolzBarTheme.Spacing.xs) {
            if showsMute {
                externalMuteButton(monitor)
            } else {
                Image(systemName: symbol)
                    .font(HolzBarTheme.Hub.compactSymbolFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .frame(width: Row.slot, height: Row.slot)
                    .help(label)
                    .accessibilityHidden(true)
            }
            Slider(value: externalLevel(control: control, monitor: monitor, fallback: range.lowerBound), in: range)
                .tint(HolzBarTheme.Palette.accent)
                .disabled(monitor.state == .reading)
                .accessibilityLabel(Text(verbatim: "\(label), \(monitor.name)"))
                .accessibilityValue(Text("\(DisplayControlsLevel.percent(shown)) percent"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: runtime.adjustExternalLevel(by: 1, control: control, display: monitor.id)
                    case .decrement: runtime.adjustExternalLevel(by: -1, control: control, display: monitor.id)
                    @unknown default: break
                    }
                }
                .onKeyPress(.leftArrow) { stepExternal(-1, control: control, monitor: monitor) }
                .onKeyPress(.downArrow) { stepExternal(-1, control: control, monitor: monitor) }
                .onKeyPress(.rightArrow) { stepExternal(1, control: control, monitor: monitor) }
                .onKeyPress(.upArrow) { stepExternal(1, control: control, monitor: monitor) }
            Text(verbatim: "\(DisplayControlsLevel.percent(shown)) %")
                .font(HolzBarTheme.Typography.mono.monospacedDigit())
                .foregroundStyle(HolzBarTheme.Hub.neutral)
                .frame(width: Row.valueWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .frame(height: Row.height)
    }

    /// The slider's value: the level requested or reported, requested through the runtime.
    private func externalLevel(
        control: DDCControl,
        monitor: DisplayControlsRuntime.ExternalMonitor,
        fallback: Double
    ) -> Binding<Double> {
        Binding(
            get: { runtime.externalLevel(control: control, display: monitor.id) ?? fallback },
            set: { runtime.setExternalLevel($0, control: control, display: monitor.id) }
        )
    }

    /// An arrow key steps an external monitor's level by 5 percent when its slider has focus.
    private func stepExternal(
        _ steps: Int,
        control: DDCControl,
        monitor: DisplayControlsRuntime.ExternalMonitor
    ) -> KeyPress.Result {
        guard runtime.externalLevel(control: control, display: monitor.id) != nil else {
            return .ignored
        }
        runtime.adjustExternalLevel(by: steps, control: control, display: monitor.id)
        return .handled
    }

    /// One display's brightness: a slider where macOS can change it, a caption where it cannot.
    private func brightnessRow(_ display: DisplayControlsRuntime.DisplayBrightness) -> some View {
        let isAdjustable = display.canChange && display.value != nil
        return card {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Image(systemName: "sun.max.fill")
                    .font(HolzBarTheme.Hub.compactSymbolFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .frame(width: Row.slot, height: Row.slot)
                    .accessibilityHidden(true)
                Text(verbatim: display.name)
                    .font(HolzBarTheme.Typography.callout)
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Slider(value: brightnessLevel(display), in: DisplayControlsLevel.minimumBrightness...1)
                    .tint(HolzBarTheme.Palette.accent)
                    .disabled(!isAdjustable)
                    .opacity(isAdjustable ? 1 : Row.disabledOpacity)
                    .accessibilityLabel(Text(verbatim: "\(String(localized: "Brightness")), \(display.name)"))
                    .accessibilityValue(Text("\(DisplayControlsLevel.percent(display.value ?? 0)) percent"))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: runtime.adjustBrightness(by: 1, for: display.id)
                        case .decrement: runtime.adjustBrightness(by: -1, for: display.id)
                        @unknown default: break
                        }
                    }
                    .onKeyPress(.leftArrow) { stepBrightness(-1, display) }
                    .onKeyPress(.downArrow) { stepBrightness(-1, display) }
                    .onKeyPress(.rightArrow) { stepBrightness(1, display) }
                    .onKeyPress(.upArrow) { stepBrightness(1, display) }
                Text(brightnessText(display))
                    .font(HolzBarTheme.Typography.mono.monospacedDigit())
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .frame(width: Row.valueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(height: Row.height)
            if !display.canChange {
                Text("macOS cannot change this display from here")
                    .font(HolzBarTheme.Typography.caption)
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .padding(.leading, Row.slot + HolzBarTheme.Spacing.xs)
                    .padding(.bottom, HolzBarTheme.Spacing.xxs)
            }
        }
    }

    /// The row's chrome: the hub's tile fill and hairline border around the content.
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(HolzBarTheme.Spacing.xs)
            .background(
                .white.opacity(reduceTransparency ? DesignTokens.Hub.tileFillAlphaOpaque : DesignTokens.Hub.tileFillAlpha),
                in: HolzBarTheme.shape(CGFloat(DesignTokens.Hub.tileRadius))
            )
            .overlay {
                HolzBarTheme.shape(CGFloat(DesignTokens.Hub.tileRadius))
                    .stroke(.white.opacity(DesignTokens.Hub.fileTileBorderAlpha), lineWidth: HolzBarTheme.Spacing.hairline)
            }
            .accessibilityElement(children: .contain)
    }

    private func brightnessLevel(_ display: DisplayControlsRuntime.DisplayBrightness) -> Binding<Double> {
        Binding(
            get: { display.value ?? DisplayControlsLevel.minimumBrightness },
            set: { runtime.setBrightness($0, for: display.id) }
        )
    }

    private func brightnessText(_ display: DisplayControlsRuntime.DisplayBrightness) -> String {
        guard let value = display.value else {
            return "–"
        }
        return "\(DisplayControlsLevel.percent(value)) %"
    }

    /// An arrow key steps a display's brightness by 5 percent when its slider has focus.
    private func stepBrightness(_ steps: Int, _ display: DisplayControlsRuntime.DisplayBrightness) -> KeyPress.Result {
        guard display.canChange, display.value != nil else {
            return .ignored
        }
        runtime.adjustBrightness(by: steps, for: display.id)
        return .handled
    }

    private var volumeRow: some View {
        card {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                muteButton
                outputTitle
                Slider(value: level, in: 0...1)
                    .tint(HolzBarTheme.Palette.accent)
                    .disabled(!isAvailable)
                    .opacity(isAvailable ? 1 : Row.disabledOpacity)
                    .accessibilityLabel(Text("Volume"))
                    .accessibilityValue(Text("\(DisplayControlsLevel.percent(runtime.volume ?? 0)) percent"))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: runtime.adjustVolume(by: 1)
                        case .decrement: runtime.adjustVolume(by: -1)
                        @unknown default: break
                        }
                    }
                    .onKeyPress(.leftArrow) { step(-1) }
                    .onKeyPress(.downArrow) { step(-1) }
                    .onKeyPress(.rightArrow) { step(1) }
                    .onKeyPress(.upArrow) { step(1) }
                Text(valueText)
                    .font(HolzBarTheme.Typography.mono.monospacedDigit())
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .frame(width: Row.valueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .frame(height: Row.height)
            if offersOutputPicker, isOutputListOpen {
                outputList
            }
            if !isAvailable {
                Text("This output has no volume control")
                    .font(HolzBarTheme.Typography.caption)
                    .foregroundStyle(HolzBarTheme.Hub.neutral)
                    .padding(.leading, Row.slot + HolzBarTheme.Spacing.xs)
                    .padding(.bottom, HolzBarTheme.Spacing.xxs)
            }
        }
        .onChange(of: runtime.outputSwitch) { _, new in
            // The list stays open while a choice is being confirmed, so the spinner is seen, and
            // closes when the system has settled it.
            if new == nil {
                isOutputListOpen = false
            }
        }
        .onChange(of: offersOutputPicker) { _, offers in
            if !offers {
                isOutputListOpen = false
            }
        }
    }

    /// Whether the name is a picker: two or more outputs are visible.
    private var offersOutputPicker: Bool {
        AudioOutputList.offersPicker(runtime.outputs)
    }

    /// The output's name: plain text with one visible output, else a button with a chevron that
    /// opens the list, and the Preview badge 8 pt after it. The name truncates first.
    @ViewBuilder
    private var outputTitle: some View {
        let name = runtime.outputName ?? String(localized: "Volume")
        if offersOutputPicker {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Button {
                    isOutputListOpen.toggle()
                    if isOutputListOpen {
                        focusedOutput = runtime.outputs.first(where: \.isCurrent)?.id ?? runtime.outputs.first?.id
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
                .accessibilityLabel(Text("Sound output"))
                .accessibilityValue(Text(verbatim: name))
                PreviewBadge()
                    .fixedSize()
                    .layoutPriority(1)
            }
        } else {
            Text(verbatim: name)
                .font(HolzBarTheme.Typography.callout)
                .foregroundStyle(HolzBarTheme.Hub.neutral)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    /// The inline list of outputs, in place on the card: no system menu, which would take the
    /// pointer out of the island, and no glass. Esc collapses it, the arrow keys move between
    /// rows.
    private var outputList: some View {
        VStack(spacing: HolzBarTheme.Spacing.xxs) {
            ForEach(runtime.outputs) { row in
                outputRow(row)
            }
        }
        .padding(.bottom, HolzBarTheme.Spacing.xxs)
        .onKeyPress(.escape) {
            isOutputListOpen = false
            return .handled
        }
        .onKeyPress(.downArrow) { moveOutputFocus(1) }
        .onKeyPress(.upArrow) { moveOutputFocus(-1) }
    }

    /// One row of the list: the transport symbol, the device's name and, on the right, a
    /// checkmark on the default output or a spinner on the output being switched to.
    private func outputRow(_ row: AudioOutputRow) -> some View {
        let isSwitching = runtime.outputSwitch?.targetUID == row.id && !row.isCurrent
        return Button {
            runtime.selectOutput(uid: row.id)
            if runtime.outputSwitch == nil {
                isOutputListOpen = false
            }
        } label: {
            HStack(spacing: HolzBarTheme.Spacing.xs) {
                Image(systemName: row.symbol)
                    .font(HolzBarTheme.Hub.compactSymbolFont)
                    .foregroundStyle(HolzBarTheme.Hub.pillText)
                    .frame(width: Row.outputSymbolColumn)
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
                        .frame(width: Row.outputSpinner, height: Row.outputSpinner)
                        .accessibilityLabel(Text("Switching"))
                } else if row.isCurrent {
                    Image(systemName: "checkmark")
                        .font(HolzBarTheme.Hub.checkmarkFont)
                        .foregroundStyle(HolzBarTheme.Hub.pillText)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, HolzBarTheme.Spacing.xxs)
            .frame(maxWidth: .infinity, minHeight: Row.outputRowHeight, maxHeight: Row.outputRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(OutputRowButtonStyle(isFocused: focusedOutput == row.id))
        .focused($focusedOutput, equals: row.id)
        .focusEffectDisabled()
        .accessibilityLabel(Text(verbatim: row.name))
        .accessibilityAddTraits(row.isCurrent ? .isSelected : [])
    }

    /// Moves the keyboard focus to the next or previous row of the list.
    private func moveOutputFocus(_ offset: Int) -> KeyPress.Result {
        let ids = runtime.outputs.map(\.id)
        guard !ids.isEmpty else {
            return .ignored
        }
        let index = focusedOutput.flatMap(ids.firstIndex(of:)) ?? (offset > 0 ? -1 : ids.count)
        focusedOutput = ids[min(max(index + offset, 0), ids.count - 1)]
        return .handled
    }

    /// The row of the output list: plain on the card, white 7 % at radius 8 while the pointer is
    /// over it or it has keyboard focus.
    private struct OutputRowButtonStyle: ButtonStyle {
        let isFocused: Bool
        @State private var isHovered = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(
                    .white.opacity(isHovered || isFocused || configuration.isPressed ? Row.outputHoverAlpha : 0),
                    in: HolzBarTheme.shape(Row.outputHoverRadius)
                )
                .onHover { isHovered = $0 }
        }
    }

    /// The mute button in the 28 pt slot. It is disabled where the output has no mute that can
    /// be set, and it states its state to VoiceOver.
    private var muteButton: some View {
        Button {
            runtime.setMuted(!runtime.isMuted)
        } label: {
            Image(systemName: runtime.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(HolzBarTheme.Hub.compactSymbolFont)
                .foregroundStyle(HolzBarTheme.Hub.pillText)
                .frame(width: Row.slot, height: Row.slot)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!runtime.canMute)
        .opacity(runtime.canMute ? 1 : Row.disabledOpacity)
        .accessibilityLabel(runtime.isMuted ? Text("Unmute") : Text("Mute"))
        .accessibilityAddTraits(runtime.isMuted ? .isSelected : [])
    }

    /// An arrow key steps the level by 5 percent when the slider has focus.
    private func step(_ steps: Int) -> KeyPress.Result {
        guard isAvailable else {
            return .ignored
        }
        runtime.adjustVolume(by: steps)
        return .handled
    }

    /// The slider's value: the level read back, written through the runtime.
    private var level: Binding<Double> {
        Binding(
            get: { runtime.volume ?? 0 },
            set: { runtime.setVolume($0) }
        )
    }

    private var valueText: String {
        guard isAvailable, let volume = runtime.volume else {
            return "–"
        }
        return "\(DisplayControlsLevel.percent(volume)) %"
    }
}
