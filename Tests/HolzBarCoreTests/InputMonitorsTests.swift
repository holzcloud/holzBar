// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import HolzBarCore

@Suite("InputMonitors")
struct InputMonitorsTests {
    /// holzBar's default settings: show on click and scroll, smart rehide, the secondary
    /// context menu and showing all sections while dragging on; show on hover off.
    private static let defaults = InputMonitors.Settings(
        showOnClick: true,
        showOnHover: false,
        showOnScroll: true,
        autoRehide: true,
        rehidesSmartly: true,
        secondaryContextMenu: true,
        usesShelf: false,
        showAllSectionsOnUserDrag: true,
        hasCustomAppearance: false
    )

    @Test("Default settings need no mouse-moved tap")
    func defaultSettingsNeedNoMouseMovedTap() {
        let needed = InputMonitors.needed(for: Self.defaults)
        #expect(!needed.contains(.mouseMoved))
    }

    @Test("Show on hover needs the mouse-moved tap")
    func showOnHoverNeedsTheMouseMovedTap() {
        var settings = Self.defaults
        settings.showOnHover = true
        let needed = InputMonitors.needed(for: settings)
        #expect(needed.contains(.mouseMoved))
    }

    @Test("Show on scroll alone needs the scroll monitor")
    func showOnScrollAloneNeedsTheScrollMonitor() {
        let settings = InputMonitors.Settings(showOnScroll: true)
        let needed = InputMonitors.needed(for: settings)
        #expect(needed == [.scrollWheel])
        #expect(!needed.contains(.mouseMoved))
    }

    @Test("Mouse-down is not needed when no click feature is on")
    func mouseDownIsNotNeededWithoutClickFeatures() {
        var settings = Self.defaults
        settings.showOnClick = false
        settings.rehidesSmartly = false
        settings.secondaryContextMenu = false
        settings.showOnHover = false
        let needed = InputMonitors.needed(for: settings)
        #expect(!needed.contains(.mouseDown))

        // Smart rehide alone needs it again; a timed rehide does not.
        settings.rehidesSmartly = true
        let smart = InputMonitors.needed(for: settings)
        #expect(smart.contains(.mouseDown))
        settings.autoRehide = false
        let off = InputMonitors.needed(for: settings)
        #expect(!off.contains(.mouseDown))

        // Show on hover without the Shelf needs it (a click pauses hovering).
        settings.showOnHover = true
        let hover = InputMonitors.needed(for: settings)
        #expect(hover.contains(.mouseDown))
        settings.usesShelf = true
        let hoverWithShelf = InputMonitors.needed(for: settings)
        #expect(!hoverWithShelf.contains(.mouseDown))
    }

    @Test("Drag monitors follow the drag features")
    func dragMonitorsFollowTheDragFeatures() {
        var settings = Self.defaults
        settings.showAllSectionsOnUserDrag = false
        settings.hasCustomAppearance = false
        let none = InputMonitors.needed(for: settings)
        #expect(!none.contains(.mouseDragged))
        #expect(!none.contains(.mouseUp))

        settings.showAllSectionsOnUserDrag = true
        let onDrag = InputMonitors.needed(for: settings)
        #expect(onDrag.isSuperset(of: [.mouseUp, .modifierFlags]))
        #expect(!onDrag.contains(.mouseDragged))

        settings.commandHeld = true
        #expect(InputMonitors.needed(for: settings).contains(.mouseDragged))
        settings.commandHeld = false
        settings.menuBarItemDragUnderway = true
        #expect(InputMonitors.needed(for: settings).contains(.mouseDragged))
    }

    @Test("Default settings watch drags only while Command is held")
    func defaultSettingsWatchDragsOnlyWhileCommandIsHeld() {
        let released = InputMonitors.needed(for: Self.defaults)
        #expect(released.isSuperset(of: [.mouseUp, .modifierFlags]))
        #expect(!released.contains(.mouseDragged))

        var settings = Self.defaults
        settings.commandHeld = true
        #expect(InputMonitors.needed(for: settings) == released.union([.mouseDragged]))
    }

