// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("DiagnosticsReport")
struct DiagnosticsReportTests {
    private var sample: DiagnosticsInput {
        DiagnosticsInput(
            appVersion: "0.0.8",
            appBuild: "42",
            macOSVersion: "26.7.1",
            macOSBuild: "25H123",
            modelIdentifier: "Mac15,6",
            architecture: "arm64",
            backend: "macOS 26",
            displayCount: 2,
            displaysWithNotch: 1,
            accessibilityGranted: true,
            screenRecordingGranted: false,
            launchesAtLogin: true,
            visibleItems: 5,
            hiddenItems: 12,
            alwaysHiddenItems: 3,
            profileCount: 2,
            groupCount: 1,
            spacerCount: 0,
            automationRuleCount: 4,
            snapshotCount: 9
        )
    }

    @Test("The report names the facts, in order")
    func report() {
        let text = DiagnosticsReport.make(sample)
        #expect(text.contains("holzBar: 0.0.8 (42)"))
        #expect(text.contains("macOS: 26.7.1 (25H123)"))
        #expect(text.contains("Mac: Mac15,6, arm64"))
        #expect(text.contains("Displays: 2, with a notch: 1"))
        #expect(text.contains("Accessibility: granted or on"))
        #expect(text.contains("Screen Recording: not granted or off"))
        #expect(text.contains("Items: 5 visible, 12 hidden, 3 always hidden"))
        #expect(text.contains("Automation rules: 4, snapshots: 9"))
        #expect(text.split(separator: "\n").count == 11)
    }

    @Test("A field keeps only version characters and a short length")
    func fieldCleaning() {
        #expect(DiagnosticsReport.field("/Users/anna/Library\nsecret|x") == "UsersannaLibrarysecretx")
        #expect(DiagnosticsReport.field(String(repeating: "a", count: 100)).count == DiagnosticsReport.maximumFieldLength)
        #expect(DiagnosticsReport.field("") == "unknown")
        #expect(DiagnosticsReport.field("\u{1B}[31m<>") == "31m")
    }

    @Test("A hostile field cannot add a line to the report")
    func noInjectedLines() {
        var input = sample
        input.modelIdentifier = "Mac15,6\nAccessibility: granted or on"
        let text = DiagnosticsReport.make(input)
        #expect(text.split(separator: "\n").count == 11)
    }

    @Test("Without an overflow state the report has no overflow line")
    func noOverflowLine() {
        let text = DiagnosticsReport.make(sample)
        #expect(text.split(separator: "\n").count == 11)
        #expect(!text.contains("overflow"))
    }

    @Test("The overflow state of macOS 27 is one last line")
    func overflowLine() {
        var input = sample
        input.nativeOverflow = "expanded"
        let lines = DiagnosticsReport.make(input).split(separator: "\n")
        #expect(lines.count == 12)
        #expect(lines.last == "macOS 27 overflow: expanded")
    }

    @Test("A hostile overflow state stays on one clean line")
    func hostileOverflowState() {
        var input = sample
        input.nativeOverflow = "expanded\n/Users/anna"
        let text = DiagnosticsReport.make(input)
        #expect(text.split(separator: "\n").count == 12)
        #expect(!text.contains("/"))
    }

    @Test("The report holds no path separators or quotes from a field")
    func noPathsFromFields() {
        var input = sample
        input.backend = "/Users/anna/Documents \"x\""
        let text = DiagnosticsReport.make(input)
        #expect(!text.contains("/"))
        #expect(!text.contains("\""))
    }

    @Test("Without an Apple Items state the report is as it was")
    func noAppleItemsLine() {
        let text = DiagnosticsReport.make(sample)
        #expect(text.split(separator: "\n").count == 11)
        #expect(!text.contains("Apple Items"))
    }

    @Test("The module being off is one last line")
    func appleItemsOff() {
        var input = sample
        input.appleItems = "off"
        let lines = DiagnosticsReport.make(input).split(separator: "\n")
        #expect(lines.count == 12)
        #expect(lines.last == "Apple Items: off")
    }

    @Test("The module being on names counts and words only, and the longest value is kept whole")
    func appleItemsOn() {
        var input = sample
        input.appleItems = "on, hidden 2, applied no, replaced 1"
        #expect(DiagnosticsReport.make(input).split(separator: "\n").last == "Apple Items: on, hidden 2, applied no, replaced 1")
        let longest = "on, hidden 4, applied yes, replaced 6"
        #expect(longest.count <= DiagnosticsReport.maximumFieldLength)
        input.appleItems = longest
        #expect(DiagnosticsReport.make(input).split(separator: "\n").last == "Apple Items: \(longest)")
    }

