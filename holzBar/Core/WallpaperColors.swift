//
//  WallpaperColors.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// The few colours that cover most of the desktop picture behind the menu bar, for the
/// "Follow Wallpaper" tint.
///
/// Averaging every pixel mixes contrasting areas into a muddy colour that appears nowhere in
/// the picture. Instead the pixels are clustered by perceived colour, and each cluster is
/// reported with how much of the picture it covers. Pure and deterministic: the same pixels in
/// any order give the same result.
///
/// The method, chosen to stay cheap for a few hundred pixels:
/// 1. Every pixel is converted to Oklab, a perceptual colour space in which equal distances
///    look about equally different, and put into a cell of a fixed grid in that space.
/// 2. The cells are visited from the fullest down (ties by their grid position). A cell joins
///    the first cluster whose seed (the fullest cell of the cluster) is within
///    ``mergeDistance``; otherwise it seeds a new cluster. Comparing with the seed rather than
///    a running mean keeps a gradient from chaining into one cluster.
/// 3. Each cluster's colour is the mean of its pixels, so it is a colour of the picture, and
///    its coverage is its share of all pixels.
/// 4. The clusters are taken from the largest down; one within `spacing` of a colour already
///    taken is left out, so shades of one hue count once and the result keeps hues apart.
nonisolated struct WallpaperColors: Equatable, Sendable {
    /// One pixel of the picture, in sRGB with components from 0 to 1.
    nonisolated struct Pixel: Equatable, Sendable {
        let red: Double
        let green: Double
        let blue: Double
    }

    /// One dominant colour.
    nonisolated struct DominantColor: Equatable, Sendable {
        /// The colour's sRGB components, from 0 to 1.
        let red: Double
        let green: Double
        let blue: Double

        /// The share of the pixels this colour stands for, from 0 to 1.
        let coverage: Double
    }

    /// The dominant colours, the most covering first.
    let colors: [DominantColor]

    /// The most covering colour, or `nil` for an empty palette.
    var main: DominantColor? {
        colors.first
    }

    /// The second most covering colour; the main one when there is only one, `nil` for an
    /// empty palette.
    var companion: DominantColor? {
        colors.count > 1 ? colors[1] : colors.first
    }

    /// How many colours a palette holds by default: the tint uses two, and a few more leave
    /// room for later uses without much cost.
    static let defaultLimit = 4

    /// The smallest Oklab distance between two returned colours by default. About 0.15 is a
    /// clearly different shade (a just noticeable difference is near 0.02), so light and deep
    /// blue of one sky count as one colour while blue and orange stay apart.
    static let defaultSpacing = 0.15

    /// The Oklab distance within which a cell joins a cluster's seed: about four just noticeable
    /// differences, what a viewer still calls the same colour.
    static let mergeDistance = 0.08

    /// The edge of a grid cell in Oklab, small against ``mergeDistance`` so the grid itself
    /// never splits one colour noticeably.
    private static let cellSize = 0.04

    /// The dominant colours of `samples`.
    ///
    /// - Parameters:
    ///   - samples: The picture's pixels. Components outside 0…1 are clamped, NaN counts as 0.
    ///   - limit: The most colours returned.
    ///   - spacing: The smallest Oklab distance between two returned colours.
    static func extracting(
        from samples: [Pixel],
        limit: Int = defaultLimit,
        spacing: Double = defaultSpacing
    ) -> WallpaperColors {
        guard !samples.isEmpty, limit > 0 else {
            return WallpaperColors(colors: [])
        }
        let clusters = clusters(of: cells(of: samples))
        let total = Double(samples.count)
        var taken: [(color: DominantColor, lab: Lab)] = []
        for cluster in clusters.sorted(by: isHeavier) {
            guard taken.count < limit else {
                break
            }
            let mean = cluster.mean
            let lab = Lab(mean)
            guard taken.allSatisfy({ $0.lab.distance(to: lab) >= spacing }) else {
                continue
            }
            let color = DominantColor(red: mean.red, green: mean.green, blue: mean.blue, coverage: Double(cluster.count) / total)
            taken.append((color, lab))
        }
        return WallpaperColors(colors: taken.map(\.color))
    }

    // MARK: Clustering

    /// A colour in Oklab.
    private struct Lab {
        let lightness: Double
        let a: Double
        let b: Double

        init(_ sample: Pixel) {
            // sRGB to linear light, then Björn Ottosson's Oklab transform.
            func linear(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let red = linear(sample.red)
            let green = linear(sample.green)
            let blue = linear(sample.blue)
            let long = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
            let medium = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
            let short = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
            lightness = 0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short
            a = 1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short
            b = 0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short
        }

        func distance(to other: Lab) -> Double {
            let dl = lightness - other.lightness
            let da = a - other.a
            let db = b - other.b
            return (dl * dl + da * da + db * db).squareRoot()
        }
    }

    /// The position of a grid cell.
    private struct CellKey: Hashable, Comparable {
        let lightness: Int
        let a: Int
        let b: Int

        static func < (lhs: CellKey, rhs: CellKey) -> Bool {
            (lhs.lightness, lhs.a, lhs.b) < (rhs.lightness, rhs.a, rhs.b)
        }
    }

    /// The samples of a cell or a cluster, summed.
    private struct Accumulator {
        var count = 0
        var red = 0.0
        var green = 0.0
        var blue = 0.0

        mutating func add(_ sample: Pixel) {
            count += 1
            red += sample.red
            green += sample.green
            blue += sample.blue
        }

        mutating func add(_ other: Accumulator) {
            count += other.count
            red += other.red
            green += other.green
            blue += other.blue
        }

        /// The mean colour; only for a non-empty accumulator.
        var mean: Pixel {
            let count = Double(count)
            return Pixel(red: red / count, green: green / count, blue: blue / count)
        }
    }

    /// A cell of the grid with its samples.
    private struct Cell {
        let key: CellKey
        var samples = Accumulator()
    }

    /// A cluster: its seed's colour and its samples.
    private struct Cluster {
        let seed: Lab
        let seedKey: CellKey
        var samples: Accumulator

        var count: Int {
            samples.count
        }

        var mean: Pixel {
            samples.mean
        }
    }

    /// Puts the samples into grid cells, the fullest first.
    private static func cells(of samples: [Pixel]) -> [Cell] {
        // Sorted first, so every sum below adds in the same order whatever the order of the
        // samples, and the means come out identical to the last bit.
        let sorted = samples
            .map { Pixel(red: clamped($0.red), green: clamped($0.green), blue: clamped($0.blue)) }
            .sorted { ($0.red, $0.green, $0.blue) < ($1.red, $1.green, $1.blue) }
        var cells = [CellKey: Cell]()
        for sample in sorted {
            let lab = Lab(sample)
            let key = CellKey(
                lightness: Int((lab.lightness / cellSize).rounded(.down)),
                a: Int((lab.a / cellSize).rounded(.down)),
                b: Int((lab.b / cellSize).rounded(.down))
            )
            cells[key, default: Cell(key: key)].samples.add(sample)
        }
        return cells.values.sorted { lhs, rhs in
            lhs.samples.count != rhs.samples.count ? lhs.samples.count > rhs.samples.count : lhs.key < rhs.key
        }
    }

    /// Groups the cells, given the fullest first, into clusters around seed cells.
    private static func clusters(of cells: [Cell]) -> [Cluster] {
        var clusters: [Cluster] = []
        for cell in cells {
            let lab = Lab(cell.samples.mean)
            if let index = clusters.firstIndex(where: { $0.seed.distance(to: lab) <= mergeDistance }) {
                clusters[index].samples.add(cell.samples)
            } else {
                clusters.append(Cluster(seed: lab, seedKey: cell.key, samples: cell.samples))
            }
        }
        return clusters
    }

    /// The order of the clusters: the most samples first, then by their seed's grid position,
    /// which does not depend on the order of the samples.
    private static func isHeavier(_ lhs: Cluster, _ rhs: Cluster) -> Bool {
        lhs.count != rhs.count ? lhs.count > rhs.count : lhs.seedKey < rhs.seedKey
    }

    /// A component in 0…1; NaN counts as 0.
    private static func clamped(_ value: Double) -> Double {
        value.isNaN ? 0 : min(max(value, 0), 1)
    }
}
