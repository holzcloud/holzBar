// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("ItemIdentity")
struct ItemIdentityTests {
    private static func canonical(_ title: String) -> String {
        ItemIdentity.canonicalTitle(title)
    }

    @Test("Numbers in a title do not change its canonical form")
    func numbersAreReplaced() {
        let cases: [(String, String)] = [
            ("Mail 3", "Mail #"),
            ("Mail 12", "Mail #"),
            ("CPU 12%", "CPU #%"),
            ("CPU 7%", "CPU #%"),
            ("Mon 3 Oct", "Mon # Oct"),
            ("10:42", "#:#"),
            ("99+", "#+"),
            ("-3 °C", "# °C"),
            ("+3 °C", "# °C"),
            ("Ver 1.2.3", "Ver #.#"),
            ("3.", "#."),
            ("3,", "#,"),
            ("1,5 h", "# h"),
            ("12 of 30, 4 left", "# of #, # left"),
            ("+-3", "+#"),
            ("a - 3", "a - #"),
            ("é1", "é#"),
            ("Mail ٣", "Mail #"),
            ("Mail ３", "Mail #"),
            ("Mail ½", "Mail #"),
            ("Item-٣", "Item#"),
            ("", ""),
        ]
        for (title, expected) in cases {
            #expect(Self.canonical(title) == expected, "\(title)")
        }
    }

    @Test("Byte counts and rates keep one form whatever their prefix")
    func byteUnits() {
        let cases: [(String, String)] = [
            ("Network 3 KB/s", "Network # B/s"),
            ("Network 1.5 MB/s", "Network # B/s"),
            ("Up 12 B/s", "Up # B/s"),
            ("Down 4Gb/s", "Down # B/s"),
            ("Disk 3KB", "Disk # B"),
            ("1,5 GB", "# B"),
            ("Free 2 TB of 4 TB", "Free # B of # B"),
            ("7 PB", "# B"),
            ("7 EB", "# B"),
            ("3 kb", "# kb"),
            ("3 mB/s", "# mB/s"),
            ("3 KB/", "# B/"),
        ]
        for (title, expected) in cases {
            #expect(Self.canonical(title) == expected, "\(title)")
        }
    }

    @Test("Identifiers keep their digits")
    func identifiersAreKept() {
        for title in ["v1.2.3", "Item-0", "Item-12", "com.apple.menuextra.clock", "a_b-3.c"] {
            #expect(Self.canonical(title) == title)
        }
        #expect(Self.canonical("Item-0") != Self.canonical("Item-1"))
        // Not identifiers: a leading digit, a space, a non-ASCII letter.
        #expect(Self.canonical("1password") == "#password")
        #expect(Self.canonical("Item 0") == "Item #")
        #expect(Self.canonical("é1") == "é#")
    }

    @Test("Canonicalising a canonical title changes nothing")
    func canonicalIsIdempotent() {
        let titles = [
            "Mail 3", "CPU 12%", "Network 1.5 MB/s", "Disk 3KB", "10:42", "99+", "-3 °C", "Ver 1.2.3",
            "3 kb", "Mail ½", "Item-٣", "OneDrive - Personal\nSyncing 3 files", "\nSynced 3", "  \nSynced",
            "3.", "a\tb\n", "1,5 GB",
        ]
        for title in titles {
            let once = Self.canonical(title)
            #expect(Self.canonical(once) == once, "\(title)")
        }
    }

    @Test("An app whose title changes is learned")
    func titleChangingAppIsLearned() {
        let holzBar = "com.holzcloud.holzBar"
        let uuid = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        let previous: [ItemIdentity.Item] = [
            (namespace: "a", title: "Mon 3 Oct"),
            (namespace: "b", title: "Mail 3"),
            (namespace: "c", title: "One"),
            (namespace: "d", title: "Same"),
            (namespace: holzBar, title: "Old"),
            (namespace: uuid, title: "Old"),
        ]
        let current: [ItemIdentity.Item] = [
            (namespace: "a", title: "Tue 4 Oct"),
            (namespace: "b", title: "Mail 12"),
            (namespace: "c", title: "One"),
            (namespace: "c", title: "Two"),
            (namespace: "d", title: "Same"),
            (namespace: holzBar, title: "New"),
            (namespace: uuid, title: "New"),
        ]
        let learned = ItemIdentity.learnTitleChangingOwners(previous: previous, current: current, excluding: [holzBar])
        #expect(learned == ["a"])
    }