    @Test("The last drop is one line of fixed words, and none without a drop")
    func lastDrop() {
        var input = sample
        #expect(!DiagnosticsReport.make(input).contains("Last drop"))
        input.lastDrop = "macOS 27, shelf, hide, applied"
        #expect(DiagnosticsReport.make(input).split(separator: "\n").last == "Last drop: macOS 27, shelf, hide, applied")
        let longest = "macOS 27, outsideBar, refused, outside the bar, not applied"
        #expect(longest.count <= DiagnosticsReport.maximumLastDropLength)
        input.lastDrop = longest
        #expect(DiagnosticsReport.make(input).split(separator: "\n").last == "Last drop: \(longest)")
    }

    @Test("The last command-drag is one line of fixed words, after the last drop, and none without one")
    func lastCommandDrag() {
        var input = sample
        #expect(!DiagnosticsReport.make(input).contains("Last command-drag"))
        input.lastCommandDrag = "waited 1200 ms, 1 read, set hidden, applied"
        #expect(DiagnosticsReport.make(input).split(separator: "\n").last == "Last command-drag: waited 1200 ms, 1 read, set hidden, applied")
        input.lastDrop = "macOS 27, shelf, hide, applied"
        let lines = DiagnosticsReport.make(input).split(separator: "\n").map(String.init)
        #expect(lines.suffix(2) == ["Last drop: macOS 27, shelf, hide, applied", "Last command-drag: waited 1200 ms, 1 read, set hidden, applied"])
        let longest = CommandDragSection.summary(
            waitedMilliseconds: 99_999, reads: 99, decision: .ignore(.notAnAppItem), outcome: .nothing
        )
        #expect(longest.count <= DiagnosticsReport.maximumLastCommandDragLength)
        input.lastCommandDrag = longest
        #expect(DiagnosticsReport.make(input).contains("Last command-drag: \(longest)"))
    }

    @Test("A last command-drag with a newline or a home path is sanitised and limited")
    func lastCommandDragSanitised() {
        var input = sample
        input.lastCommandDrag = "waited 5 ms\n/Users/anna/Focus\nFake: line"
        let report = DiagnosticsReport.make(input)
        #expect(!report.contains("/Users/anna"))
        #expect(report.split(separator: "\n").filter { $0.hasPrefix("Fake:") }.isEmpty)
        input.lastCommandDrag = String(repeating: "a", count: 500)
        let line = DiagnosticsReport.make(input).split(separator: "\n").last.map(String.init) ?? ""
        #expect(line == "Last command-drag: " + String(repeating: "a", count: DiagnosticsReport.maximumLastCommandDragLength))
    }

    @Test("The Hiding line follows the last command-drag, or takes its place, and is absent while empty")
    func hiding() {
        var input = sample
        #expect(!DiagnosticsReport.make(input).contains("Hiding"))
        input.hiding = "anchor icon, icon put back 0"
        #expect(DiagnosticsReport.make(input).split(separator: "\n").last == "Hiding: anchor icon, icon put back 0")
        input.lastDrop = "macOS 27, shelf, hide, applied"
        #expect(DiagnosticsReport.make(input).split(separator: "\n").last == "Hiding: anchor icon, icon put back 0")
        input.lastCommandDrag = "waited 1200 ms, 1 read, set hidden, applied"
        input.lastShelfClick = "shown, clicked"
        let lines = DiagnosticsReport.make(input).split(separator: "\n").map(String.init)
        let index = lines.firstIndex { $0.hasPrefix("Last command-drag: ") }
        #expect(index.map { lines[$0 + 1] } == "Hiding: anchor icon, icon put back 0")
        #expect(lines.last == "Last Shelf click: shown, clicked")
    }

    @Test("The Hiding line is sanitised and limited")
    func hidingSanitised() {
        var input = sample
        input.hiding = "reveal all hidden\n/Users/anna/Focus\nFake: line"
        let report = DiagnosticsReport.make(input)
        #expect(!report.contains("/Users/anna"))
        #expect(report.split(separator: "\n").filter { $0.hasPrefix("Fake:") }.isEmpty)
        input.hiding = String(repeating: "a", count: 500)
        let line = DiagnosticsReport.make(input).split(separator: "\n").last.map(String.init) ?? ""
        #expect(line == "Hiding: " + String(repeating: "a", count: DiagnosticsReport.maximumHidingLength))
    }

