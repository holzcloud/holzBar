// Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
// SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import Testing
@testable import HolzBarMacOS27Core

@Suite("SectionLayout27")
struct SectionLayout27Tests {
    @Test("An app takes its most visible section")
    func appTakesMostVisibleSection() {
        let result = SectionLayout27.appSections(items: [
            (bundleID: "eu.exelban.Stats", section: .hidden),
            (bundleID: "eu.exelban.Stats", section: .visible),
            (bundleID: "ru.keepcoder.Telegram", section: .alwaysHidden),
        ])
        #expect(result == ["eu.exelban.Stats": .visible, "ru.keepcoder.Telegram": .alwaysHidden])
    }

    @Test("Observed sections win over the saved layout")
    func observedWins() {
        let result = SectionLayout27.effectiveLayout(
            observed: ["com.caldis.Mos": .visible],
            saved: ["com.caldis.Mos": .alwaysHidden],
            running: ["com.caldis.Mos"]
        )
        #expect(result == ["com.caldis.Mos": .visible])
    }

    @Test("The saved layout covers apps that could not be read")
    func savedCoversUnreadApps() {
        let result = SectionLayout27.effectiveLayout(
            observed: [:],
            saved: ["com.ethanbills.DockDoor": .hidden],
            running: ["com.ethanbills.DockDoor"]
        )
        #expect(result == ["com.ethanbills.DockDoor": .hidden])
    }

    @Test("Apps seen for the first time are visible")
    func newAppsAreVisible() {
        let result = SectionLayout27.effectiveLayout(observed: [:], saved: [:], running: ["com.example.New"])
        #expect(result == ["com.example.New": .visible])
    }

    @Test("Only running apps are part of the layout")
    func onlyRunningApps() {
        let result = SectionLayout27.effectiveLayout(observed: [:], saved: ["com.example.Quit": .hidden], running: [])
        #expect(result.isEmpty)
    }

    @Test("Two changed items of one app in Hidden and Always-Hidden give Hidden")
    func editorSplitHiddenAndAlwaysHidden() {
        let result = SectionLayout27.appSections(items: [
            (bundleID: "com.s.app", section: .alwaysHidden),
            (bundleID: "com.s.app", section: .hidden),
        ])
        #expect(result == ["com.s.app": .hidden])
    }

    @Test("Two changed items of one app in Visible and Hidden give Visible")
    func editorSplitVisibleAndHidden() {
        let result = SectionLayout27.appSections(items: [
            (bundleID: "com.s.app", section: .hidden),
            (bundleID: "com.s.app", section: .visible),
        ])
        #expect(result == ["com.s.app": .visible])
    }

    @Test("Bundles are collected by section")
    func bundlesBySection() {
        let layout: [String: MacOS27Section] = ["a": .visible, "b": .hidden, "c": .alwaysHidden]
        #expect(SectionLayout27.bundles(in: [.hidden, .alwaysHidden], layout: layout) == ["b", "c"])
        #expect(SectionLayout27.bundles(in: [.alwaysHidden], layout: layout) == ["c"])
    }
}

@Suite("Applying a layout profile on macOS 27")
struct ApplyingProfile27Tests {
    @Test("A profile saved before macOS 27 leaves the layout as it is")
    func profileSavedBefore27ChangesNothing() {
        let saved: [String: MacOS27Section] = ["com.tinyspeck.slackmacgap": .hidden, "ru.keepcoder.Telegram": .alwaysHidden]
        #expect(SectionLayout27.applyingProfile([:], knownApplications: nil, to: saved) == saved)
    }

    @Test("Apps the profile does not know keep their section")
    func unknownAppsKeepTheirSection() {
        let result = SectionLayout27.applyingProfile(
            ["com.tinyspeck.slackmacgap": .hidden],
            knownApplications: ["com.tinyspeck.slackmacgap"],
            to: ["com.example.New": .alwaysHidden]
        )
        #expect(result == ["com.tinyspeck.slackmacgap": .hidden, "com.example.New": .alwaysHidden])
    }

    @Test("An app the profile has visible becomes visible")
    func knownVisibleAppBecomesVisible() {
        let known: Set<String> = ["com.tinyspeck.slackmacgap", "ru.keepcoder.Telegram"]
        let home: [String: MacOS27Section] = ["com.tinyspeck.slackmacgap": .hidden]
        let work: [String: MacOS27Section] = ["ru.keepcoder.Telegram": .alwaysHidden]
        let afterHome = SectionLayout27.applyingProfile(home, knownApplications: known, to: [:])
        let afterWork = SectionLayout27.applyingProfile(work, knownApplications: known, to: afterHome)
        #expect(afterHome == ["com.tinyspeck.slackmacgap": .hidden])
        #expect(afterWork == ["ru.keepcoder.Telegram": .alwaysHidden])
    }

