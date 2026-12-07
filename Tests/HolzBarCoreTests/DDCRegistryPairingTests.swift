// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Testing
@testable import HolzBarCore

@Suite("DDCRegistryPairing")
struct DDCRegistryPairingTests {
    typealias Pairing = DDCRegistryPairing

    static let numbers = DDCDisplayMatch.Framebuffer(vendor: 0x4C2D, product: 0x7154, serial: 0)
    static let otherNumbers = DDCDisplayMatch.Framebuffer(vendor: 0x10AC, product: 0xA0C4, serial: 7)

    static func channel(_ parent: String) -> Pairing.Channel {
        Pairing.Channel(parentName: parent)
    }

    static func framebuffer(_ parent: String, _ numbers: DDCDisplayMatch.Framebuffer? = Self.numbers) -> Pairing.Framebuffer {
        Pairing.Framebuffer(parentName: parent, numbers: numbers)
    }

    @Test("The measured channel and framebuffer of one monitor pair through their pipe")
    func measuredMac() {
        let channels = [Self.channel("dispext0:dcpav-service-epic:0")]
        let framebuffers = [
            Self.framebuffer("disp0", nil),
            Self.framebuffer("dispext0"),
            Self.framebuffer("dispext1", nil),
        ]
        #expect(Pairing.pipe(of: channels[0]) == "dispext0")
        #expect(Pairing.pipe(of: framebuffers[1]) == "dispext0")
        #expect(Pairing.pair(channels: channels, framebuffers: framebuffers) == [1: 0])
    }

    @Test("Two monitors on two ports each pair with their own channel, in any order")
    func twoPorts() {
        let channels = [Self.channel("dispext1:dcpav-service-epic:0"), Self.channel("dispext0:dcpav-service-epic:0")]
        let framebuffers = [Self.framebuffer("dispext0"), Self.framebuffer("dispext1", Self.otherNumbers)]
        #expect(Pairing.pair(channels: channels, framebuffers: framebuffers) == [0: 1, 1: 0])
        let reversed = Pairing.pair(channels: Array(channels.reversed()), framebuffers: Array(framebuffers.reversed()))
        #expect(reversed == [0: 1, 1: 0])
    }

    @Test("A channel whose parent names no pipe pairs with nothing")
    func noRelation() {
        let framebuffers = [Self.framebuffer("dispext0")]
        for parent in ["AFKEPInterfaceServiceKextV2", "", ":dcpav-service-epic:0", "dispext0", "DISPEXT0:x"] {
            #expect(Pairing.pair(channels: [Self.channel(parent)], framebuffers: framebuffers).isEmpty)
        }
    }

    @Test("Two channels on one pipe leave its framebuffer without a channel")
    func twoChannelsOnePipe() {
        let channels = [Self.channel("dispext0:dcpav-service-epic:0"), Self.channel("dispext0:dcpav-service-epic:1")]
        #expect(Pairing.pair(channels: channels, framebuffers: [Self.framebuffer("dispext0")]).isEmpty)
    }

    @Test("Two framebuffers on one pipe get no channel")
    func twoFramebuffersOnePipe() {
        let channels = [Self.channel("dispext0:dcpav-service-epic:0")]
        let framebuffers = [Self.framebuffer("dispext0"), Self.framebuffer("dispext0", Self.otherNumbers)]
        #expect(Pairing.pair(channels: channels, framebuffers: framebuffers).isEmpty)
    }

    @Test("A framebuffer without its numbers gets no channel")
    func missingNumbers() {
        let channels = [Self.channel("dispext0:dcpav-service-epic:0")]
        #expect(Pairing.pair(channels: channels, framebuffers: [Self.framebuffer("dispext0", nil)]).isEmpty)
    }

    @Test("The letters of a pipe without a number are no pipe")
    func lettersWithoutNumber() {
        #expect(!Pairing.isPipeName("dispext"))
        #expect(!Pairing.isPipeName("disp"))
        #expect(!Pairing.isPipeName("0"))
        #expect(!Pairing.isPipeName("dispext0a"))
        #expect(!Pairing.isPipeName("disp-ext0"))
        #expect(Pairing.isPipeName("dispext12"))
        let channels = [Self.channel("dispext:dcpav-service-epic:0")]
        #expect(Pairing.pair(channels: channels, framebuffers: [Self.framebuffer("dispext")]).isEmpty)
    }

    @Test("A pipe only matches the same pipe, not one that starts the same way")
    func exactPipe() {
        let channels = [Self.channel("dispext1:dcpav-service-epic:0")]
        #expect(Pairing.pair(channels: channels, framebuffers: [Self.framebuffer("dispext10")]).isEmpty)
        #expect(Pairing.pair(channels: [Self.channel("dispext10:x")], framebuffers: [Self.framebuffer("dispext1")]).isEmpty)
    }
}