    @Test("A menu bar item drag keeps its monitors after Command was released")
    func itemDragKeepsItsMonitorsWithoutCommand() {
        var settings = Self.defaults
        settings.menuBarItemDragUnderway = true
        let needed = InputMonitors.needed(for: settings)
        #expect(needed.isSuperset(of: [.mouseDragged, .mouseUp]))
    }

    @Test("A custom appearance alone watches drags like the drag setting")
    func customAppearanceWatchesDragsLikeTheDragSetting() {
        var settings = InputMonitors.Settings(hasCustomAppearance: true)
        #expect(InputMonitors.needed(for: settings) == [.mouseUp, .modifierFlags])
        settings.commandHeld = true
        #expect(InputMonitors.needed(for: settings) == [.mouseUp, .modifierFlags, .mouseDragged])
        settings.commandHeld = false
        settings.menuBarItemDragUnderway = true
        #expect(InputMonitors.needed(for: settings) == [.mouseUp, .modifierFlags, .mouseDragged])
    }

    @Test("Drag in the Menu Bar watches drags without Command")
    func dragInTheMenuBarWatchesDragsWithoutCommand() {
        var settings = Self.defaults
        settings.dragsWithoutCommand = true
        #expect(!settings.commandHeld)
        #expect(InputMonitors.needed(for: settings).isSuperset(of: [.mouseDragged, .mouseUp, .modifierFlags]))
    }

    @Test("Without a drag feature no drag monitor runs")
    func withoutADragFeatureNoDragMonitorRuns() {
        var settings = Self.defaults
        settings.showAllSectionsOnUserDrag = false
        settings.hasCustomAppearance = false
        settings.commandHeld = true
        settings.menuBarItemDragUnderway = true
        settings.dragsWithoutCommand = true
        let needed = InputMonitors.needed(for: settings)
        #expect(!needed.contains(.mouseDragged))
        #expect(!needed.contains(.mouseUp))
        #expect(!needed.contains(.modifierFlags))
    }

    @Test("Saving the user's arrangement needs only the mouse-up monitor")
    func savingTheArrangementNeedsOnlyMouseUp() {
        var settings = Self.defaults
        settings.showAllSectionsOnUserDrag = false
        settings.hasCustomAppearance = false
        settings.savesUserArrangement = true
        let kinds = InputMonitors.needed(for: settings)
        #expect(kinds.contains(.mouseUp))
        #expect(!kinds.contains(.mouseDragged))
    }

    @Test("Where the backend cannot move items, only the restore of the saved order records the arrangement")
    func restoreRecordsTheArrangementWhereItemsCannotMove() {
        #expect(InputMonitors.recordsUserArrangement(backendMovesItems: true, restoresSavedOrder: false))
        #expect(InputMonitors.recordsUserArrangement(backendMovesItems: true, restoresSavedOrder: true))
        #expect(InputMonitors.recordsUserArrangement(backendMovesItems: false, restoresSavedOrder: true))
        #expect(!InputMonitors.recordsUserArrangement(backendMovesItems: false, restoresSavedOrder: false))
    }

    @Test("The restore keeps the mouse-up monitor with Show all sections on drag off, and not without the manager")
    func restoreKeepsTheMouseUpMonitor() {
        var settings = Self.defaults
        settings.showAllSectionsOnUserDrag = false
        settings.hasCustomAppearance = false
        settings.savesUserArrangement = InputMonitors.recordsUserArrangement(backendMovesItems: false, restoresSavedOrder: true)
        let kinds = InputMonitors.needed(for: settings)
        #expect(kinds.contains(.mouseUp))
        #expect(!kinds.contains(.mouseDragged))
        settings.managesMenuBar = false
        #expect(!InputMonitors.needed(for: settings).contains(.mouseUp))
    }

    @Test("Drag in the Menu Bar needs its tap only while the module is on")
    func dragInTheMenuBarNeedsItsTapOnlyWhileOn() {
        #expect(!InputMonitors.needed(for: Self.defaults).contains(.menuBarDrag))
        #expect(!InputMonitors.needed(for: InputMonitors.Settings()).contains(.menuBarDrag))
        #expect(InputMonitors.needed(for: InputMonitors.Settings(dragsWithoutCommand: true)) == [.menuBarDrag])
        var settings = Self.defaults
        settings.dragsWithoutCommand = true
        #expect(InputMonitors.needed(for: settings).contains(.menuBarDrag))
    }

