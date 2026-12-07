//
//  HotkeyRegistry.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2023-2025 Jordan Baird and Ice contributors
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Carbon.HIToolbox
import Cocoa
import OSLog

/// An object that manages the registration, storage, and unregistration of hotkeys.
final class HotkeyRegistry {
    /// The event kinds that a hotkey can be registered for.
    enum EventKind {
        case keyUp
        case keyDown

        fileprivate init?(event: EventRef) {
            switch Int(GetEventKind(event)) {
            case kEventHotKeyPressed:
                self = .keyDown
            case kEventHotKeyReleased:
                self = .keyUp
            default:
                return nil
            }
        }
    }

    /// An object that stores the information needed to cancel a registration.
    private final class Registration {
        let eventKind: EventKind
        let key: KeyCode
        let modifiers: Modifiers
        let hotKeyID: EventHotKeyID
        var hotKeyRef: EventHotKeyRef?
        let handler: () -> Void

        init(
            eventKind: EventKind,
            key: KeyCode,
            modifiers: Modifiers,
            hotKeyID: EventHotKeyID,
            hotKeyRef: EventHotKeyRef,
            handler: @escaping () -> Void
        ) {
            self.eventKind = eventKind
            self.key = key
            self.modifiers = modifiers
            self.hotKeyID = hotKeyID
            self.hotKeyRef = hotKeyRef
            self.handler = handler
        }
    }

    // The same four-character code as the original Ice's; the two apps never run together.
    private let signature = OSType(HotkeyStorage.signature)

    private var eventHandlerRef: EventHandlerRef?

    /// The identifier of the next registration.
    private var nextID: UInt32 = 0

    private var registrations = [UInt32: Registration]()

    /// Tasks that follow menu tracking, so hotkeys pause while a menu is open.
    private var menuTrackingTasks = [Task<Void, Never>]()