    @Test("Items of a learned app are keyed by position")
    func learnedAppKeyedByPosition() {
        let items: [ItemIdentity.Item] = [
            (namespace: "a", title: "Mon 3 Oct"),
            (namespace: "x", title: "Other"),
            (namespace: "a", title: "12:41"),
        ]
        let keys = ItemIdentity.keys(for: items, titleChangingOwners: ["a"])
        #expect(keys == ["a:#1", "x:Other", "a:#2"])
    }

    @Test("Several items of one app stay apart")
    func severalItemsOfOneAppStayApart() {
        let items: [ItemIdentity.Item] = [
            (namespace: "b", title: "Sync 3"),
            (namespace: "b", title: "Sync 5"),
            (namespace: "b", title: "Item-0"),
            (namespace: "b", title: "Item-1"),
        ]
        let keys = ItemIdentity.keys(for: items, titleChangingOwners: [])
        #expect(keys == ["b:Sync #", "b:Sync #:2", "b:Item-0", "b:Item-1"])
    }

    @Test("Stored keys from earlier versions still match")
    func storedKeysStillMatch() {
        let current = ItemIdentity.keys(for: [(namespace: "a", title: "Mail 12")], titleChangingOwners: [])
        #expect(ItemIdentity.storedKey("a:Mail 3", titleChangingOwners: []) == current[0])
        #expect(ItemIdentity.storedKey("a:anything", titleChangingOwners: ["a"]) == "a:#1")
        // Keys of this version are kept as they are.
        #expect(ItemIdentity.storedKey("a:#2", titleChangingOwners: ["a"]) == "a:#2")
        #expect(ItemIdentity.storedKey("b:Sync #:2", titleChangingOwners: []) == "b:Sync #:2")
        #expect(ItemIdentity.storedKey("b:Item-0", titleChangingOwners: []) == "b:Item-0")
        #expect(ItemIdentity.storedKey("b:Item-0:2", titleChangingOwners: []) == "b:Item-0:2")
        // A clock-like raw title matches the canonical one.
        let clock = ItemIdentity.keys(for: [(namespace: "c", title: "10:45")], titleChangingOwners: [])
        #expect(ItemIdentity.storedKey("c:10:42", titleChangingOwners: []) == clock[0])
    }

    @Test("Stored keys of untitled items match their current keys")
    func storedKeysOfUntitledItemsMatch() {
        let items: [ItemIdentity.Item] = [
            (namespace: "d", title: ""),
            (namespace: "d", title: ""),
            (namespace: "d", title: ""),
            (namespace: "e", title: ""),
        ]
        let keys = ItemIdentity.keys(for: items, titleChangingOwners: [])
        #expect(keys == ["d", "d:2", "d:3", "e"])
        for key in keys {
            #expect(ItemIdentity.storedKey(key, titleChangingOwners: []) == key)
        }
        #expect(ItemIdentity.storedKey("d:10", titleChangingOwners: []) == "d:10")
        // Occurrences start at 2 without a leading zero; other digits are earlier raw titles.
        #expect(ItemIdentity.storedKey("d:0", titleChangingOwners: []) == "d:#")
        #expect(ItemIdentity.storedKey("d:1", titleChangingOwners: []) == "d:#")
        #expect(ItemIdentity.storedKey("d:01", titleChangingOwners: []) == "d:#")
    }