    @Test("A Command-drag that sets the section watches only the modifier keys until Command is held")
    func commandDragWatchesOnlyTheModifierKeys() {
        let idle = InputMonitors.needed(for: InputMonitors.Settings(setsSectionOnCommandDrag: true))
        #expect(idle == [.modifierFlags])
        let held = InputMonitors.needed(for: InputMonitors.Settings(setsSectionOnCommandDrag: true, commandHeld: true))
        #expect(held == [.modifierFlags, .mouseDown, .mouseUp])
        #expect(!held.contains(.mouseDragged))
    }

    @Test("An armed press keeps the mouse monitors after Command was released")
    func armedPressKeepsTheMouseMonitors() {
        let armed = InputMonitors.needed(
            for: InputMonitors.Settings(setsSectionOnCommandDrag: true, commandHeld: false, commandDragArmed: true)
        )
        #expect(armed == [.modifierFlags, .mouseDown, .mouseUp])
        // Once the press is handled and Command is up, they stop again.
        let done = InputMonitors.needed(for: InputMonitors.Settings(setsSectionOnCommandDrag: true))
        #expect(done == [.modifierFlags])
    }

    @Test("Command held or armed without the switch needs nothing")
    func commandWithoutTheSwitchNeedsNothing() {
        let settings = InputMonitors.Settings(commandHeld: true, commandDragArmed: true)
        #expect(InputMonitors.needed(for: settings).isEmpty)
    }

    @Test("The Command-drag flag never removes a monitor another setting needs")
    func commandDragKeepsTheOtherKinds() {
        var settings = Self.defaults
        let without = InputMonitors.needed(for: settings)
        settings.showOnHover = true
        settings.dragsWithoutCommand = true
        settings.savesUserArrangement = true
        let base = InputMonitors.needed(for: settings)
        settings.setsSectionOnCommandDrag = true
        // Command not held: only the modifier-flags monitor is added.
        #expect(InputMonitors.needed(for: settings) == base.union([.modifierFlags]))
        settings.commandHeld = true
        #expect(InputMonitors.needed(for: settings) == base.union([.modifierFlags, .mouseDown, .mouseUp]))
        #expect(InputMonitors.needed(for: settings).isSuperset(of: without))
        var defaults = Self.defaults
        defaults.setsSectionOnCommandDrag = true
        defaults.commandHeld = true
        #expect(InputMonitors.needed(for: defaults) == without.union([.modifierFlags, .mouseDown, .mouseUp, .mouseDragged]))
    }

    @Test("With the menu bar manager off, nothing of its own features needs a monitor")
    func managerOffNeedsNoMonitor() {
        var everything = Self.defaults
        everything.showOnHover = true
        everything.savesUserArrangement = true
        everything.setsSectionOnCommandDrag = true
        everything.countsUsage = true
        everything.commandHeld = true
        #expect(!InputMonitors.needed(for: everything).isEmpty)
        everything.managesMenuBar = false
        #expect(InputMonitors.needed(for: everything).isEmpty)
        // The same settings with the switch on keep what they had.
        everything.managesMenuBar = true
        #expect(InputMonitors.needed(for: everything).contains(.mouseMoved))
        #expect(InputMonitors.needed(for: everything).contains(.mouseDown))
    }

    @Test("With the menu bar manager off, the Drag in the Menu Bar module still gets its monitors")
    func managerOffKeepsDragInTheMenuBar() {
        var settings = InputMonitors.Settings()
        settings.managesMenuBar = false
        settings.dragsWithoutCommand = true
        #expect(InputMonitors.needed(for: settings) == [.menuBarDrag])
        settings.showOnClick = true
        settings.showAllSectionsOnUserDrag = true
        #expect(InputMonitors.needed(for: settings) == [.menuBarDrag])
    }

