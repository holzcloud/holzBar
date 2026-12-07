//
//  FuzzyMatch.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Foundation

/// holzBar's search matcher: ranks names against what the user typed.
///
/// A query matches in order when its characters appear in the name in the same order, with
/// gaps allowed; case, accents and the query's spaces do not matter. The best placement of the
/// characters is scored: the start of the name, the start of a word and a camel-case hump earn
/// more, a run of neighbouring characters earns more than scattered ones, and skipped or
/// unmatched characters cost. Only when a query does not match in order may it match as a
/// misspelling of a word of the name, which always ranks below every match in order.
nonisolated enum FuzzyMatch {
    /// How well a query matches one name.
    nonisolated struct Match: Equatable {
        /// Whether the query matched only as a misspelling.
        let isTypo: Bool
        /// Higher is better. For a misspelling, the number of edits taken negative.
        let score: Int

        /// Whether this match ranks above `other`: a match in order above every misspelling,
        /// otherwise the higher score.
        func isBetter(than other: Match) -> Bool {
            if isTypo != other.isTypo {
                return !isTypo
            }
            return score > other.score
        }
    }

    // MARK: Scoring

    // A run of the query is rewarded once for where it begins (the start of the name, of a word
    // or a camel-case hump) and then for every character that continues it. Skipped characters
    // cost an opening amount plus an amount per character, so one long gap costs more than one
    // short gap but less than many short ones. The values are small on purpose: a match reached
    // through a short name competes with a direct match of a different length, and a frecency
    // bonus of up to 40 must be able to reorder close matches but not a prefix and a scatter.

    /// Earned, on top of the word start, by a character placed at the very start of the name.
    private static let nameStartBonus = 24
    /// Earned by a character that begins a run at the start of a word.
    private static let wordStartBonus = 8
    /// Earned by a character that begins a run at a camel-case hump.
    private static let humpBonus = 6
    /// Earned by a character placed right after the previous one.
    private static let runBonus = 4
    /// The cost of opening a gap between two placed characters.
    private static let gapOpenCost = 5
    /// The cost of each skipped character in a gap.
    private static let gapLengthCost = 1
    /// The cost of each unmatched character before the first or after the last placed one.
    private static let marginCost = 1
    /// Earned when the name, without its spaces, equals the query.
    private static let exactBonus = 16

    /// A score no real placement reaches; far enough from `Int.min` to subtract from safely.
    private static let unreachable = Int.min / 4

    // MARK: Public interface

    /// The items whose key matches `query`, best first; equal matches keep their order. A query
    /// that is empty or only whitespace returns every item unchanged.
    static func rank<T>(_ items: [T], query: String, key: (T) -> String) -> [T] {
        let units = queryUnits(query)
        guard !units.isEmpty else {
            return items
        }
        return items.enumerated()
            .compactMap { offset, item -> (offset: Int, match: Match, item: T)? in
                guard let match = match(units, in: key(item)) else {
                    return nil
                }
                return (offset, match, item)
            }
            .sorted { lhs, rhs in
                if lhs.match.isBetter(than: rhs.match) {
                    return true
                }
                if rhs.match.isBetter(than: lhs.match) {
                    return false
                }
                return lhs.offset < rhs.offset
            }
            .map(\.item)
    }

    /// How well `query` matches `candidate`, or `nil` when it does not match at all.
    static func match(query: String, in candidate: String) -> Match? {
        let units = queryUnits(query)
        guard !units.isEmpty else {
            return nil
        }
        return match(units, in: candidate)
    }

    /// The score of the best in-order placement of `query` in `candidate`, or `nil` when the
    /// characters do not appear there in order.
    static func inOrderScore(of query: String, in candidate: String) -> Int? {
        let units = queryUnits(query)
        guard !units.isEmpty else {
            return nil
        }
        return inOrderScore(units, in: candidate)
    }

    /// The fewest edits that turn `query` into a word of `candidate` or the start of one, when
    /// they are within ``allowedEdits(forQueryLength:)``; `nil` otherwise.
    static func typoEdits(of query: String, in candidate: String) -> Int? {
        typoEdits(queryUnits(query), in: candidate)
    }

    /// How many edits a misspelt query of the given length may need: none below 4 characters,
    /// one up to 7, two from 8.
    static func allowedEdits(forQueryLength length: Int) -> Int {
        switch length {
        case ..<4: 0
        case 4...7: 1
        default: 2
        }
    }

    // MARK: Matching

    private static func match(_ units: [Character], in candidate: String) -> Match? {
        if let score = inOrderScore(units, in: candidate) {
            return Match(isTypo: false, score: score)
        }
        if let edits = typoEdits(units, in: candidate) {
            return Match(isTypo: true, score: -edits)
        }
        return nil
    }

    /// The best placement, found in one pass over the name with two rows the length of the query.
    ///
    /// For every query character `i`, `placed[i]` is the best score of a placement whose
    /// character `i` sits on the current position, and `skipping[i]` the best score of one whose
    /// character `i` sits earlier with every position since then skipped.
    private static func inOrderScore(_ units: [Character], in candidate: String) -> Int? {
        let count = units.count
        var placed = [Int](repeating: unreachable, count: count)
        var skipping = [Int](repeating: unreachable, count: count)
        var bestEnd = unreachable
        var position = 0
        var greedyIndex = 0
        var exactIndex = 0
        var isExact = true
        var previous: Character?

        for original in candidate {
            let start = boundary(of: original, after: previous)
            let isWhitespace = original.isWhitespace
            previous = original
            forEachFoldedUnit(of: original) { offset, unit in
                // Only the first of several folded characters can begin a word or a hump.
                let positionBonus = offset == 0 ? start.bonus(atNameStart: position == 0) : 0
                if greedyIndex < count, units[greedyIndex] == unit {
                    greedyIndex += 1
                }
                if !isWhitespace {
                    if exactIndex < count, units[exactIndex] == unit {
                        exactIndex += 1
                    } else {
                        isExact = false
                    }
                }
                // Descending, so index `i - 1` still holds the previous position's values.
                for index in stride(from: count - 1, through: 0, by: -1) {
                    let gapScore = max(
                        placed[index] - gapOpenCost - gapLengthCost,
                        skipping[index] - gapLengthCost
                    )
                    var placeScore = unreachable
                    if units[index] == unit {
                        if index == 0 {
                            placeScore = positionBonus - marginCost * position
                        } else {
                            placeScore = max(
                                placed[index - 1] + runBonus,
                                skipping[index - 1] + positionBonus
                            )
                        }
                    }
                    placed[index] = placeScore
                    skipping[index] = gapScore
                }
                // Adding the position here and subtracting the length at the end leaves the cost
                // of the characters after the last placed one.
                bestEnd = max(bestEnd, placed[count - 1] + marginCost * position)
                position += 1
            }
        }
        // The placement scores are exact only when the characters appear in order at all.
        guard greedyIndex == count else {
            return nil
        }
        var score = bestEnd - marginCost * (position - 1)
        if isExact, exactIndex == count {
            score += exactBonus
        }
        return score
    }

    /// The optimal string alignment distance from the query to the closest word of the name or
    /// start of one, where the words that follow a word continue it.
    private static func typoEdits(_ units: [Character], in candidate: String) -> Int? {
        let allowed = allowedEdits(forQueryLength: units.count)
        guard allowed > 0 else {
            return nil
        }
        var letters: [Character] = []
        var wordStarts: [Int] = []
        var previous: Character?
        for original in candidate {
            defer { previous = original }
            guard original.isLetter || original.isNumber else {
                continue
            }
            if boundary(of: original, after: previous) == .wordStart {
                wordStarts.append(letters.count)
            }
            forEachFoldedUnit(of: original) { _, unit in
                letters.append(unit)
            }
        }

        let width = units.count + 1
        let firstRow = Array(0..<width)
        var older = firstRow
        var above = firstRow
        var row = [Int](repeating: 0, count: width)
        var best = Int.max

        for start in wordStarts {
            older = firstRow
            above = firstRow
            var aboveMinimum = 0
            for end in start..<letters.count {
                let letter = letters[end]
                row[0] = end - start + 1
                var rowMinimum = row[0]
                for column in 1..<width {
                    let cost = units[column - 1] == letter ? 0 : 1
                    var value = min(above[column] + 1, row[column - 1] + 1, above[column - 1] + cost)
                    if column > 1, end > start,
                       units[column - 1] == letters[end - 1], units[column - 2] == letter {
                        value = min(value, older[column - 2] + 1)
                    }
                    row[column] = value
                    rowMinimum = min(rowMinimum, value)
                }
                best = min(best, row[width - 1])
                // A row can improve only on the row above or, through a swap, on the one before
                // it by one edit; once both are past the limit, no longer stretch comes back.
                if rowMinimum > allowed, aboveMinimum > allowed {
                    break
                }
                aboveMinimum = rowMinimum
                swap(&older, &above)
                swap(&above, &row)
            }
        }
        return best <= allowed ? best : nil
    }

    // MARK: Characters

    /// Where a character sits in its name, judged from the character before it.
    private enum Boundary {
        case wordStart
        case hump
        case inside

        func bonus(atNameStart: Bool) -> Int {
            switch self {
            case .wordStart: atNameStart ? nameStartBonus + wordStartBonus : wordStartBonus
            case .hump: humpBonus
            case .inside: 0
            }
        }
    }

    private static func boundary(of character: Character, after previous: Character?) -> Boundary {
        guard let previous else {
            return .wordStart
        }
        if !(previous.isLetter || previous.isNumber) {
            return .wordStart
        }
        if character.isUppercase, previous.isLowercase {
            return .hump
        }
        return .inside
    }

    /// The query folded like a name, without its whitespace.
    private static func queryUnits(_ query: String) -> [Character] {
        var units: [Character] = []
        for character in query where !character.isWhitespace {
            forEachFoldedUnit(of: character) { _, unit in
                units.append(unit)
            }
        }
        return units
    }

    /// Calls `body` with each character that `character` folds to without case and accents,
    /// and its offset; some characters fold to several ("ß" to "ss").
    private static func forEachFoldedUnit(of character: Character, _ body: (Int, Character) -> Void) {
        if let ascii = character.asciiValue {
            // Plain ASCII folds to its lowercase form, without a trip through Foundation.
            let lowered = (65...90).contains(ascii) ? ascii + 32 : ascii
            body(0, Character(UnicodeScalar(lowered)))
            return
        }
        let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        for (offset, unit) in folded.enumerated() {
            body(offset, unit)
        }
    }
}