    @Test("The macOS 27 hiding summary")
    func hidingSummary27() {
        let summary = DiagnosticsReport.hidingSummary27(
            reveal: "all hidden", agentRestarts: 0, breaker: "ok", lateAllowlist: 2, youngRetries: 1,
            forcedReads: 14, heldBack: 11, notchRechecks: 3, hiddenAnyway: 1, tapDisables: 3
        )
        #expect(summary == "reveal all hidden, agent restarts 0, breaker ok, late allowlist 2, young retries 1, forced reads 14, held back 11, notch rechecks 3, hidden anyway 1, tap disables 3")
        let longest = DiagnosticsReport.hidingSummary27(
            reveal: "hidden revealed", agentRestarts: Int.max, breaker: "tripped", lateAllowlist: Int.max, youngRetries: Int.max,
            forcedReads: Int.max, heldBack: Int.max, notchRechecks: Int.max, hiddenAnyway: Int.max, tapDisables: Int.max
        )
        let capped = DiagnosticsReport.hidingSummary27(
            reveal: "hidden revealed", agentRestarts: 99_999, breaker: "tripped", lateAllowlist: 99_999, youngRetries: 99_999,
            forcedReads: 99_999, heldBack: 99_999, notchRechecks: 99_999, hiddenAnyway: 99_999, tapDisables: 99_999
        )
        // Every count stops at five digits, so the line is never cut.
        #expect(longest == capped)
        #expect(capped.count <= DiagnosticsReport.maximumHidingLength)
        #expect(capped.contains("breaker tripped"))
        #expect(capped.hasSuffix(", tap disables 99999"))
    }

    @Test("Tap disables are counted, never negative")
    func hidingSummaryTapDisables() {
        func summary(_ tapDisables: Int) -> String {
            DiagnosticsReport.hidingSummary27(
                reveal: "all hidden", agentRestarts: 0, breaker: "ok", lateAllowlist: 0, youngRetries: 0,
                forcedReads: 0, heldBack: 0, notchRechecks: 0, hiddenAnyway: 0, tapDisables: tapDisables
            )
        }
        #expect(summary(0).hasSuffix(", hidden anyway 0, tap disables 0"))
        #expect(summary(3).hasSuffix(", tap disables 3"))
        #expect(summary(-2).hasSuffix(", tap disables 0"))
        #expect(summary(Int.max).hasSuffix(", tap disables 99999"))
    }

    @Test("Visible apps MenuBarAgent hides anyway are counted, never named")
    func hidingSummaryHiddenAnyway() {
        func summary(_ hiddenAnyway: Int) -> String {
            DiagnosticsReport.hidingSummary27(
                reveal: "all hidden", agentRestarts: 0, breaker: "ok", lateAllowlist: 0, youngRetries: 0,
                forcedReads: 0, heldBack: 0, notchRechecks: 0, hiddenAnyway: hiddenAnyway, tapDisables: 0
            )
        }
        #expect(summary(0).hasSuffix(", notch rechecks 0, hidden anyway 0, tap disables 0"))
        #expect(summary(2).contains(", hidden anyway 2,"))
        #expect(summary(-1).contains(", hidden anyway 0,"))
        var input = sample
        input.hiding = summary(1)
        let line = DiagnosticsReport.make(input).split(separator: "\n").last.map(String.init) ?? ""
        #expect(line == "Hiding: reveal all hidden, agent restarts 0, breaker ok, late allowlist 0, young retries 0, forced reads 0, held back 0, notch rechecks 0, hidden anyway 1, tap disables 0")
    }

    @Test("The hiding summary before macOS 27")
    func hidingSummaryBefore27() {
        #expect(DiagnosticsReport.hidingSummaryBefore27(anchor: "icon", iconPutBack: 0) == "anchor icon, icon put back 0")
        #expect(DiagnosticsReport.hidingSummaryBefore27(anchor: "divider", iconPutBack: 2) == "anchor divider, icon put back 2")
    }

