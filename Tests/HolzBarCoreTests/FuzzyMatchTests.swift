//
//  FuzzyMatchTests.swift
//  holzBar
//
//  SPDX-FileCopyrightText: 2026 holzcloud
//  SPDX-License-Identifier: GPL-3.0-only
//

import Testing

@testable import HolzBarCore

@Suite("FuzzyMatch")
struct FuzzyMatchTests {
    private func score(_ query: String, _ candidate: String) -> Int? {
        FuzzyMatch.inOrderScore(of: query, in: candidate)
    }

    private func rank(_ items: [String], _ query: String) -> [String] {
        FuzzyMatch.rank(items, query: query) { $0 }
    }

    /// Whether `query` scores higher in `better` than in `worse`; both must match in order.
    private func scoresHigher(_ query: String, in better: String, than worse: String) -> Bool {
        guard let high = score(query, better), let low = score(query, worse) else {
            return false
        }
        return high > low
    }

    // MARK: In-order match

    @Test("Characters that are not in the name in order do not match in order")
    func noInOrderMatch() {
        #expect(score("xyz", "Control Centre") == nil)
        #expect(score("ba", "ab") == nil)
        #expect(score("abcd", "abc") == nil)
        #expect(score("", "abc") == nil)
    }

    @Test("The start of a word ranks above a match inside a word")
    func wordStartsFirst() {
        #expect(rank(["accent", "Control Centre"], "cc") == ["Control Centre", "accent"])
        #expect(rank(["Falcon", "Control"], "con") == ["Control", "Falcon"])
    }

    @Test("A camel-case hump ranks above a match inside a word")
    func camelCaseHump() {
        #expect(scoresHigher("ic", in: "iCloud", than: "Music"))
    }

    @Test("Neighbouring characters rank above scattered ones")
    func consecutive() {
        #expect(scoresHigher("abc", in: "abcxyz", than: "axbxcx"))
    }

    @Test("The name itself ranks above longer names that start with it")
    func exactFirst() {
        let items = ["Safari Technology Preview", "Safari Extension", "Safari"]
        #expect(rank(items, "safari").first == "Safari")
    }

    @Test("Case and accents do not matter")
    func folding() {
        #expect(FuzzyMatch.match(query: "CAFE", in: "café") != nil)
        #expect(FuzzyMatch.match(query: "écran", in: "Ecran") != nil)
        #expect(score("cafe", "Café") == score("cafe", "Cafe"))
        #expect(score("strasse", "Straße") != nil)
    }

    @Test("Spaces in the query do not matter")
    func spaces() {
        #expect(FuzzyMatch.match(query: "control centre", in: "Control Centre")?.isTypo == false)
        #expect(FuzzyMatch.match(query: "wi fi", in: "Wi-Fi")?.isTypo == false)
    }

    @Test("Equal matches keep their order")
    func stable() {
        let items = [(1, "Clock"), (2, "Clock"), (3, "Clock"), (4, "Battery")]
        let ranked = FuzzyMatch.rank(items, query: "clock") { $0.1 }
        #expect(ranked.map(\.0) == [1, 2, 3])
    }

    @Test("An empty query keeps every item in its order")
    func emptyQuery() {
        let items = ["B", "A", "C"]
        #expect(rank(items, "") == items)
        #expect(rank(items, "  ") == items)
    }

    // MARK: Properties of the score

    @Test("A character at the very start of the name scores more than anywhere else")
    func nameStart() {
        #expect(scoresHigher("a", in: "abbb", than: "b-ab"))
        #expect(scoresHigher("a", in: "abbb", than: "bab"))
    }

    @Test("A character at the start of a word scores more than one inside a word")
    func wordStart() {
        #expect(scoresHigher("c", in: "ab-cd", than: "abxcd"))
        #expect(scoresHigher("c", in: "ab cd", than: "abxcd"))
        #expect(scoresHigher("c", in: "ab1 cd", than: "ab1xcd"))
    }

    @Test("A character at a camel-case hump scores more than one inside a word")
    func hump() {
        #expect(scoresHigher("c", in: "abCd", than: "abcd"))
        #expect(scoresHigher("c", in: "abCd", than: "ABCD"))
    }

    @Test("Neighbouring characters score more than separated ones, also across a word start")
    func run() {
        #expect(scoresHigher("bc", in: "abcx", than: "abxc"))
        #expect(scoresHigher("bc", in: "abc-", than: "ab-c"))
    }

    @Test("Longer gaps cost more than shorter ones")
    func gaps() {
        #expect(scoresHigher("ab", in: "axb", than: "axxb"))
        #expect(scoresHigher("ab", in: "axxb", than: "axxxb"))
    }

