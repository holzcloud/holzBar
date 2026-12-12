// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("FocusFilterBinding")
struct FocusFilterBindingTests {
    @Test("A Focus that turns on applies its profile")
    func appliesProfile() {
        var binding = FocusFilterBinding()
        #expect(binding.profileToApply(requested: "Work", current: "Home") == "Work")
        #expect(binding.applied == "Work")
        #expect(binding.previous == "Home")
    }

    @Test("The profile that is already applied is not applied again")
    func skipsActiveProfile() {
        var binding = FocusFilterBinding()
        #expect(binding.profileToApply(requested: "Work", current: "Work") == nil)
        #expect(binding.applied == "Work")
    }

    @Test("The previous profile comes back when the Focus ends")
    func restoresPrevious() {
        var binding = FocusFilterBinding()
        _ = binding.profileToApply(requested: "Work", current: "Home")
        #expect(binding.profileToApply(requested: nil, current: "Work") == "Home")
        #expect(binding.applied == nil)
        #expect(binding.previous == nil)
    }

    @Test("A profile the user chose meanwhile is left alone")
    func respectsUserChange() {
        var binding = FocusFilterBinding()
        _ = binding.profileToApply(requested: "Work", current: "Home")
        #expect(binding.profileToApply(requested: nil, current: "Travel") == nil)
    }

    @Test("A Focus that never applied anything restores nothing")
    func endWithoutStart() {
        var binding = FocusFilterBinding()
        #expect(binding.profileToApply(requested: nil, current: "Home") == nil)
    }

    @Test("One Focus replacing another keeps the profile from before the first")
    func focusReplacesFocus() {
        var binding = FocusFilterBinding()
        _ = binding.profileToApply(requested: "Work", current: "Home")
        #expect(binding.profileToApply(requested: "Sleep", current: "Work") == "Sleep")
        #expect(binding.profileToApply(requested: nil, current: "Sleep") == "Home")
    }

    @Test("A Focus that ends while its profile waits drops it")
    func endsWhileWaiting() {
        var binding = FocusFilterBinding()
        let start = binding.change(requested: "Work", current: "Home", waiting: nil)
        #expect(start == FocusFilterBinding.Change(profile: "Work"))
        let end = binding.change(requested: nil, current: "Home", waiting: "Work")
        #expect(end == FocusFilterBinding.Change(dropsWaiting: true))
        #expect(binding.applied == nil)
        #expect(binding.previous == nil)
    }

    @Test("A Focus without a profile from before drops its waiting profile")
    func endsWhileWaitingWithoutPrevious() {
        var binding = FocusFilterBinding()
        _ = binding.change(requested: "Work", current: nil, waiting: nil)
        let end = binding.change(requested: nil, current: nil, waiting: "Work")
        #expect(end == FocusFilterBinding.Change(dropsWaiting: true))
    }

    @Test("The profile that waited before the Focus comes back when the Focus ends")
    func restoresTheWaitingProfileFromBefore() {
        var binding = FocusFilterBinding()
        _ = binding.change(requested: "Work", current: "Home", waiting: "Travel")
        #expect(binding.previous == "Travel")
        let end = binding.change(requested: nil, current: "Home", waiting: "Work")
        #expect(end == FocusFilterBinding.Change(profile: "Travel", dropsWaiting: true))
    }

    @Test("A Focus asking for the current profile replaces the waiting one of the Focus before")
    func focusReplacesWaitingFocus() {
        var binding = FocusFilterBinding()
        _ = binding.change(requested: "Work", current: "Home", waiting: nil)
        let replacement = binding.change(requested: "Home", current: "Home", waiting: "Work")
        #expect(replacement == FocusFilterBinding.Change(profile: "Home"))
        let end = binding.change(requested: nil, current: "Home", waiting: "Home")
        #expect(end == FocusFilterBinding.Change(dropsWaiting: true))
    }

    @Test("A profile the user asked for meanwhile still waits when the Focus ends")
    func keepsTheWaitingProfileOfTheUser() {
        var binding = FocusFilterBinding()
        _ = binding.change(requested: "Work", current: "Home", waiting: nil)
        let end = binding.change(requested: nil, current: "Home", waiting: "Travel")
        #expect(end == FocusFilterBinding.Change())
    }

    @Test("Nothing to go back to when no profile was applied before")
    func noPreviousProfile() {
        var binding = FocusFilterBinding()
        _ = binding.profileToApply(requested: "Work", current: nil)
        #expect(binding.profileToApply(requested: nil, current: "Work") == nil)
    }
}