    @Test("A profile saved on macOS 27 with every app visible shows the apps it knew")
    func allVisibleProfileClearsKnownApps() {
        let result = SectionLayout27.applyingProfile(
            [:],
            knownApplications: ["com.tinyspeck.slackmacgap", "ru.keepcoder.Telegram"],
            to: ["com.tinyspeck.slackmacgap": .hidden, "ru.keepcoder.Telegram": .alwaysHidden, "com.example.New": .hidden]
        )
        #expect(result == ["com.example.New": .hidden])
    }

    @Test("A profile saved on macOS 27 before it recorded its apps replaces the layout")
    func profileWithoutKnownAppsReplacesLayout() {
        let result = SectionLayout27.applyingProfile(
            ["ru.keepcoder.Telegram": .hidden],
            knownApplications: nil,
            to: ["com.tinyspeck.slackmacgap": .hidden, "ru.keepcoder.Telegram": .alwaysHidden]
        )
        #expect(result == ["ru.keepcoder.Telegram": .hidden])
    }

    @Test("A rule that makes one app visible leaves every other saved app where it was")
    func ruleMakingAppVisibleKeepsOthers() {
        let result = SectionLayout27.applyingProfile(
            ["com.a.app": .visible],
            knownApplications: ["com.a.app"],
            to: ["com.a.app": .hidden, "com.b.app": .hidden]
        )
        #expect(result == ["com.b.app": .hidden])
    }

    @Test("A rule that hides one app adds it and keeps every other saved app")
    func ruleHidingAppKeepsOthers() {
        let result = SectionLayout27.applyingProfile(
            ["com.v.app": .hidden],
            knownApplications: ["com.v.app"],
            to: ["com.b.app": .hidden, "com.c.app": .alwaysHidden]
        )
        #expect(result == ["com.b.app": .hidden, "com.c.app": .alwaysHidden, "com.v.app": .hidden])
    }

    @Test("A profile that leaves a rule-controlled app out of its sections and known apps keeps it hidden")
    func profileWithoutControlledAppKeepsIt() {
        let saved: [String: MacOS27Section] = ["com.r.app": .hidden, "com.b.app": .hidden]
        // The profile knew R as visible; R is left out of both because a rule controls it.
        let result = SectionLayout27.applyingProfile(["com.b.app": .hidden], knownApplications: ["com.b.app"], to: saved)
        #expect(result == ["com.r.app": .hidden, "com.b.app": .hidden])
    }

    @Test("A profile that still knows a rule-controlled app makes it visible")
    func profileKnowingControlledAppDropsIt() {
        // Why the known applications must be filtered as well as the sections.
        let saved: [String: MacOS27Section] = ["com.r.app": .hidden, "com.b.app": .hidden]
        let result = SectionLayout27.applyingProfile(
            ["com.b.app": .hidden],
            knownApplications: ["com.b.app", "com.r.app"],
            to: saved
        )
        #expect(result == ["com.b.app": .hidden])
    }
}

@Suite("Known applications on macOS 27")
struct KnownApplications27Tests {
    @Test("A read of known applications only writes nothing")
    func readOfKnownWritesNothing() {
        #expect(SectionLayout27.knownAfterRead(bundleIDs: ["com.a.app"], known: ["com.a.app", "com.b.app"]) == nil)
        #expect(SectionLayout27.knownAfterRead(bundleIDs: [], known: []) == nil)
    }

    @Test("An app with a layout entry read for the first time is recorded, but is not new")
    func appWithEntryIsRecordedNotNew() {
        let saved: [String: MacOS27Section] = ["com.h.app": .hidden]
        let known: Set<String> = ["com.a.app"]
        let read: Set<String> = ["com.a.app", "com.h.app"]
        #expect(SectionLayout27.knownAfterRead(bundleIDs: read, known: known) == ["com.a.app", "com.h.app"])
        #expect(SectionLayout27.newApplications(bundleIDs: read, known: known, saved: saved).isEmpty)
    }

    @Test("Moved to Visible after it was recorded, the app is not new on the next read")
    func visibleAfterRecordIsNotNew() {
        let saved: [String: MacOS27Section] = ["com.h.app": .hidden]
        let read: Set<String> = ["com.a.app", "com.h.app"]
        let known = SectionLayout27.knownAfterRead(bundleIDs: read, known: ["com.a.app"]) ?? []
        let afterVisible = SectionLayout27.settingSection(.visible, for: "com.h.app", in: saved)
        #expect(afterVisible.isEmpty)
        #expect(SectionLayout27.newApplications(bundleIDs: read, known: known, saved: afterVisible).isEmpty)
    }

