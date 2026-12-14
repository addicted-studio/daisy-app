// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SpokenVersions.swift
//  DaisyCore
//
//  A version number said aloud, written in digits (14.12.2026: Egor
//  dictated «поправим следующее один ноль шесть» and got the words; an
//  hour before, «для один ноль пять» came back from the polish as «1.05»).
//  A version is said digit by digit, and its second number is almost
//  always zero: «один ноль шесть» → 1.0.6, «один ноль восемь семьдесят
//  шесть» → 1.0.8.76.
//
//  Only that shape: a digit from one to nine, «ноль», then one or two
//  numbers under a hundred, and no other number word next to the run. Two
//  words («один ноль») may be a score, and a longer run of digits a phone
//  number or a code: those stay words.
//

import Foundation

public nonisolated enum SpokenVersions {
    private static let units: [String: Int] = [
        "ноль": 0, "один": 1, "два": 2, "три": 3, "четыре": 4, "пять": 5,
        "шесть": 6, "семь": 7, "восемь": 8, "девять": 9,
    ]
    private static let teens: [String: Int] = [
        "десять": 10, "одиннадцать": 11, "двенадцать": 12, "тринадцать": 13, "четырнадцать": 14,
        "пятнадцать": 15, "шестнадцать": 16, "семнадцать": 17, "восемнадцать": 18, "девятнадцать": 19,
    ]
    private static let tens: [String: Int] = [
        "двадцать": 20, "тридцать": 30, "сорок": 40, "пятьдесят": 50,
        "шестьдесят": 60, "семьдесят": 70, "восемьдесят": 80, "девяносто": 90,
    ]

    private static func isNumberWord(_ w: String) -> Bool {
        units[w] != nil || teens[w] != nil || tens[w] != nil
            || ["сто", "тысяча", "тысячи", "тысяч", "одна", "две", "миллион"].contains(w)
    }

    private static let wordRegex = try! NSRegularExpression(pattern: "\\p{L}+|\\p{N}+")

    /// `text` with the version numbers said aloud written in digits, and
    /// how many it wrote.
    public static func apply(to text: String) -> (text: String, fixes: Int) {
        let ns = text as NSString
        let tokens = wordRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
        let words = tokens.map { ns.substring(with: $0).lowercased() }
        var out = text
        var fixes = 0
        var replacements: [(NSRange, String)] = []
        var i = 0
        while i < words.count {
            guard let major = units[words[i]], major > 0,
                  i + 1 < words.count, words[i + 1] == "ноль",
                  separatedBySpace(ns, tokens[i], tokens[i + 1]),
                  i == 0 || !isNumberWord(words[i - 1]) || !separatedBySpace(ns, tokens[i - 1], tokens[i])
            else { i += 1; continue }
            var parts = [major, 0]
            var j = i + 2
            while parts.count < 4, j < words.count, separatedBySpace(ns, tokens[j - 1], tokens[j]),
                  let (value, used) = number(at: j, words, tokens, ns) {
                parts.append(value)
                j += used
            }
            let next = j < words.count && separatedBySpace(ns, tokens[j - 1], tokens[j]) && isNumberWord(words[j])
            guard parts.count >= 3, !next else { i += 1; continue }
            let start = tokens[i].location
            let end = tokens[j - 1].location + tokens[j - 1].length
            replacements.append((NSRange(location: start, length: end - start),
                                 parts.map(String.init).joined(separator: ".")))
            fixes += 1
            i = j
        }
        for (range, digits) in replacements.reversed() {
            guard let r = Range(range, in: out) else { continue }
            out.replaceSubrange(r, with: digits)
        }
        return (out, fixes)
    }

    /// A number under a hundred at `i`: one word, or tens and a unit.
    private static func number(at i: Int, _ words: [String], _ tokens: [NSRange], _ ns: NSString) -> (Int, Int)? {
        let w = words[i]
        if let u = units[w] { return (u, 1) }
        if let t = teens[w] { return (t, 1) }
        guard let t = tens[w] else { return nil }
        if i + 1 < words.count, separatedBySpace(ns, tokens[i], tokens[i + 1]),
           let u = units[words[i + 1]], u > 0 {
            return (t + u, 2)
        }
        return (t, 1)
    }

    /// Only spaces between two words: a comma or a full stop ends a run.
    private static func separatedBySpace(_ ns: NSString, _ a: NSRange, _ b: NSRange) -> Bool {
        let gap = ns.substring(with: NSRange(location: a.location + a.length, length: b.location - a.location - a.length))
        return !gap.isEmpty && gap.allSatisfy(\.isWhitespace)
    }
}