    /// Installs the global event handler reference, if it isn't already installed.
    private func installIfNeeded() -> OSStatus {
        guard eventHandlerRef == nil else {
            return noErr
        }

        let handler: EventHandlerUPP = { _, event, userData in
            guard
                let event,
                let userData
            else {
                return OSStatus(eventNotHandledErr)
            }
            let registry = Unmanaged<HotkeyRegistry>.fromOpaque(userData).takeUnretainedValue()
            return registry.performEventHandler(for: event)
        }

        let eventTypes: [EventTypeSpec] = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]

        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            handler,
            eventTypes.count,
            eventTypes,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
        // Follow menu tracking only once the handler stands, so a failed install never leaves
        // tasks behind that the next attempt would double.
        if status == noErr {
            menuTrackingTasks.forEach { $0.cancel() }
            menuTrackingTasks = [
                Task { [weak self] in
                    for await _ in NotificationCenter.default.notifications(named: NSMenu.didBeginTrackingNotification) {
                        self?.menuDidBeginTracking()
                    }
                },
                Task { [weak self] in
                    for await _ in NotificationCenter.default.notifications(named: NSMenu.didEndTrackingNotification) {
                        self?.menuDidEndTracking()
                    }
                },
            ]
        }
        return status
    }

    /// How many menus are being tracked, a menu and its open submenus each counting once.
    private var menuTrackingDepth = 0

    private func menuDidBeginTracking() {
        menuTrackingDepth += 1
        unregisterAndRetainAll()
    }

    private func menuDidEndTracking() {
        menuTrackingDepth = max(0, menuTrackingDepth - 1)
        // Hotkeys come back only when the outermost menu closes.
        if menuTrackingDepth == 0 {
            registerAllRetained()
        }
    }

    /// Registers the given hotkey for the given event kind and returns the
    /// identifier of the registration on success.
    ///
    /// The returned identifier can be used to unregister the hotkey using
    /// the ``unregister(_:)`` function.
    ///
    /// - Parameters:
    ///   - hotkey: The hotkey to register the handler with.
    ///   - eventKind: The event kind to register the handler with.
    ///   - handler: The handler to perform when `hotkey` is triggered with
    ///     the event kind specified by `eventKind`.
    ///
    /// - Returns: The registration's identifier on success, `nil` on failure.
    @MainActor
    func register(hotkey: Hotkey, eventKind: EventKind, handler: @escaping () -> Void) -> UInt32? {
        defer {
            nextID += 1
        }

        guard let keyCombination = hotkey.keyCombination else {
            Logger.hotkeys.error("Hotkey does not have a valid key combination")
            return nil
        }

        if #available(macOS 15.0, *), keyCombination.modifiers.rejection(refusesOptionOnly: true) == .optionOnly {
            Logger.hotkeys.error("Hotkey not registered: macOS 15 and later do not register hotkeys whose only modifiers are Option, or Option and Shift")
            return nil
        }

        // A value out of range must not trap (jordanbaird/Ice#985).
        guard
            let keyCode = UInt32(exactly: keyCombination.key.rawValue),
            let modifierFlags = UInt32(exactly: keyCombination.modifiers.carbonFlags)
        else {
            Logger.hotkeys.error("Hotkey not registered: key code \(keyCombination.key.rawValue, privacy: .public) cannot be registered")
            return nil
        }

        var status = installIfNeeded()

        guard status == noErr else {
            Logger.hotkeys.error("Hotkey event handler installation failed with status \(status, privacy: .public)")
            return nil
        }

        let id = nextID

        guard registrations[id] == nil else {
            Logger.hotkeys.error("Hotkey already registered for id \(id, privacy: .public)")
            return nil
        }

        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        var hotKeyRef: EventHotKeyRef?
        status = RegisterEventHotKey(
            keyCode,
            modifierFlags,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr else {
            Logger.hotkeys.error("Hotkey registration failed with status \(status, privacy: .public)")
            return nil
        }

        guard let hotKeyRef else {
            Logger.hotkeys.error("Hotkey registration failed due to invalid EventHotKeyRef")
            return nil
        }

        let registration = Registration(
            eventKind: eventKind,
            key: keyCombination.key,
            modifiers: keyCombination.modifiers,
            hotKeyID: hotKeyID,
            hotKeyRef: hotKeyRef,
            handler: handler
        )
        registrations[id] = registration

        return id
    }

    /// Unregisters the key combination with the given identifier, retaining
    /// its registration in an inactive state.
    private func retainedUnregister(_ id: UInt32) {
        guard let registration = registrations[id] else {
            Logger.hotkeys.error("No registered key combination for id \(id, privacy: .public)")
            return
        }
        guard let hotKeyRef = registration.hotKeyRef else {
            // Already inactive.
            return
        }
        let status = UnregisterEventHotKey(hotKeyRef)
        guard status == noErr else {
            Logger.hotkeys.error("Hotkey unregistration failed with status \(status, privacy: .public)")
            return
        }
        registration.hotKeyRef = nil
    }

    /// Unregisters the key combination with the given identifier.
    ///
    /// - Parameter id: An identifier returned from a call to the
    ///   ``register(hotkey:eventKind:handler:)`` function.
    func unregister(_ id: UInt32) {
        retainedUnregister(id)
        registrations.removeValue(forKey: id)
    }

    /// Unregisters all key combinations, retaining their registrations
    /// in an inactive state.
    private func unregisterAndRetainAll() {
        for (id, registration) in registrations where registration.hotKeyRef != nil {
            retainedUnregister(id)
        }
    }

    /// Registers all registrations that were retained during a call to
    /// ``retainedUnregister(_:)``
    private func registerAllRetained() {
        for registration in registrations.values {
            guard registration.hotKeyRef == nil else {
                continue
            }

            guard
                let keyCode = UInt32(exactly: registration.key.rawValue),
                let modifierFlags = UInt32(exactly: registration.modifiers.carbonFlags)
            else {
                registrations.removeValue(forKey: registration.hotKeyID.id)
                Logger.hotkeys.error("Hotkey not registered: key code \(registration.key.rawValue, privacy: .public) cannot be registered")
                continue
            }

            var hotKeyRef: EventHotKeyRef?
            let status = RegisterEventHotKey(
                keyCode,
                modifierFlags,
                registration.hotKeyID,
                GetEventDispatcherTarget(),
                0,
                &hotKeyRef
            )

            guard
                status == noErr,
                let hotKeyRef
            else {
                // Keep the registration inactive: the next end of menu tracking tries again,
                // so a transient failure does not leave the hotkey dead.
                Logger.hotkeys.error("Hotkey registration failed with status \(status, privacy: .public)")
                continue
            }

            registration.hotKeyRef = hotKeyRef
        }
    }

    /// Retrieves and performs the event handler stored under the
    /// identifier for the specified event.
    private func performEventHandler(for event: EventRef?) -> OSStatus {
        guard let event else {
            return OSStatus(eventNotHandledErr)
        }

        // create a hot key id from the event
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )

        // make sure creation was successful
        guard status == noErr else {
            return status
        }

        // make sure the event signature matches our signature and
        // that an event handler is registered for the event
        guard
            hotKeyID.signature == signature,
            let registration = registrations[hotKeyID.id],
            registration.eventKind == EventKind(event: event)
        else {
            return OSStatus(eventNotHandledErr)
        }

        // all checks passed; perform the event handler
        registration.handler()

        return noErr
    }
}