    @Test("An app neither known nor in the layout is new")
    func unknownAppIsNew() {
        let result = SectionLayout27.newApplications(
            bundleIDs: ["com.a.app", "com.n.app", "com.h.app"],
            known: ["com.a.app"],
            saved: ["com.h.app": .hidden]
        )
        #expect(result == ["com.n.app"])
    }
}

@Suite("Folding Always-Hidden into Hidden on macOS 27")
struct FoldingAlwaysHidden27Tests {
    @Test("Every always-hidden entry becomes hidden; the others stay")
    func foldsAlwaysHidden() {
        let widget = "holzBar.Widget.0A1B2C3D"
        let layout: [String: MacOS27Section] = [
            "com.a.app": .alwaysHidden,
            "com.b.app": .hidden,
            "com.c.app": .alwaysHidden,
            widget: .alwaysHidden,
        ]
        #expect(SectionLayout27.foldingAlwaysHidden(layout) == [
            "com.a.app": .hidden,
            "com.b.app": .hidden,
            "com.c.app": .hidden,
            widget: .hidden,
        ])
    }

    @Test("A layout without always-hidden entries stays as it is")
    func leavesOthersAlone() {
        let layout: [String: MacOS27Section] = ["com.b.app": .hidden, "com.v.app": .visible]
        #expect(SectionLayout27.foldingAlwaysHidden(layout) == layout)
        #expect(SectionLayout27.foldingAlwaysHidden([:]).isEmpty)
    }

    @Test("Folding twice is folding once")
    func idempotent() {
        let layout: [String: MacOS27Section] = ["com.a.app": .alwaysHidden, "com.b.app": .hidden]
        let once = SectionLayout27.foldingAlwaysHidden(layout)
        #expect(SectionLayout27.foldingAlwaysHidden(once) == once)
    }
}

@Suite("Seeding the macOS 27 layout from the bar")
struct SeededLayout27Tests {
    // A bar as it stood before macOS 27: always-hidden items, the always-hidden divider,
    // hidden items, the hidden divider, then the visible ones.
    let alwaysHiddenDivider = CGRect(x: 1000, y: 0, width: 2, height: 24)
    let hiddenDivider = CGRect(x: 1200, y: 0, width: 2, height: 24)

    func item(_ bundleID: String, x: CGFloat) -> (bundleID: String, bounds: CGRect) {
        (bundleID, CGRect(x: x, y: 0, width: 30, height: 24))
    }

    @Test("Each divider places the items around it")
    func sections() {
        let layout = SectionLayout27.seededLayout(
            items: [item("com.caldis.Mos", x: 900), item("ru.keepcoder.Telegram", x: 1100), item("eu.exelban.Stats", x: 1300)],
            hiddenControlItem: hiddenDivider,
            alwaysHiddenControlItem: alwaysHiddenDivider
        )
        #expect(layout == [
            "com.caldis.Mos": .alwaysHidden,
            "ru.keepcoder.Telegram": .hidden,
            "eu.exelban.Stats": .visible,
        ])
    }

    @Test("An application with items in two sections takes the most visible one")
    func mostVisibleWins() {
        let layout = SectionLayout27.seededLayout(
            items: [item("eu.exelban.Stats", x: 1100), item("eu.exelban.Stats", x: 1300)],
            hiddenControlItem: hiddenDivider,
            alwaysHiddenControlItem: alwaysHiddenDivider
        )
        #expect(layout == ["eu.exelban.Stats": .visible])
    }

    @Test("Without an always-hidden divider nothing is always hidden")
    func noAlwaysHiddenDivider() {
        let layout = SectionLayout27.seededLayout(
            items: [item("com.caldis.Mos", x: 900), item("eu.exelban.Stats", x: 1300)],
            hiddenControlItem: hiddenDivider,
            alwaysHiddenControlItem: nil
        )
        #expect(layout == ["com.caldis.Mos": .hidden, "eu.exelban.Stats": .visible])
    }

    @Test("A bar with nothing to the right of the hidden divider is not read")
    func dividersAtTheEnd() {
        // macOS 27 reorders items itself, so on a bar it has already rearranged the dividers
        // drift to the end and everything would read as hidden. Say nothing instead.
        let layout = SectionLayout27.seededLayout(
            items: [item("com.caldis.Mos", x: 900), item("ru.keepcoder.Telegram", x: 1100)],
            hiddenControlItem: hiddenDivider,
            alwaysHiddenControlItem: alwaysHiddenDivider
        )
        #expect(layout == nil)
    }

    @Test("An item lying across a divider is left out")
    func straddling() {
        let layout = SectionLayout27.seededLayout(
            items: [item("com.caldis.Mos", x: 1190), item("eu.exelban.Stats", x: 1300)],
            hiddenControlItem: hiddenDivider,
            alwaysHiddenControlItem: alwaysHiddenDivider
        )
        #expect(layout == ["eu.exelban.Stats": .visible])
    }

    @Test("An empty bar is not read")
    func empty() {
        #expect(SectionLayout27.seededLayout(items: [], hiddenControlItem: hiddenDivider, alwaysHiddenControlItem: nil) == nil)
    }
}