    @Test("Stored values of stale keys never outrank the current key")
    func storedValuesPreferCurrentKey() {
        // The first run stored a canonical title; the app was later learned as title-changing.
        let stored = ["a:Mon # Oct": 1, "a:#1": 0, "a:Mail 3": 2, "b:Sync 3": 1, "b:Sync 5": 2]
        let values = ItemIdentity.storedValues(stored, titleChangingOwners: ["a"])
        #expect(values == ["a:#1": 0, "b:Sync #": 1])
        // Without the current key, the stale key that sorts first wins.
        let stale = ItemIdentity.storedValues(["a:Mon # Oct": 1, "a:Mail 3": 2], titleChangingOwners: ["a"])
        #expect(stale == ["a:#1": 2])
    }

    // MARK: First-line titles

    @Test("A title of several lines is known by its first line")
    func firstLineIsTheIdentity() {
        let cases: [(String, String)] = [
            ("OneDrive - Personal\nSynced", "OneDrive - Personal"),
            ("OneDrive - Personal\nSyncing 3 files", "OneDrive - Personal"),
            ("OneDrive - Personal\r\nSynced", "OneDrive - Personal"),
            ("OneDrive - Personal\rSynced", "OneDrive - Personal"),
            ("OneDrive - Personal\u{2028}Synced", "OneDrive - Personal"),
            ("OneDrive - Personal\u{2029}Synced", "OneDrive - Personal"),
            ("OneDrive - Personal\u{85}Synced", "OneDrive - Personal"),
            ("OneDrive - Personal\u{0B}Synced", "OneDrive - Personal"),
            ("  OneDrive - Personal \nSynced", "OneDrive - Personal"),
            ("Mail 3\nUnread", "Mail #"),
            ("a\tb\n", "a\tb"),
            ("\t x \ny", "x"),
            ("\u{00A0}x\u{2003}\ny", "x"),
            // A blank first line leaves the whole title.
            ("\nSynced 3", "\nSynced #"),
            ("  \nSynced", "  \nSynced"),
            ("Item-0\nLoading", "Item-0"),
        ]
        for (title, expected) in cases {
            #expect(Self.canonical(title) == expected, "\(title)")
        }
    }

    @Test("A multi-line title keeps one key and earlier stored keys still match")
    func firstLineKeysMatchStoredKeys() {
        let synced: [ItemIdentity.Item] = [(namespace: "ns", title: "OneDrive - Personal\nSynced")]
        let syncing: [ItemIdentity.Item] = [(namespace: "ns", title: "OneDrive - Personal\nSyncing 3 files")]
        let key = ItemIdentity.keys(for: synced, titleChangingOwners: [])
        #expect(key == ["ns:OneDrive - Personal"])
        #expect(ItemIdentity.keys(for: syncing, titleChangingOwners: []) == key)
        // A key of an earlier version holds the raw title with its second line.
        #expect(ItemIdentity.storedKey("ns:OneDrive - Personal\nSynced", titleChangingOwners: []) == "ns:OneDrive - Personal")
        #expect(ItemIdentity.storedKey("ns:OneDrive - Personal", titleChangingOwners: []) == "ns:OneDrive - Personal")
        // Such an app is not learned as title-changing.
        let learned = ItemIdentity.learnTitleChangingOwners(previous: synced, current: syncing, excluding: [])
        #expect(learned.isEmpty)
    }

    @Test("Stored multi-line keys that differ only after the first line stay apart")
    func multiLineKeysStayApart() {
        let values = ItemIdentity.storedValues(["ns:A\nB": 0, "ns:A\nC": 1], titleChangingOwners: [])
        #expect(values == ["ns:A": 0, "ns:A:2": 1])
        // The current keys of such items.
        let items: [ItemIdentity.Item] = [(namespace: "ns", title: "A\nB"), (namespace: "ns", title: "A\nC")]
        #expect(ItemIdentity.keys(for: items, titleChangingOwners: []) == ["ns:A", "ns:A:2"])
        // The known items map the same way.
        let map = ItemIdentity.storedKeyMap(["ns:A\nC", "ns:A\nB", "other:Mail 3"], titleChangingOwners: [])
        #expect(map == ["ns:A\nB": "ns:A", "ns:A\nC": "ns:A:2", "other:Mail 3": "other:Mail #"])
        // A number an occurrence key already holds is skipped.
        let withOccurrence = ItemIdentity.storedKeyMap(["ns:A\nB", "ns:A\nB:2", "ns:A\nC"], titleChangingOwners: [])
        #expect(withOccurrence == ["ns:A\nB": "ns:A", "ns:A\nB:2": "ns:A:2", "ns:A\nC": "ns:A:3"])
        // Once a key of this version exists for the first line, the old keys are stale: no
        // numbers are made up for them, and the current value wins.
        let current = ItemIdentity.storedValues(["ns:A": 2, "ns:A\nB": 0, "ns:A\nC": 1], titleChangingOwners: [])
        #expect(current == ["ns:A": 2])
    }

