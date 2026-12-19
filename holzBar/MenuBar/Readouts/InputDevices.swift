//
//  InputDevices.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import AudioToolbox
import CoreAudio
import Foundation

/// The Mac's sound inputs, listed, read and switched through public CoreAudio.
///
/// This is the only file of the input row that calls CoreAudio. It lists the devices, reads which
/// one is the default and writes the default; it never starts an input, a capture or any I/O, so
/// macOS asks for no microphone access. Every call checks its status and answers `nil`, `false`
/// or an empty value on a failure; nothing traps. A device's name can be a person's headphones:
/// names stay in memory, are never logged and are never stored. The helpers that read a device's
/// properties are those of ``OutputVolume``.
nonisolated enum InputDevices {
    /// The devices and the default input read together, for the main actor to show.
    nonisolated struct Reading: Equatable, Sendable {
        let devices: [AudioInputDevice]
        let currentUID: String?
    }

    // MARK: Reading

    /// Every sound device the system reports, as the input list wants it. A device whose UID
    /// cannot be read is skipped, and a failure to read the list gives an empty list.
    static func devices() -> [AudioInputDevice] {
        OutputVolume.deviceIDs().compactMap { device in
            guard let uid = OutputVolume.uid(of: device) else {
                return nil
            }
            return AudioInputDevice(
                uid: uid,
                name: OutputVolume.name(of: device) ?? uid,
                inputChannels: inputChannelCount(of: device),
                isHidden: OutputVolume.readUInt32(device, selector: kAudioDevicePropertyIsHidden) == 1,
                transport: OutputVolume.transport(of: device)
            )
        }
    }

    /// The UID of the default input device, or `nil` when there is none.
    static func defaultInputUID() -> String? {
        var address = OutputVolume.address(kAudioHardwarePropertyDefaultInputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != AudioObjectID(kAudioObjectUnknown) else {
            return nil
        }
        return OutputVolume.uid(of: device)
    }

    /// The devices and the default input, read away from the main actor.
    @concurrent
    static func read() async -> Reading {
        Reading(devices: devices(), currentUID: defaultInputUID())
    }

    // MARK: Switching

    /// Makes the device with this UID the default input, and only the default input: the output
    /// and the output of system sounds stay as the user set them. The system decides; the caller
    /// reads the default back. Answers whether the system accepted the call.
    @discardableResult
    static func setDefaultInput(uid: String) -> Bool {
        guard
            let device = OutputVolume.deviceIDs().first(where: {
                OutputVolume.uid(of: $0) == uid && inputChannelCount(of: $0) > 0
            })
        else {
            return false
        }
        var address = OutputVolume.address(kAudioHardwarePropertyDefaultInputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var value = device
        return AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioObjectID>.size),
            &value
        ) == noErr
    }

    /// The number of input channels of a device, 0 for a loudspeaker or when it cannot be read.
    private static func inputChannelCount(of device: AudioObjectID) -> Int {
        var address = OutputVolume.address(
            kAudioDevicePropertyStreamConfiguration,
            scope: AudioObjectPropertyScope(kAudioObjectPropertyScopeInput)
        )
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let list = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { list.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, list) == noErr else {
            return 0
        }
        let buffers = UnsafeMutableAudioBufferListPointer(list.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

extension InputDevices {
    /// Tells the row that the default input or the list of devices changed, while the hub is open.
    ///
    /// It listens on the system object to the default input device and to the list of devices (a
    /// headset that is plugged in or out). Every block runs on the main queue. ``stop()`` removes
    /// every block it added with the same object, address and queue; nothing outlives it, and
    /// nothing is polled.
    @MainActor
    final class Listener {
        /// One block added to CoreAudio, with what removes it again.
        private struct Registration {
            let object: AudioObjectID
            let address: AudioObjectPropertyAddress
            let block: AudioObjectPropertyListenerBlock
        }

        private var registrations = [Registration]()
        private var onChange: (@MainActor () -> Void)?

        /// Whether the listeners are added.
        var isRunning: Bool {
            onChange != nil
        }

        /// Adds the listeners. Does nothing when they are already added.
        func start(onChange: @escaping @MainActor () -> Void) {
            guard !isRunning else {
                return
            }
            self.onChange = onChange
            let system = AudioObjectID(kAudioObjectSystemObject)
            for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
                let address = OutputVolume.address(selector, scope: kAudioObjectPropertyScopeGlobal)
                if let registration = register(system, address) {
                    registrations.append(registration)
                }
            }
        }

        /// Removes every listener. Does nothing when none is added.
        func stop() {
            for registration in registrations {
                var address = registration.address
                AudioObjectRemovePropertyListenerBlock(registration.object, &address, DispatchQueue.main, registration.block)
            }
            registrations.removeAll()
            onChange = nil
        }

        /// Adds one block on the main queue. A block that CoreAudio refused is not kept.
        private func register(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Registration? {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.onChange?()
                }
            }
            var address = address
            guard AudioObjectAddPropertyListenerBlock(object, &address, DispatchQueue.main, block) == noErr else {
                return nil
            }
            return Registration(object: object, address: address, block: block)
        }
    }
}