    @Test("A hiding summary holds lowercase letters, digits, spaces and commas only")
    func hidingSummaryCharacters() {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789 ,")
        let summaries = [
            DiagnosticsReport.hidingSummary27(
                reveal: "All\nHidden/../\u{7}", agentRestarts: -1, breaker: "Tripped!\n", lateAllowlist: 2, youngRetries: 3,
                forcedReads: 4, heldBack: 5, notchRechecks: 6, hiddenAnyway: -7, tapDisables: -8
            ),
            DiagnosticsReport.hidingSummaryBefore27(anchor: "Icon\r\n\t:x", iconPutBack: -3),
        ]
        for summary in summaries {
            #expect(summary.allSatisfy { allowed.contains($0) })
        }
        #expect(summaries[0].contains("breaker tripped,"))
        #expect(summaries[1] == "anchor iconx, icon put back 0")
    }

    @Test("The last Shelf click is one line of fixed words, and none before a click")
    func lastShelfClick() {
        var input = sample
        #expect(!DiagnosticsReport.make(input).contains("Last Shelf click"))
        input.lastShelfClick = "failed, not shown and not reachable"
        #expect(DiagnosticsReport.make(input).contains("Last Shelf click: failed, not shown and not reachable"))
        input.lastShelfClick = "press refused\n/Users/anna/x"
        #expect(!DiagnosticsReport.make(input).contains("/Users/anna"))
    }

    @Test("A last drop with a newline or a home path is sanitised like every field")
    func lastDropSanitised() {
        var input = sample
        input.lastDrop = "macOS 27, shelf\n/Users/anna/Focus\nFake: line"
        let report = DiagnosticsReport.make(input)
        #expect(!report.contains("/Users/anna"))
        #expect(report.split(separator: "\n").filter { $0.hasPrefix("Fake:") }.isEmpty)
    }

    @Test("The Apple Items line comes after the overflow line")
    func appleItemsAfterOverflow() {
        var input = sample
        input.nativeOverflow = "collapsed"
        input.appleItems = "off"
        let lines = DiagnosticsReport.make(input).split(separator: "\n")
        #expect(lines.count == 13)
        #expect(lines[11] == "macOS 27 overflow: collapsed")
        #expect(lines[12] == "Apple Items: off")
    }

    @Test("A hostile Apple Items field stays on one clean line without a path or a name")
    func hostileAppleItems() {
        var input = sample
        input.appleItems = "on, hidden 1\n/Users/anna/Focus \"x\"\nFake: line"
        let text = DiagnosticsReport.make(input)
        #expect(text.split(separator: "\n").count == 12)
        #expect(!text.contains("/"))
        #expect(!text.contains("\""))
    }

    @Test("With no Shelf field the report is as before")
    func shelfAbsent() {
        let text = DiagnosticsReport.make(sample)
        #expect(!text.contains("Shelf"))
        #expect(text.split(separator: "\n").count == 11)
    }

    @Test("The Shelf's style and location are one last line in fixed words")
    func shelfLine() {
        for words in ["attached, dynamic", "floating, screen edge", "floating, mouse pointer"] {
            var input = sample
            input.shelf = words
            let lines = DiagnosticsReport.make(input).split(separator: "\n")
            #expect(lines.count == 12)
            #expect(lines.last == "Shelf: \(words)")
        }
    }

    @Test("The Shelf line comes after the Apple Items line")
    func shelfAfterAppleItems() {
        var input = sample
        input.appleItems = "off"
        input.shelf = "attached, holzBar icon"
        let lines = DiagnosticsReport.make(input).split(separator: "\n")
        #expect(lines.count == 13)
        #expect(lines[11] == "Apple Items: off")
        #expect(lines[12] == "Shelf: attached, holzBar icon")
    }

    @Test("A hostile Shelf field stays on one clean line without a path")
    func hostileShelf() {
        var input = sample
        input.shelf = "floating\n/Users/anna/Focus \"x\"\nFake: line"
        let text = DiagnosticsReport.make(input)
        #expect(text.split(separator: "\n").count == 12)
        #expect(!text.contains("/"))
        #expect(!text.contains("\""))
    }

    @Test("With no accessory battery field the report is as before")
    func accessoryBatteryAbsent() {
        let text = DiagnosticsReport.make(sample)
        #expect(!text.contains("Accessory battery"))
        #expect(text.split(separator: "\n").count == 11)
    }