    @Test("A stored multi-line key with an occurrence keeps its occurrence on the first line")
    func multiLineOccurrenceKeys() {
        #expect(ItemIdentity.storedKey("ns:A\nb:2", titleChangingOwners: []) == "ns:A:2")
        #expect(ItemIdentity.storedKey("ns:Status\nA:12", titleChangingOwners: []) == "ns:Status:12")
        // The current keys of the same two items.
        let items: [ItemIdentity.Item] = [(namespace: "ns", title: "Status\nA"), (namespace: "ns", title: "Status\nA")]
        #expect(ItemIdentity.keys(for: items, titleChangingOwners: []) == ["ns:Status", "ns:Status:2"])
        // Both stored sections survive the update apart.
        let values = ItemIdentity.storedValues(["ns:Status\nA": 1, "ns:Status\nA:2": 2], titleChangingOwners: [])
        #expect(values == ["ns:Status": 1, "ns:Status:2": 2])
        // A raw title of an earlier version that ends in a number is not an occurrence.
        #expect(ItemIdentity.storedKey("ns:Line1\nTime 10:12", titleChangingOwners: []) == "ns:Line1")
        #expect(ItemIdentity.storedKey("ns:Sync\nUp 3:2", titleChangingOwners: []) == "ns:Sync")
    }

    // MARK: Pinned Control Center controls

    private static let agent = "com.apple.MenuBarAgent"
    private static let screenshot = ":com.apple.screenshot.launcher:com.apple.controls.screenshot:com.apple.controls.screenshot.capture-custom"
    private static let uuidA = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
    private static let uuidB = "0E984725-C51C-4BF4-9960-E1C80E27ABA0"

    @Test("A pinned control keeps one title whatever UUID macOS gives it")
    func pinnedControlIgnoresItsUUID() {
        let withA = ItemIdentity.canonicalTitle("\(Self.screenshot):\(Self.uuidA)")
        let withB = ItemIdentity.canonicalTitle("\(Self.screenshot):\(Self.uuidB)")
        #expect(withA == withB)
        #expect(withA == ItemIdentity.canonicalTitle(Self.screenshot))
        #expect(withA == Self.screenshot)
        // A digit inside the control's own name is not replaced.
        let timer = ":com.apple.timer2.launcher:com.apple.controls.timer2:com.apple.controls.timer2.start"
        #expect(ItemIdentity.canonicalTitle("\(timer):\(Self.uuidA)") == timer)
    }

    @Test("Two pinned controls of one kind get an occurrence number that survives storage")
    func pinnedControlKeysSurviveStorage() {
        let timer = ":com.apple.timer2.launcher:com.apple.controls.timer2:com.apple.controls.timer2.start"
        for control in [Self.screenshot, timer] {
            let items: [ItemIdentity.Item] = [
                (namespace: Self.agent, title: "\(control):\(Self.uuidA)"),
                (namespace: Self.agent, title: "\(control):\(Self.uuidB)"),
            ]
            let base = "\(Self.agent):\(control)"
            let keys = ItemIdentity.keys(for: items, titleChangingOwners: [])
            #expect(keys == [base, "\(base):2"])
            for key in keys {
                #expect(ItemIdentity.storedKey(key, titleChangingOwners: []) == key)
            }
            // A key stored with the instance UUID matches the current key.
            #expect(ItemIdentity.storedKey("\(base):\(Self.uuidA)", titleChangingOwners: []) == base)
        }
    }

