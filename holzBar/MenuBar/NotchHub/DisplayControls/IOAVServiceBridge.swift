//
//  IOAVServiceBridge.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Idea: DDC/CI on Apple silicon, follows
//  MonitorControl (https://github.com/MonitorControl/MonitorControl, MIT License) and
//  m1ddc by waydabber (https://github.com/waydabber/m1ddc, MIT License)
//

import CoreFoundation
import Darwin
import Foundation
import IOKit

/// The one file of the app that names the undocumented IOKit functions behind DDC/CI on Apple
/// silicon, and the only one that searches the registry for DDC channels.
///
/// This is private API: Apple does not document these functions and may change them with any
/// macOS update. They are here because Apple silicon has no public way to talk DDC/CI to an
/// external monitor, and it is used for the External monitors (DDC) switch of
/// Display controls only. What protects the app:
/// - The functions are looked up at run time with `dlsym`, the first time the bus needs them,
///   never at launch and never through a link, and only while External monitors (DDC) is on:
///   the callers never create the bus otherwise. On a Mac without Apple silicon nothing is
///   looked up. A function is called only when all three were found.
/// - The prototypes are the ones measured on macOS 27.2: create takes an allocator and a
///   registry entry and returns a new object or `NULL`; read and write take the object, a chip
///   address, an offset or data address, a buffer and its length, and return 0 on success.
/// - Every failure is soft: a channel that cannot be created is left out, a failed transfer is
///   a failed result, and the callers count failures and switch the part off by themselves.
/// - The registry search reads three numbers of each monitor (vendor, product, serial) and the
///   names that tie a channel to its display pipe, nothing else. The EDID is never read, and no
///   name, product name or serial string is kept. Every registry object is released.
///
/// The file keeps no observer, starts no timer and logs nothing.
nonisolated struct IOAVServiceBridge: DDCTransport {
    typealias Handle = CFTypeRef

    private typealias CreateFunction = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias TransferFunction = @convention(c) (
        CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32
    ) -> IOReturn

    private let create: CreateFunction
    private let readI2C: TransferFunction
    private let writeI2C: TransferFunction

    /// The class of the registry entries that open a DDC channel to an external display.
    private static let channelClass = "DCPAVServiceProxy"

    /// A channel's `Location` property, and its value when it leads to an external display.
    private static let locationKey = "Location"
    private static let externalLocation = "External"

    /// The class every framebuffer belongs to, and the property only a framebuffer with a
    /// connected monitor carries.
    private static let framebufferClass = "IOMobileFramebuffer"
    private static let displayAttributesKey = "DisplayAttributes"

    /// A failing transfer that takes longer than this went to an address without a device:
    /// such a call returns only after seconds, a working one after a few milliseconds.
    private static let slowFailure: Duration = .milliseconds(250)

    /// Looks the three functions up, or returns `nil` when one of them is missing or this Mac
    /// has no Apple silicon.
    static func load() -> IOAVServiceBridge? {
        #if arch(arm64)
        // `RTLD_DEFAULT` is a macro Swift does not import; `<dlfcn.h>` defines it as
        // `((void *) -2)`, the handle that searches every image loaded in the process.
        let searchAllImages = UnsafeMutableRawPointer(bitPattern: -2)
        guard
            let create = dlsym(searchAllImages, "IOAVServiceCreateWithService"),
            let read = dlsym(searchAllImages, "IOAVServiceReadI2C"),
            let write = dlsym(searchAllImages, "IOAVServiceWriteI2C")
        else {
            return nil
        }
        return IOAVServiceBridge(
            create: unsafeBitCast(create, to: CreateFunction.self),
            readI2C: unsafeBitCast(read, to: TransferFunction.self),
            writeI2C: unsafeBitCast(write, to: TransferFunction.self)
        )
        #else
        return nil
        #endif
    }

    // MARK: DDCTransport

    func discover() -> DDCDiscovery<CFTypeRef> {
        var channels = [DDCRegistryPairing.Channel]()
        var handles = [CFTypeRef]()
        forEachService(matching: IOServiceMatching(Self.channelClass)) { entry in
            if let location = stringProperty(Self.locationKey, of: entry),
               location != Self.externalLocation {
                return
            }
            guard let parentName = parentName(of: entry), let handle = create(nil, entry)?.takeRetainedValue() else {
                return
            }
            channels.append(DDCRegistryPairing.Channel(parentName: parentName))
            handles.append(handle)
        }

        var framebuffers = [DDCRegistryPairing.Framebuffer]()
        let framebufferMatching = IOServiceMatching(Self.framebufferClass) as NSMutableDictionary
        framebufferMatching[kIOPropertyExistsMatchKey] = Self.displayAttributesKey
        forEachService(matching: framebufferMatching) { entry in
            guard let parentName = parentName(of: entry) else {
                return
            }
            framebuffers.append(DDCRegistryPairing.Framebuffer(parentName: parentName, numbers: numbers(of: entry)))
        }

        let pairs = DDCRegistryPairing.pair(channels: channels, framebuffers: framebuffers)
        var numbered = [DDCDisplayMatch.Framebuffer]()
        var paired = [Int: CFTypeRef]()
        for (index, framebuffer) in framebuffers.enumerated() {
            guard let numbers = framebuffer.numbers else {
                continue
            }
            if let channel = pairs[index] {
                paired[numbered.count] = handles[channel]
            }
            numbered.append(numbers)
        }
        return DDCDiscovery(framebuffers: numbered, handles: paired)
    }

    func write(_ bytes: [UInt8], to handle: CFTypeRef, at address: DDCChipAddress) -> DDCTransferResult {
        var buffer = bytes
        return timed {
            buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else {
                    return kIOReturnBadArgument
                }
                return writeI2C(handle, UInt32(address.rawValue), UInt32(DDCPacket.hostAddress), base, UInt32(raw.count))
            }
        } done: {
            []
        }
    }

    func read(count: Int, from handle: CFTypeRef, at address: DDCChipAddress) -> DDCTransferResult {
        var buffer = [UInt8](repeating: 0, count: count)
        return timed {
            buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else {
                    return kIOReturnBadArgument
                }
                return readI2C(handle, UInt32(address.rawValue), 0, base, UInt32(raw.count))
            }
        } done: {
            buffer
        }
    }

    func pause(_ duration: Duration) {
        let (seconds, attoseconds) = duration.components
        Thread.sleep(forTimeInterval: Double(seconds) + Double(attoseconds) / 1e18)
    }

    // MARK: Helpers

    /// Runs a transfer and tells a quick failure from a slow one.
    private func timed(_ call: () -> IOReturn, done: () -> [UInt8]) -> DDCTransferResult {
        let clock = ContinuousClock()
        let start = clock.now
        let result = call()
        if result == kIOReturnSuccess {
            return .done(done())
        }
        return clock.now - start > Self.slowFailure ? .timedOut : .failed
    }

    /// Calls `body` with every registry entry that matches, releasing each afterwards.
    private func forEachService(matching: CFDictionary?, _ body: (io_service_t) -> Void) {
        guard let matching else {
            return
        }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return
        }
        defer {
            IOObjectRelease(iterator)
        }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            body(entry)
            IOObjectRelease(entry)
        }
    }

    /// The name of an entry's parent in the service plane.
    private func parentName(of entry: io_registry_entry_t) -> String? {
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else {
            return nil
        }
        defer {
            IOObjectRelease(parent)
        }
        var name = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(parent, &name) == KERN_SUCCESS else {
            return nil
        }
        return String(bytes: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8)
    }

    private func stringProperty(_ key: String, of entry: io_registry_entry_t) -> String? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
    }

    /// The vendor, product and serial number of the monitor a framebuffer drives, or `nil`
    /// when one is missing. Only these three keys are looked at.
    private func numbers(of entry: io_registry_entry_t) -> DDCDisplayMatch.Framebuffer? {
        let property = IORegistryEntryCreateCFProperty(entry, Self.displayAttributesKey as CFString, kCFAllocatorDefault, 0)
        guard
            let attributes = property?.takeRetainedValue() as? NSDictionary,
            let product = attributes["ProductAttributes"] as? NSDictionary,
            let vendor = product["LegacyManufacturerID"] as? NSNumber,
            let model = product["ProductID"] as? NSNumber,
            let serial = product["SerialNumber"] as? NSNumber
        else {
            return nil
        }
        return DDCDisplayMatch.Framebuffer(vendor: vendor.uint32Value, product: model.uint32Value, serial: serial.uint32Value)
    }
}