    @Test("With the menu bar manager off, a custom appearance is decided as before")
    func managerOffKeepsTheAppearanceMonitors() {
        var settings = InputMonitors.Settings()
        settings.hasCustomAppearance = true
        let withManager = InputMonitors.needed(for: settings)
        settings.managesMenuBar = false
        #expect(InputMonitors.needed(for: settings) == withManager)
        #expect(withManager == [.mouseUp, .modifierFlags])
        settings.commandHeld = true
        #expect(InputMonitors.needed(for: settings).contains(.mouseDragged))
    }

    @Test("The default settings need no monitor")
    func defaultSettingsNeedNoMonitor() {
        #expect(InputMonitors.needed(for: InputMonitors.Settings()).isEmpty)
        #expect(!InputMonitors.Settings().setsSectionOnCommandDrag)
    }

    /// A 1440 x 900 screen whose menu bar takes the top 25 points.
    private static let screen = InputMonitors.ScreenStrip(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleMaxY: 875
    )

    @Test("The menu bar strip reaches from the visible frame to the top edge, edges included")
    func stripReachesFromTheVisibleFrameToTheTop() {
        let points = [CGPoint(x: 700, y: 875), CGPoint(x: 700, y: 900), CGPoint(x: 0, y: 880), CGPoint(x: 1440, y: 880)]
        for point in points {
            #expect(InputMonitors.isInMenuBarStrip(point, screens: [Self.screen]), "\(point)")
        }
    }

    @Test("A point below the strip, above or beside the screen, or without a screen is outside")
    func pointsOffTheStripAreOutside() {
        let points = [CGPoint(x: 700, y: 874), CGPoint(x: 700, y: 901), CGPoint(x: -1, y: 880), CGPoint(x: 1441, y: 880)]
        for point in points {
            #expect(!InputMonitors.isInMenuBarStrip(point, screens: [Self.screen]), "\(point)")
        }
        #expect(!InputMonitors.isInMenuBarStrip(CGPoint(x: 700, y: 880), screens: []))
    }

    @Test("The top row of an auto-hidden menu bar is in the strip")
    func topRowOfAnAutoHiddenBarIsInTheStrip() {
        let hidden = InputMonitors.ScreenStrip(frame: Self.screen.frame, visibleMaxY: 900)
        #expect(InputMonitors.isInMenuBarStrip(CGPoint(x: 700, y: 900), screens: [hidden]))
        #expect(!InputMonitors.isInMenuBarStrip(CGPoint(x: 700, y: 899), screens: [hidden]))
    }

    @Test("The strip of a second screen counts as well")
    func stripOfASecondScreenCounts() {
        let second = InputMonitors.ScreenStrip(
            frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
            visibleMaxY: 1055
        )
        let screens = [Self.screen, second]
        #expect(InputMonitors.isInMenuBarStrip(CGPoint(x: 2000, y: 1060), screens: screens))
        #expect(InputMonitors.isInMenuBarStrip(CGPoint(x: 700, y: 880), screens: screens))
        #expect(!InputMonitors.isInMenuBarStrip(CGPoint(x: 700, y: 1060), screens: screens))
        #expect(!InputMonitors.isInMenuBarStrip(CGPoint(x: 2000, y: 880), screens: screens))
    }

    @Test("Show on hover acts in the strip, while an action waits or while hover owns the reveal")
    func hoverActsOnlyWhereItCan() {
        #expect(InputMonitors.hoverMayAct(pointerInStrip: true, hasPendingAction: false, hoverOwnsReveal: false))
        #expect(InputMonitors.hoverMayAct(pointerInStrip: false, hasPendingAction: true, hoverOwnsReveal: false))
        #expect(InputMonitors.hoverMayAct(pointerInStrip: false, hasPendingAction: false, hoverOwnsReveal: true))
        #expect(!InputMonitors.hoverMayAct(pointerInStrip: false, hasPendingAction: false, hoverOwnsReveal: false))
    }

    @Test("The space click monitor runs only where a click can change the space")
    func spaceClickMonitorRunsOnlyWhereNeeded() {
        #expect(!InputMonitors.needsSpaceClickMonitor(isFullscreenSpace: false, screenCount: 1))
        #expect(InputMonitors.needsSpaceClickMonitor(isFullscreenSpace: true, screenCount: 1))
        #expect(InputMonitors.needsSpaceClickMonitor(isFullscreenSpace: false, screenCount: 2))
    }
}