    // MARK: Launch placeholders

    @Test("The launch placeholder is Item- and a number")
    func placeholderTitles() {
        for title in ["Item-0", "Item-12", "Item-305"] {
            #expect(ItemIdentity.isPlaceholderTitle(title))
        }
        for title in ["Item-", "item-0", "Item-0a", "Item-0\n", " Item-0", "Item--1", "Item-٣", "Item-３", "Item 0", "OneDrive", ""] {
            #expect(!ItemIdentity.isPlaceholderTitle(title), "\(title)")
        }
    }

    @Test("An app finishing its launch is not learned as title-changing")
    func placeholderChangeIsNotLearned() {
        func learns(_ previous: [String], _ current: [String]) -> Bool {
            !ItemIdentity.learnTitleChangingOwners(
                previous: previous.map { (namespace: "a", title: $0) },
                current: current.map { (namespace: "a", title: $0) },
                excluding: []
            ).isEmpty
        }
        #expect(!learns(["Item-0"], ["OneDrive"]))
        #expect(!learns(["OneDrive"], ["Item-0"]))
        #expect(!learns(["Item-1"], ["Item-0"]))
        #expect(!learns(["Item-0", "Sync"], ["OneDrive", "Sync"]))
        #expect(learns(["One"], ["Two"]))
        #expect(learns(["Mon 3 Oct"], ["Tue 4 Oct"]))
        // A placeholder that stays while another title changes does not stop learning.
        #expect(learns(["Item-0", "One"], ["Item-0", "Two"]))
    }

    @Test("The placeholder rule holds for each app on its own")
    func placeholderRuleIsPerNamespace() {
        let learned = ItemIdentity.learnTitleChangingOwners(
            previous: [(namespace: "a", title: "Item-0"), (namespace: "b", title: "One")],
            current: [(namespace: "a", title: "OneDrive"), (namespace: "b", title: "Two")],
            excluding: []
        )
        #expect(learned == ["b"])
    }

    // MARK: holzBar's own items

    @Test("holzBar's own items are never learned, they are keyed by autosave name")
    func ownItemsAreNeverLearned() {
        // holzBar tags its items by their autosave names, which are identifiers and never live
        // titles. Learning them would key them by position and break profile and rule keys.
        let own = "com.holzcloud.holzBar"
        let previous: [ItemIdentity.Item] = [(namespace: own, title: "Always"), (namespace: own, title: "Hidden")]
        let current: [ItemIdentity.Item] = [(namespace: own, title: "Visible"), (namespace: own, title: "Other")]
        #expect(ItemIdentity.learnTitleChangingOwners(previous: previous, current: current, excluding: [own]).isEmpty)
        // The exclusion is what protects them: without it the same reads would be learned.
        #expect(ItemIdentity.learnTitleChangingOwners(previous: previous, current: current, excluding: []) == [own])
    }

    @Test("A widget or a Dock badges item is one item whatever it shows")
    func widgetKeysIgnoreWhatTheyShow() {
        let own = "com.holzcloud.holzBar"
        let clock = WidgetDefinition.autosaveNamePrefix + "0F8B5C3E-7A41-4D6B-9C2E-1A3B5D7F9E02"
        let battery = WidgetDefinition.autosaveNamePrefix + "A1B2C3D4-E5F6-4789-8ABC-DEF012345678"
        let badge = DockBadgeItemName.app("com.example.mail")
        let group = DockBadgeItemName.group(UUID(uuidString: "11111111-2222-4333-8444-555555555555") ?? UUID())
        let names = [clock, battery, badge, group]

        // The tag rule and the learner exclusion ask the same question, and every name passes it.
        for name in names {
            #expect(OwnArrangedItem.isAutosaveName(name))
            // The autosave name is an identifier, so canonicalising it keeps it as it is, digits and all.
            #expect(ItemIdentity.canonicalTitle(name) == name)
        }

        // Two items of holzBar keep two keys, in either order, and a third-party app that is known to
        // change its title does not move them.
        let owners = ItemIdentity.titleChangingOwners(learned: ["com.example.chat"])
        for order in [names, names.reversed()] {
            let items: [ItemIdentity.Item] = order.map { (namespace: own, title: $0) }
            let keys = ItemIdentity.keys(for: items, titleChangingOwners: owners)
            #expect(Set(keys).count == names.count)
            #expect(keys == ItemIdentity.keys(for: items, titleChangingOwners: []))
            for (name, key) in zip(order, keys) {
                #expect(key == "\(own):\(name)")
            }
        }
    }