    @Test("Unmatched characters before and after the match cost a little")
    func margins() {
        #expect(scoresHigher("not", in: "Notes", than: "Notion"))
        #expect(rank(["Notion", "Notes"], "not") == ["Notes", "Notion"])
        #expect(scoresHigher("b", in: "xxb", than: "xxxb"))
    }

    @Test("A name equal to the query gets an extra bonus")
    func exactBonus() {
        // Without the bonus the two would differ by one trailing character only.
        guard let exact = score("safari", "Safari"), let longer = score("safari", "Safarix") else {
            Issue.record("Both must match in order")
            return
        }
        #expect(exact - longer > 1)
        #expect(score("controlcentre", "Control Centre") == score("control centre", "Control Centre"))
    }

    @Test("The best placement wins, not the first one")
    func optimalPlacement() {
        // The greedy placement takes the "a" of "xa"; the best one takes the word "ab".
        #expect(scoresHigher("ab", in: "xa ab", than: "xa xb"))
        #expect(scoresHigher("ab", in: "xa ab", than: "xaxxb"))
    }

    // MARK: Misspellings

    @Test("A slightly misspelt word still finds its item")
    func typos() {
        #expect(FuzzyMatch.typoEdits(of: "spotfy", in: "Spotify") == 1)
        #expect(rank(["Music", "Spotify"], "spotfy") == ["Spotify"])
        #expect(rank(["Music", "Spotlight"], "spotlihgt") == ["Spotlight"])
        #expect(FuzzyMatch.typoEdits(of: "blutooth", in: "Bluetooth") == 1)
        #expect(FuzzyMatch.typoEdits(of: "CAFFE", in: "Café") == 1)
    }

    @Test("Short queries never match as a misspelling")
    func shortQueries() {
        #expect(FuzzyMatch.match(query: "wfi", in: "wfo") == nil)
        #expect(FuzzyMatch.allowedEdits(forQueryLength: 3) == 0)
        #expect(FuzzyMatch.allowedEdits(forQueryLength: 4) == 1)
        #expect(FuzzyMatch.allowedEdits(forQueryLength: 7) == 1)
        #expect(FuzzyMatch.allowedEdits(forQueryLength: 8) == 2)
    }

    @Test("A misspelling ranks below every match in order")
    func typoBelowInOrder() {
        #expect(score("contorl", "Control Centre") == nil)
        #expect(FuzzyMatch.typoEdits(of: "contorl", in: "Control Centre") == 1)
        let ranked = rank(["Control Centre", "Contoso Remote Launcher"], "contorl")
        #expect(ranked == ["Contoso Remote Launcher", "Control Centre"])
    }

    @Test("A misspelling may run on into the next word and starts only at a word start")
    func typoAcrossWords() {
        #expect(FuzzyMatch.typoEdits(of: "cnetre", in: "Control Centre") == 1)
        #expect(FuzzyMatch.typoEdits(of: "ntrolc", in: "Control Centre") == nil)
        #expect(FuzzyMatch.typoEdits(of: "wifiz", in: "Wi-Fi") == 1)
    }

    @Test("A query too far from every word does not match as a misspelling")
    func tooFar() {
        #expect(FuzzyMatch.typoEdits(of: "sputfa", in: "Spotify") == nil)
        #expect(FuzzyMatch.typoEdits(of: "xxxx", in: "Spotify") == nil)
    }

    // MARK: Result

    @Test("A match in order is better than a misspelling, whatever the scores")
    func results() {
        let inOrder = FuzzyMatch.match(query: "ctrl", in: "Control Centre")
        let typo = FuzzyMatch.match(query: "bleutooth", in: "Bluetooth")
        #expect(inOrder?.isTypo == false)
        #expect(typo?.isTypo == true)
        if let inOrder, let typo {
            #expect(inOrder.isBetter(than: typo))
            #expect(!typo.isBetter(than: inOrder))
        }
        #expect(FuzzyMatch.match(query: "qqqq", in: "Bluetooth") == nil)
        #expect(FuzzyMatch.match(query: "  ", in: "Bluetooth") == nil)
    }

    @Test("Within a kind the higher score is better; equal matches are neither better")
    func isBetter() {
        let low = FuzzyMatch.Match(isTypo: false, score: -100)
        let high = FuzzyMatch.Match(isTypo: false, score: 5)
        #expect(high.isBetter(than: low))
        #expect(!low.isBetter(than: high))
        #expect(FuzzyMatch.Match(isTypo: true, score: -1).isBetter(than: FuzzyMatch.Match(isTypo: true, score: -2)))
        #expect(FuzzyMatch.Match(isTypo: false, score: -100).isBetter(than: FuzzyMatch.Match(isTypo: true, score: 0)))
        #expect(!high.isBetter(than: high))
        let typo = FuzzyMatch.match(query: "bleutooth", in: "Bluetooth")
        #expect(typo == FuzzyMatch.Match(isTypo: true, score: -1))
    }
}
