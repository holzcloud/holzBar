// SPDX-FileCopyrightText: 2026 holzcloud
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing
@testable import HolzBarCore

@Suite("WallpaperColors")
struct WallpaperColorsTests {
    private typealias Pixel = WallpaperColors.Pixel

    private static func samples(_ count: Int, _ red: Double, _ green: Double, _ blue: Double) -> [Pixel] {
        Array(repeating: Pixel(red: red, green: green, blue: blue), count: count)
    }

    private static func isClose(_ color: WallpaperColors.DominantColor?, _ red: Double, _ green: Double, _ blue: Double) -> Bool {
        guard let color else {
            return false
        }
        return abs(color.red - red) <= 0.001 && abs(color.green - green) <= 0.001 && abs(color.blue - blue) <= 0.001
    }

    /// A shuffle that is the same on every run.
    private static func shuffled(_ samples: [Pixel], seed: UInt64) -> [Pixel] {
        var state = seed
        var result = samples
        for index in result.indices.reversed() where index > 0 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let other = Int((state >> 33) % UInt64(index + 1))
            result.swapAt(index, other)
        }
        return result
    }

    @Test("Two colours come out with their shares, the most covering first")
    func twoColoursMostCoveringFirst() {
        let palette = WallpaperColors.extracting(from: Self.samples(70, 0.1, 0.2, 0.9) + Self.samples(30, 0.95, 0.55, 0.1))
        #expect(palette.colors.count == 2)
        #expect(Self.isClose(palette.main, 0.1, 0.2, 0.9))
        #expect(Self.isClose(palette.companion, 0.95, 0.55, 0.1))
        #expect(abs((palette.main?.coverage ?? 0) - 0.7) <= 0.001)
        #expect(abs((palette.companion?.coverage ?? 0) - 0.3) <= 0.001)
    }

    @Test("Near duplicates give one colour, which is also the companion")
    func nearDuplicatesAreOne() {
        let palette = WallpaperColors.extracting(from: Self.samples(10, 0.1, 0.2, 0.9) + Self.samples(8, 0.12, 0.25, 0.85))
        #expect(palette.colors.count == 1)
        #expect(palette.companion == palette.main)
        #expect(palette.main != nil)
    }

    @Test("No samples give no colours")
    func noPixelsNoColors() {
        let palette = WallpaperColors.extracting(from: [])
        #expect(palette.colors.isEmpty)
        #expect(palette.main == nil)
        #expect(palette.companion == nil)
        #expect(WallpaperColors.extracting(from: Self.samples(5, 0.5, 0.5, 0.5), limit: 0).colors.isEmpty)
    }

    @Test("The order of the samples does not matter")
    func orderIndependent() {
        let samples = Self.samples(40, 0.1, 0.2, 0.9) + Self.samples(25, 0.95, 0.55, 0.1)
            + Self.samples(20, 0.2, 0.7, 0.3) + (0..<30).map { Pixel(red: Double($0) / 30, green: 0.4, blue: 1 - Double($0) / 30) }
        let reference = WallpaperColors.extracting(from: samples)
        #expect(!reference.colors.isEmpty)
        #expect(WallpaperColors.extracting(from: samples.reversed()) == reference)
        for seed in UInt64(1)...20 {
            #expect(WallpaperColors.extracting(from: Self.shuffled(samples, seed: seed)) == reference)
        }
    }

    @Test("Two equal clusters both come out, in a stable order")
    func tiesAreStable() {
        let blue = Self.samples(50, 0.1, 0.2, 0.9)
        let orange = Self.samples(50, 0.95, 0.55, 0.1)
        let first = WallpaperColors.extracting(from: blue + orange)
        let second = WallpaperColors.extracting(from: orange + blue)
        #expect(first.colors.count == 2)
        #expect(first == second)
        #expect(Self.isClose(first.colors.first { abs($0.blue - 0.9) < 0.01 }, 0.1, 0.2, 0.9))
        #expect(Self.isClose(first.colors.first { abs($0.red - 0.95) < 0.01 }, 0.95, 0.55, 0.1))
        #expect(first.main?.coverage == first.companion?.coverage)
    }

    @Test("Out-of-range and NaN components never crash")
    func outOfRangeComponents() {
        let samples = [
            Pixel(red: 1.0, green: 0.0, blue: 1.5),
            Pixel(red: -0.5, green: 2, blue: 0),
            Pixel(red: .nan, green: 0.5, blue: .infinity),
            Pixel(red: 0, green: 0, blue: 0),
            Pixel(red: 1, green: 1, blue: 1),
        ]
        let palette = WallpaperColors.extracting(from: samples)
        #expect(!palette.colors.isEmpty)
        for color in palette.colors {
            for component in [color.red, color.green, color.blue, color.coverage] {
                #expect(component >= 0 && component <= 1)
            }
        }
    }

    @Test("The result holds a few distinct colours whose coverages add up to at most one")
    func fewDistinctColours() {
        // Eight clearly different colours, the first the most common.
        let colours: [(Double, Double, Double)] = [
            (0.9, 0.1, 0.1), (0.1, 0.8, 0.1), (0.1, 0.1, 0.9), (0.95, 0.9, 0.1),
            (0.9, 0.1, 0.9), (0.1, 0.9, 0.9), (0, 0, 0), (1, 1, 1),
        ]
        var samples: [Pixel] = []
        for (index, colour) in colours.enumerated() {
            samples += Self.samples(20 - index, colour.0, colour.1, colour.2)
        }
        let palette = WallpaperColors.extracting(from: samples)
        #expect(palette.colors.count == WallpaperColors.defaultLimit)
        #expect(palette.colors.count >= 3 && palette.colors.count <= 6)
        #expect(Self.isClose(palette.main, 0.9, 0.1, 0.1))
        #expect(palette.colors.map(\.coverage).reduce(0, +) <= 1)
        let weights = palette.colors.map(\.coverage)
        #expect(weights == weights.sorted(by: >))
    }

    @Test("Shades of one hue count as one colour")
    func oneSkyIsOneBlue() {
        let sky = (0..<60).map { index in
            Pixel(red: 0.3 + Double(index % 6) * 0.01, green: 0.5 + Double(index % 5) * 0.01, blue: 0.9 - Double(index % 4) * 0.01)
        }
        let palette = WallpaperColors.extracting(from: sky + Self.samples(20, 0.95, 0.55, 0.1))
        #expect(palette.colors.count == 2)
        #expect(palette.main.map { $0.blue > $0.red } == true)
        #expect(abs((palette.main?.coverage ?? 0) - 0.75) <= 0.001)
    }
}