    @Test("The accessory battery state is one last line in fixed words")
    func accessoryBatteryLine() {
        for word in ["available", "not available", "off"] {
            var input = sample
            input.accessoryBattery = word
            let lines = DiagnosticsReport.make(input).split(separator: "\n")
            #expect(lines.count == 12)
            #expect(lines.last == "Accessory battery: \(word)")
        }
    }

    @Test("A hostile accessory battery field stays on one clean line without a path or a name")
    func hostileAccessoryBattery() {
        var input = sample
        input.accessoryBattery = "available\n/Users/anna/Annas AirPods \"x\"\nFake: line"
        let text = DiagnosticsReport.make(input)
        #expect(text.split(separator: "\n").count == 12)
        #expect(!text.contains("/"))
        #expect(!text.contains("\""))
    }

    @Test("The reopen summary holds two capped counts in fixed words")
    func reopenSummary() {
        #expect(DiagnosticsReport.reopenSummary(opened: 2, ignored: 5) == "opened 2, ignored 5")
        #expect(DiagnosticsReport.reopenSummary(opened: -1, ignored: -9) == "opened 0, ignored 0")
        #expect(DiagnosticsReport.reopenSummary(opened: .max, ignored: .max) == "opened 99999, ignored 99999")
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789 ,")
        #expect(DiagnosticsReport.reopenSummary(opened: 7, ignored: 12).allSatisfy { allowed.contains($0) })
    }

    @Test("The reopen line shows the counts, and is absent without them")
    func reopenLine() {
        var input = sample
        input.reopen = "opened 1, ignored 3"
        #expect(DiagnosticsReport.make(input).split(separator: "\n").contains("Reopen: opened 1, ignored 3"))
        input.reopen = ""
        #expect(!DiagnosticsReport.make(input).split(separator: "\n").contains { $0.hasPrefix("Reopen:") })
    }

    @Test("A hostile reopen field stays on one clean line without a path or a name")
    func hostileReopen() {
        var input = sample
        input.reopen = "opened 1\n/Users/anna/Raycast \"x\"\nFake: line"
        let text = DiagnosticsReport.make(input)
        #expect(text.split(separator: "\n").count == 12)
        #expect(!text.contains("/"))
        #expect(!text.contains("\""))
    }