@Suite("Seeding the macOS 27 layout from the sections saved before macOS 27")
struct SavedSectionsSeed27Tests {
    @Test("Items collapse to their application, the most visible section wins")
    func collapses() {
        let layout = SectionLayout27.seededLayout(itemSections: [
            "com.caldis.Mos:a": 2,
            "eu.exelban.Stats:a": 1,
            "eu.exelban.Stats:b": 0,
            "ru.keepcoder.Telegram:x": 1,
        ])
        #expect(layout == [
            "com.caldis.Mos": .alwaysHidden,
            "eu.exelban.Stats": .visible,
            "ru.keepcoder.Telegram": .hidden,
        ])
    }

    @Test("Unusable entries are skipped and nothing saved gives nil")
    func skips() {
        #expect(SectionLayout27.seededLayout(itemSections: [:]) == nil)
        #expect(SectionLayout27.seededLayout(itemSections: ["nodot:a": 1, "com.x.y:a": 7]) == nil)
    }
}

@Suite("Upgrading from one macOS to another")
struct OSUpgrade27Tests {
    @Test("An upgrade from 26 with sections saved and no layout seeds the layout again")
    func upgrade() {
        let plan = OSUpgrade27.plan(previousMajor: 26, currentMajor: 27, layoutIsEmpty: true, hasSavedSections: true)
        #expect(plan.reseedsLayout)
        #expect(plan.recordsVersion)
    }

    @Test("An installation that recorded nothing is repaired once")
    func unknownPrevious() {
        let plan = OSUpgrade27.plan(previousMajor: nil, currentMajor: 27, layoutIsEmpty: true, hasSavedSections: true)
        #expect(plan.reseedsLayout)
    }

    @Test("A layout the user has is kept")
    func keepsLayout() {
        let plan = OSUpgrade27.plan(previousMajor: 26, currentMajor: 27, layoutIsEmpty: false, hasSavedSections: true)
        #expect(!plan.reseedsLayout)
        #expect(plan.recordsVersion)
    }

    @Test("The same version and a downgrade do nothing to the layout")
    func noop() {
        #expect(OSUpgrade27.plan(previousMajor: 27, currentMajor: 27, layoutIsEmpty: true, hasSavedSections: true) == .none)
        let down = OSUpgrade27.plan(previousMajor: 27, currentMajor: 26, layoutIsEmpty: true, hasSavedSections: true)
        #expect(!down.reseedsLayout)
        #expect(down.recordsVersion)
    }

    @Test("An update from 27 to 28 keeps an empty layout empty")
    func from27To28DoesNotReseed() {
        let plan = OSUpgrade27.plan(previousMajor: 27, currentMajor: 28, layoutIsEmpty: true, hasSavedSections: true)
        #expect(!plan.reseedsLayout)
        #expect(plan.recordsVersion)
    }

    @Test("Going back from 28 to 27 keeps an empty layout empty")
    func from28To27DoesNotReseed() {
        let plan = OSUpgrade27.plan(previousMajor: 28, currentMajor: 27, layoutIsEmpty: true, hasSavedSections: true)
        #expect(!plan.reseedsLayout)
        #expect(plan.recordsVersion)
    }

    @Test("Only an update from before macOS 27, or from an unknown version, reseeds")
    func onlyFromBefore27Reseeds() {
        #expect(OSUpgrade27.plan(previousMajor: 26, currentMajor: 27, layoutIsEmpty: true, hasSavedSections: true).reseedsLayout)
        #expect(OSUpgrade27.plan(previousMajor: 15, currentMajor: 28, layoutIsEmpty: true, hasSavedSections: true).reseedsLayout)
        #expect(OSUpgrade27.plan(previousMajor: nil, currentMajor: 27, layoutIsEmpty: true, hasSavedSections: true).reseedsLayout)
    }
}