    // MARK: Unread counts as the whole title

    @Test("A title that is only an unread count keeps one key while the count changes")
    func countOnlyTitle() {
        func key(_ title: String, owners: Set<String> = []) -> String? {
            ItemIdentity.keys(for: [(namespace: "com.example.chat", title: title)], titleChangingOwners: owners).first
        }
        #expect(key("3") == key("12"))
        // "99+" differs from a plain number after canonicalisation, so the learner has to see it.
        #expect(key("12") != key("99+"))
        #expect(ItemIdentity.learnTitleChangingOwners(
            previous: [(namespace: "com.example.chat", title: "12")],
            current: [(namespace: "com.example.chat", title: "99+")],
            excluding: []
        ) == ["com.example.chat"])
        let learned: Set<String> = ["com.example.chat"]
        #expect(key("12", owners: learned) == key("99+", owners: learned))
    }

    // MARK: Known title-changing apps

    private static func knownOwner(_ prefix: String) -> String {
        ItemIdentity.knownTitleChangingOwners.first { $0.lowercased().hasPrefix(prefix) } ?? ""
    }

    @Test("QQ's badge and launch placeholder are one item")
    func qqBadgeIsOneItem() {
        let qq = Self.knownOwner("com.tencent.qq")
        #expect(!qq.isEmpty)
        // The learner refuses the change (placeholder rule) …
        #expect(ItemIdentity.learnTitleChangingOwners(
            previous: [(namespace: qq, title: "Item-0")],
            current: [(namespace: qq, title: "99+")],
            excluding: []
        ).isEmpty)
        // … yet the known list keys both titles alike.
        let owners = ItemIdentity.titleChangingOwners(learned: [])
        #expect(ItemIdentity.keys(for: [(namespace: qq, title: "Item-0")], titleChangingOwners: owners) == ["\(qq):#1"])
        #expect(ItemIdentity.keys(for: [(namespace: qq, title: "99+")], titleChangingOwners: owners) == ["\(qq):#1"])
        #expect(ItemIdentity.storedKey("\(qq):Item-0", titleChangingOwners: owners) == "\(qq):#1")
    }

    @Test("WeChat's count-only title is one item")
    func weChatCountIsOneItem() {
        let weChat = Self.knownOwner("com.tencent.xinwechat")
        #expect(!weChat.isEmpty)
        let owners = ItemIdentity.titleChangingOwners(learned: [])
        #expect(ItemIdentity.keys(for: [(namespace: weChat, title: "")], titleChangingOwners: owners) == ["\(weChat):#1"])
        #expect(ItemIdentity.keys(for: [(namespace: weChat, title: "99+")], titleChangingOwners: owners) == ["\(weChat):#1"])
        #expect(ItemIdentity.storedKey("\(weChat):#+", titleChangingOwners: owners) == "\(weChat):#1")
    }

    @Test("Known apps join the learned ones")
    func knownOwnersJoinLearned() {
        #expect(ItemIdentity.titleChangingOwners(learned: ["a"]) == Set(["a"]).union(ItemIdentity.knownTitleChangingOwners))
        #expect(ItemIdentity.titleChangingOwners(learned: []) == ItemIdentity.knownTitleChangingOwners)
    }

    @Test("The known apps are QQ and WeChat, by their App Store bundle identifiers")
    func knownOwnersAreVerified() {
        #expect(ItemIdentity.knownTitleChangingOwners == ["com.tencent.qq", "com.tencent.xinWeChat"])
    }
}