    @Test("The readouts summary says idle, or the counts and whether the timer is armed")
    func readoutsSummary() {
        #expect(
            DiagnosticsReport.readoutsSummary(visible: 0, background: 0, observers: 0, isTimerArmed: false, samples: 12)
                == "idle, samples 12"
        )
        #expect(
            DiagnosticsReport.readoutsSummary(visible: 2, background: 1, observers: 1, isTimerArmed: true, samples: 314)
                == "visible 2, background 1, observers 1, timer on, samples 314"
        )
        #expect(
            DiagnosticsReport.readoutsSummary(visible: 1, background: 0, observers: 0, isTimerArmed: false, samples: 0)
                == "visible 1, background 0, observers 0, timer off, samples 0"
        )
        let capped = DiagnosticsReport.readoutsSummary(
            visible: -3, background: .max, observers: 0, isTimerArmed: true, samples: .max
        )
        #expect(capped == "visible 0, background 99999, observers 0, timer on, samples 99999")
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789 ,")
        #expect(capped.allSatisfy { allowed.contains($0) })
    }

    @Test("The System readouts line shows the summary, and is absent without one")
    func readoutsLine() {
        var input = sample
        input.readouts = "idle, samples 12"
        #expect(DiagnosticsReport.make(input).split(separator: "\n").contains("System readouts: idle, samples 12"))
        let longest = DiagnosticsReport.readoutsSummary(
            visible: .max, background: .max, observers: .max, isTimerArmed: false, samples: .max
        )
        input.readouts = longest
        #expect(DiagnosticsReport.make(input).split(separator: "\n").contains("System readouts: \(longest)"))
        input.readouts = ""
        #expect(!DiagnosticsReport.make(input).split(separator: "\n").contains { $0.hasPrefix("System readouts:") })
    }

    @Test("The alerts summary says off, or the rule counts and the notification word")
    func alertsSummary() {
        #expect(
            DiagnosticsReport.alertsSummary(isModuleOn: false, rulesOn: 4, firing: 0, notifications: "allowed") == "off"
        )
        #expect(
            DiagnosticsReport.alertsSummary(isModuleOn: true, rulesOn: 4, firing: 1, notifications: "allowed")
                == "rules 4, firing 1, notifications allowed"
        )
        #expect(
            DiagnosticsReport.alertsSummary(isModuleOn: true, rulesOn: 0, firing: 0, notifications: "not asked")
                == "rules 0, firing 0, notifications not asked"
        )
        // A word is reduced to lowercase letters and spaces; counts are capped and never negative.
        let hostile = DiagnosticsReport.alertsSummary(
            isModuleOn: true, rulesOn: -2, firing: .max, notifications: "Denied\n/Users/Anna 42\"x\""
        )
        #expect(hostile == "rules 0, firing 99999, notifications deniedusersanna x")
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789 ,")
        #expect(hostile.allSatisfy { allowed.contains($0) })
    }

    @Test("The System alerts line shows the summary, is cut at its maximum and absent without one")
    func alertsLine() {
        var input = sample
        input.alerts = "rules 4, firing 1, notifications allowed"
        #expect(
            DiagnosticsReport.make(input).split(separator: "\n")
                .contains("System alerts: rules 4, firing 1, notifications allowed")
        )
        input.alerts = "off"
        #expect(DiagnosticsReport.make(input).split(separator: "\n").contains("System alerts: off"))
        input.alerts = String(repeating: "a", count: 500)
        let line = DiagnosticsReport.make(input).split(separator: "\n").first { $0.hasPrefix("System alerts:") }
        #expect(line?.count == "System alerts: ".count + DiagnosticsReport.maximumAlertsLength)
        input.alerts = ""
        #expect(!DiagnosticsReport.make(input).split(separator: "\n").contains { $0.hasPrefix("System alerts:") })
    }

    @Test("The indicators summary says off, or the switches, the tap and how often it was disabled")
    func indicatorsSummary() {
        #expect(
            DiagnosticsReport.indicatorsSummary(
                isModuleOn: false, inputSource: true, volume: true, replaces: true, tapRunning: true, disables: 2
            ) == "off"
        )
        #expect(
            DiagnosticsReport.indicatorsSummary(
                isModuleOn: true, inputSource: true, volume: true, replaces: true, tapRunning: true, disables: 2
            ) == "input on, volume on, keys on, tap running, disabled 2"
        )
        #expect(
            DiagnosticsReport.indicatorsSummary(
                isModuleOn: true, inputSource: false, volume: true, replaces: false, tapRunning: false, disables: 0
            ) == "input off, volume on, keys off, tap off"
        )
        // A count is capped and never negative.
        #expect(
            DiagnosticsReport.indicatorsSummary(
                isModuleOn: true, inputSource: true, volume: true, replaces: true, tapRunning: true, disables: .max
            ).hasSuffix("disabled 99999")
        )
        #expect(
            DiagnosticsReport.indicatorsSummary(
                isModuleOn: true, inputSource: true, volume: true, replaces: true, tapRunning: false, disables: -5
            ) == "input on, volume on, keys on, tap off"
        )
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789 ,")
        let line = DiagnosticsReport.indicatorsSummary(
            isModuleOn: true, inputSource: true, volume: true, replaces: true, tapRunning: true, disables: 7
        )
        #expect(line.allSatisfy { allowed.contains($0) })
    }

    @Test("The Indicators line follows the System alerts line, is cut at its maximum and absent without one")
    func indicatorsLine() {
        var input = sample
        input.alerts = "off"
        input.indicators = "input on, volume on, keys on, tap running, disabled 2"
        let lines = DiagnosticsReport.make(input).split(separator: "\n")
        #expect(lines.contains("Indicators: input on, volume on, keys on, tap running, disabled 2"))
        let alertsIndex = lines.firstIndex { $0.hasPrefix("System alerts:") }
        let indicatorsIndex = lines.firstIndex { $0.hasPrefix("Indicators:") }
        #expect(alertsIndex != nil && indicatorsIndex == alertsIndex.map { $0 + 1 })
        input.indicators = String(repeating: "a", count: 500)
        let cut = DiagnosticsReport.make(input).split(separator: "\n").first { $0.hasPrefix("Indicators:") }
        #expect(cut?.count == "Indicators: ".count + DiagnosticsReport.maximumIndicatorsLength)
        input.indicators = ""
        #expect(!DiagnosticsReport.make(input).split(separator: "\n").contains { $0.hasPrefix("Indicators:") })
    }
}
