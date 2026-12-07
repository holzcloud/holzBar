// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("ControlCenterControl")
struct ControlCenterControlTests {
    // Control identities as macOS 27.2 records them for controls pinned on this Mac: an empty
    // device part, the container bundle, the extension bundle and the kind.
    private static let screenshot = ":com.apple.screenshot.launcher:com.apple.controls.screenshot:com.apple.controls.screenshot.capture-screen"
    private static let darkMode = ":com.apple.controlcenter:com.apple.controls.display:com.apple.controls.display.dark-mode"
    private static let stageManager = ":com.apple.WindowManager:com.apple.WindowManager.controls:com.apple.windowmanager.stagemanager"
    // A control whose names hold a digit, as the kept fixture of `ItemIdentityTests` has it (no
    // such control was pinned on this Mac), and a third-party control of the same shape.
    private static let timer = ":com.apple.timer2.launcher:com.apple.controls.timer2:com.apple.controls.timer2.start"
    private static let thirdParty = ":com.example.app:com.example.app.controls:com.example.app.controls.toggle"
    private static let controls = [screenshot, darkMode, stageManager, timer, thirdParty]

    private static func uuid() -> String {
        UUID().uuidString
    }

    @Test("A control's title has the shape with and without its instance UUID")
    func pinnedControlShape() {
        for control in Self.controls {
            #expect(ControlCenterControl.isPinnedControlTitle(control))
            #expect(ControlCenterControl.isPinnedControlTitle("\(control):\(Self.uuid())"))
            #expect(ControlCenterControl.isPinnedControlTitle("\(control):\(Self.uuid().lowercased())"))
        }
    }

    @Test("A trailing part that is not a UUID, or one part too many, breaks the shape")
    func wrongTrailingPart() {
        for control in Self.controls {
            #expect(!ControlCenterControl.isPinnedControlTitle("\(control):not-a-uuid"))
            #expect(!ControlCenterControl.isPinnedControlTitle("\(control):"))
            #expect(!ControlCenterControl.isPinnedControlTitle("\(control):\(Self.uuid()):extra"))
            #expect(!ControlCenterControl.isPinnedControlTitle("\(control):\(Self.uuid()):\(Self.uuid())"))
        }
    }

    @Test("Other titles do not have the shape")
    func otherTitlesAreNot() {
        let titles = [
            "com.apple.menuextra.clock",
            "com.apple.menuextra.wifi",
            "",
            ":",
            ":::",
            "a:b:c:d",
            "a:b:c:d:\(Self.uuid())",
            // Empty mandatory parts.
            "::com.apple.controls.screenshot:com.apple.controls.screenshot.capture-screen",
            ":com.apple.screenshot.launcher::com.apple.controls.screenshot.capture-screen",
            ":com.apple.screenshot.launcher:com.apple.controls.screenshot:",
            // Too few parts.
            ":com.apple.screenshot.launcher:com.apple.controls.screenshot",
            ":com.apple.screenshot.launcher",
            ":\(Self.uuid())",
            "Mail 3",
            "10:42",
            "Item-0",
        ]
        for title in titles {
            #expect(!ControlCenterControl.isPinnedControlTitle(title), "\(title)")
        }
    }

    @Test("Only the hosting process's items are pinned controls")
    func namespaceIsChecked() {
        let control = "\(Self.screenshot):\(Self.uuid())"
        #expect(ControlCenterControl.isPinnedControl(namespace: ControlCenterControl.namespace, title: Self.screenshot))
        #expect(ControlCenterControl.isPinnedControl(namespace: ControlCenterControl.namespace, title: control))
        #expect(!ControlCenterControl.isPinnedControl(namespace: "com.example.app", title: control))
        #expect(!ControlCenterControl.isPinnedControl(namespace: "com.example.app", title: Self.screenshot))
        #expect(!ControlCenterControl.isPinnedControl(namespace: ControlCenterControl.namespace, title: "com.apple.menuextra.clock"))
        #expect(!ControlCenterControl.isPinnedControl(namespace: "", title: ""))
    }

    @Test("The hosting process is the menu bar agent")
    func verifiedNamespace() {
        #expect(ControlCenterControl.namespace == "com.apple.MenuBarAgent")
    }

    @Test("The identity title leaves out the instance UUID")
    func identityDropsTheUUID() {
        for control in Self.controls {
            let first = ControlCenterControl.identityTitle("\(control):\(Self.uuid())")
            let second = ControlCenterControl.identityTitle("\(control):\(Self.uuid())")
            #expect(first == control)
            #expect(second == control)
            #expect(ControlCenterControl.identityTitle(control) == control)
        }
    }

    @Test("Other titles are their own identity title, and applying it twice changes nothing")
    func identityOfOtherTitles() {
        let titles = [
            "Mail 3",
            "",
            "com.apple.menuextra.clock",
            "a:b:c:d:\(Self.uuid())",
            "\(Self.screenshot):not-a-uuid",
            "\(Self.screenshot):\(Self.uuid()):extra",
        ]
        for title in titles {
            #expect(ControlCenterControl.identityTitle(title) == title)
        }
        for title in titles + Self.controls.map({ "\($0):\(Self.uuid())" }) {
            let once = ControlCenterControl.identityTitle(title)
            #expect(ControlCenterControl.identityTitle(once) == once)
        }
    }
}
