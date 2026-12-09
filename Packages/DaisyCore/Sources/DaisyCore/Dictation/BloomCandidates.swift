// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  BloomCandidates.swift
//  DaisyCore
//
//  Bloom (09.12.2026) is a small LoRA adapter on the local model that
//  fixes the words a recogniser misheard — but only into terms it is
//  offered. This file finds the offers: which dictionary terms a piece of
//  recognised text might be, by how it sounds. A term the person adds to
//  their dictionary works at once, without retraining: Bloom decides
//  between «what was heard» and «a term that sounds like it», it does
//  not remember terms.
//
//  A line-for-line port of scripts/bloom/candidates.py, which the model
//  was trained with: the offers must be the ones it learned to read.
//  BloomCandidatesTests holds cases computed by the Python.
//
//  How text is compared: both sides become a rough sound key (Russian
//  letters, voiced = voiceless, unstressed vowels merged, soft and hard
//  signs dropped, doubles collapsed). A run of capitals the recogniser
//  wrote («ННГРНП») is read as letter names, the way it was said. A span
//  of 1–3 words is compared with every spoken form of every term, with
//  the last word's case ending cut too. Score = 1 − edit distance /
//  length. A glued run of capitals is also searched for each term inside
//  it. The term takes the case ending the speaker said («Горбунову»).
//

import Foundation

public nonisolated struct BloomCandidates: Sendable {
    /// One offer: the words heard, the term they might be, how alike.
    public struct Candidate: Equatable, Sendable {
        public let span: String
        public let term: String
        public let score: Double
        public init(span: String, term: String, score: Double) {
            self.span = span
            self.term = term
            self.score = score
        }
    }

    /// (sound key, written) for every spoken and written form.
    private let forms: [(key: [Character], written: String)]
    /// The first spoken form of each term: whether its last sound is a
    /// letter name decides if a case ending may be added.
    private let spoken: [String: String]

    /// Entries are (spoken, written): «фигма» → «Figma», «и эн эн» → «ИНН».
    public init(entries: [(spoken: String, written: String)]) {
        var forms: [(key: [Character], written: String)] = []
        var spoken: [String: String] = [:]
        for entry in entries {
            if spoken[entry.written] == nil { spoken[entry.written] = entry.spoken }
            for form in Set([entry.spoken, entry.written]) {
                let k = Self.key(form)
                if k.count >= 2 { forms.append((k, entry.written)) }
            }
        }
        self.forms = forms
        self.spoken = spoken
    }

    public var isEmpty: Bool { forms.isEmpty }

    // MARK: - The sound key

    private static let letterNames: [Character: String] = [
        "а": "а", "б": "бэ", "в": "вэ", "г": "гэ", "д": "дэ", "е": "е", "ё": "ё", "ж": "жэ", "з": "зэ",
        "и": "и", "й": "й", "к": "ка", "л": "эль", "м": "эм", "н": "эн", "о": "о", "п": "пэ", "р": "эр",
        "с": "эс", "т": "тэ", "у": "у", "ф": "эф", "х": "ха", "ц": "цэ", "ч": "чэ", "ш": "ша", "щ": "ща",
        "ъ": "", "ы": "ы", "ь": "", "э": "э", "ю": "ю", "я": "я",
    ]
    private static let latin: [Character: String] = [
        "a": "а", "b": "б", "c": "к", "d": "д", "e": "е", "f": "ф", "g": "г", "h": "х", "i": "и", "j": "дж",
        "k": "к", "l": "л", "m": "м", "n": "н", "o": "о", "p": "п", "q": "к", "r": "р", "s": "с", "t": "т",
        "u": "у", "v": "в", "w": "в", "x": "кс", "y": "й", "z": "з",
    ]
    private static let latinLetterNames: [Character: String] = [
        "a": "эй", "b": "би", "c": "си", "d": "ди", "e": "и", "f": "эф", "g": "джи", "h": "эйч",
        "i": "ай", "j": "джей", "k": "кей", "l": "эл", "m": "эм", "n": "эн", "o": "оу", "p": "пи",
        "q": "кью", "r": "ар", "s": "эс", "t": "ти", "u": "ю", "v": "ви", "w": "дабл ю", "x": "экс",
        "y": "уай", "z": "зед",
    ]
    /// Longest first, as the Python sorts them.
    static let endings = ["ами", "ями", "ого", "его", "ому", "ему", "ой", "ей", "ом", "ем", "ам", "ям", "ах", "ях",
                          "ов", "ев", "у", "ю", "е", "и", "ы", "а", "я", "ь"]
    private static let voice: [Character: Character] = ["б": "п", "в": "ф", "г": "к", "д": "т", "ж": "ш", "з": "с"]
    private static let vowel: [Character: Character] = ["о": "а", "я": "а", "ё": "е", "э": "е", "ю": "у", "ы": "и", "е": "и"]

    private static let wordRegex = try! NSRegularExpression(pattern: "\\w+")
    private static let spanWordRegex = try! NSRegularExpression(pattern: "[\\w.-]+")

    static func matches(_ regex: NSRegularExpression, in text: String) -> [String] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Python's `str.isupper()`: a cased letter, and no lowercase one.
    static func isUpper(_ s: String) -> Bool {
        s.contains { $0.isCased } && !s.contains { $0.isLowercase }
    }

    private static func all(_ s: String, in set: ClosedRange<Character>...) -> Bool {
        !s.isEmpty && s.allSatisfy { c in set.contains { $0.contains(c) } }
    }

    /// Rough sound key of a spoken form or a recognised word.
    static func key(_ text: String) -> [Character] {
        var out = ""
        for w in matches(wordRegex, in: text) {
            if w.count > 1, isUpper(w), all(w, in: "А"..."Я", "Ё"..."Ё") {
                out += w.lowercased().map { letterNames[$0] ?? String($0) }.joined()
            } else if w.count > 1, isUpper(w), all(w, in: "A"..."Z", "0"..."9") {
                out += w.lowercased().map { latinLetterNames[$0] ?? String($0) }.joined()
            } else {
                out += w.lowercased().map { latin[$0] ?? String($0) }.joined()
            }
        }
        var chars: [Character] = []
        for c in out where c != "ь" && c != "ъ" {
            var c = c == "й" ? "и" : c
            c = voice[c] ?? c
            c = vowel[c] ?? c
            if chars.last != c { chars.append(c) }
        }
        return chars
    }

    static func stem(_ word: String) -> String {
        let w = word.lowercased()
        for e in endings where w.count - e.count >= 3 && w.hasSuffix(e) {
            return String(w.dropLast(e.count))
        }
        return w
    }

    static func dist(_ a: [Character], _ b: [Character]) -> Int {
        var d = Array(0...b.count)
        guard !a.isEmpty else { return b.count }
        for i in 1...a.count {
            var p = d[0]
            d[0] = i
            if b.isEmpty { continue }
            for j in 1...b.count {
                let t = d[j]
                d[j] = min(d[j] + 1, d[j - 1] + 1, p + (a[i - 1] == b[j - 1] ? 0 : 1))
                p = t
            }
        }
        return d[b.count]
    }

    /// Best edit distance of needle against any substring of hay.
    static func inside(_ needle: [Character], _ hay: [Character]) -> Int {
        var prev = [Int](repeating: 0, count: hay.count + 1)
        guard !needle.isEmpty else { return 0 }
        for i in 1...needle.count {
            var cur = [i] + [Int](repeating: 0, count: hay.count)
            if !hay.isEmpty {
                for j in 1...hay.count {
                    cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (needle[i - 1] == hay[j - 1] ? 0 : 1))
                }
            }
            prev = cur
        }
        return prev.min() ?? 0
    }

    /// The term with the case ending the speaker said: «Горбунову» →
    /// Горбунову, «ОКВЭДы» → ОКВЭДы. Only a Cyrillic term ending in a
    /// consonant, and only when the span without the ending sounds
    /// closer to the term than with it. Not for an abbreviation said
    /// letter by letter: the «а» of «кбэка» is a letter's name.
    static func inflect(span: String, written: String, spoken: String) -> String {
        guard let last = span.split(separator: " ").last.map(String.init),
              let termLast = written.split(separator: " ").last.map(String.init),
              let final = termLast.last else { return written }
        guard all(termLast, in: "А"..."Я", "Ё"..."Ё", "а"..."я", "ё"..."ё", "-"..."-"),
              !"аеёиоуыэюяйь".contains(Character(final.lowercased())) else { return written }
        if isUpper(termLast), spoken.last.map({ "аеёиоуыэюя".contains($0) }) ?? true { return written }
        let low = last.lowercased()
        for e in endings where e != "ь" && low.count - e.count >= 2 && low.hasSuffix(e)
            && !termLast.lowercased().hasSuffix(e) {
            let tk = key(termLast.lowercased())
            if dist(key(String(low.dropLast(e.count))), tk) < dist(key(low), tk) {
                return written + e
            }
            return written
        }
        return written
    }

    /// Python's `round(x, 2)`, near enough: the scores only order offers.
    private static func round2(_ x: Double) -> Double { (x * 100).rounded(.toNearestOrEven) / 100 }

    // MARK: - Candidates

    public func candidates(in text: String, minScore: Double = 0.72, limit: Int = 6) -> [Candidate] {
        let words = Self.matches(Self.spanWordRegex, in: text)
            .map { w -> String in
                var w = w
                while let l = w.last, l == "." || l == "-" { w.removeLast() }
                return w
            }
            .filter { !$0.isEmpty }
        var best: [String: Double] = [:]          // "span\u{0}written"
        var order: [(span: String, written: String)] = []
        func offer(_ sp: String, _ written: String, _ score: Double) {
            let k = sp + "\u{0}" + written
            if let old = best[k] {
                if old < score { best[k] = score }
            } else {
                best[k] = score
                order.append((sp, written))
            }
        }
        for n in 1...3 where words.count >= n {
            for i in 0...(words.count - n) {
                let span = Array(words[i..<(i + n)])
                let sp = span.joined(separator: " ")
                let stemmed = (span.dropLast() + [Self.stem(span[n - 1])]).joined(separator: " ")
                var keys = [Self.key(sp)]
                let k2 = Self.key(stemmed)
                if k2 != keys[0] { keys.append(k2) }
                for k in keys where k.count >= 2 {
                    for form in forms {
                        if abs(form.key.count - k.count) > max(2, form.key.count / 2) { continue }
                        let score = 1 - Double(Self.dist(k, form.key)) / Double(max(k.count, form.key.count))
                        if score >= minScore { offer(sp, form.written, score) }
                    }
                }
            }
        }
        for w in words where w.count >= 4 && Self.isUpper(w) {     // «ННГРНП» holds ИНН and ОГРНИП
            let hk = Self.key(w)
            for form in forms where form.key.count >= 4 && form.key.count < hk.count {
                let score = 1 - Double(Self.inside(form.key, hk)) / Double(form.key.count)
                if score >= minScore { offer(w, form.written, score) }
            }
        }
        // A term already written as it should be is no candidate, and nor
        // is a term the text already has (maybe with a case ending): a
        // longer span around it («Шевчуку и» → Шевчук) would only teach
        // Bloom to eat the neighbour word.
        var have = Set<String>()
        for w in Self.matches(Self.wordRegex, in: text) {
            have.insert(w)
            for e in Self.endings where w.hasSuffix(e) && w.count - e.count >= 3 {
                have.insert(String(w.dropLast(e.count)))
            }
        }
        var out: [Candidate] = []
        for (sp, written) in order where sp != written {
            let term = Self.inflect(span: sp, written: written, spoken: spoken[written] ?? "")
            guard sp != term else { continue }
            let termLast = term.split(separator: " ").last.map(String.init) ?? term
            if have.contains(termLast) || Self.containsWord(term, in: text) { continue }
            out.append(Candidate(span: sp, term: term, score: Self.round2(best[sp + "\u{0}" + written] ?? 0)))
        }
        // Stable, as Python's sort: equal scores keep the order found.
        let sorted = out.enumerated().sorted { a, b in
            a.element.score != b.element.score ? a.element.score > b.element.score : a.offset < b.offset
        }.map(\.element)
        var seen = Set<String>()
        var result: [Candidate] = []
        for c in sorted where !seen.contains(c.term) {
            seen.insert(c.term)
            result.append(c)
        }
        return Array(result.prefix(limit))
    }

    // MARK: - What of the answer to keep

    /// The model's answer with every change Bloom may not make put back as
    /// the input had it (scripts/bloom/merge.py). The two are lined up
    /// word by word; a changed stretch stays when it is an offered
    /// candidate, when both sides sound the same («Псн» → ПСН, «Лэндинг»
    /// → лендинг), or when it only drops a word said twice nearby («мы
    /// уже мы»). An answer that adds a word is a rewrite: the input
    /// stands. The answer's punctuation stays. On Egor's live phrases
    /// (09.12) this kept 47 of 53 terms and gave back «об лес» and ОСНО,
    /// which the model had eaten.
    public static func merge(input x: String, answer y: String, candidates: [Candidate]) -> String {
        let xs = matches(mergeWordRegex, in: x)
        let ns = y as NSString
        let ym = mergeWordRegex.matches(in: y, range: NSRange(location: 0, length: ns.length)).map(\.range)
        let ys = ym.map { ns.substring(with: $0) }
        let low = xs.map { $0.lowercased() }
        let offers = Set(candidates.map { $0.span.lowercased() + "\u{0}" + $0.term.lowercased() })
        var out = ""
        var pos = 0
        for hunk in diff(low, ys.map { $0.lowercased() }) {
            let old = xs[hunk.a].joined(separator: " ")
            let new = ys[hunk.b].joined(separator: " ")
            let keep: Bool
            if !old.isEmpty, !new.isEmpty {
                keep = offers.contains(old.lowercased() + "\u{0}" + new.lowercased()) || soundsSame(old, new)
            } else if !old.isEmpty {
                let near = Array(low[max(0, hunk.a.lowerBound - 3)..<hunk.a.lowerBound])
                    + Array(low[hunk.a.upperBound..<min(low.count, hunk.a.upperBound + 3)])
                keep = low[hunk.a].allSatisfy { near.contains($0) }
            } else {
                return x
            }
            if keep { continue }
            if !new.isEmpty {
                let s = ym[hunk.b.lowerBound].location
                let e = ym[hunk.b.upperBound - 1].location + ym[hunk.b.upperBound - 1].length
                out += ns.substring(with: NSRange(location: pos, length: s - pos)) + old
                pos = e
            } else {
                let at = hunk.b.lowerBound > 0 ? ym[hunk.b.lowerBound - 1].location + ym[hunk.b.lowerBound - 1].length : 0
                out += ns.substring(with: NSRange(location: pos, length: at - pos)) + (at > 0 ? " " + old : old + " ")
                pos = at
            }
        }
        out += ns.substring(from: pos)
        while out.contains("  ") { out = out.replacingOccurrences(of: "  ", with: " ") }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static let mergeWordRegex = try! NSRegularExpression(pattern: "[\\w.-]*\\w")

    /// `key` twice: once more merges what its one pass leaves apart
    /// («э» → «е» → «и»).
    static func soundsSame(_ a: String, _ b: String) -> Bool {
        key(String(key(a))) == key(String(key(b)))
    }

    /// The stretches where two word lists differ, by their longest
    /// common subsequence: (a's range, b's range), in order.
    static func diff(_ a: [String], _ b: [String]) -> [(a: Range<Int>, b: Range<Int>)] {
        let n = a.count, m = b.count
        var l = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                l[i][j] = a[i] == b[j] ? l[i + 1][j + 1] + 1 : max(l[i + 1][j], l[i][j + 1])
            }
        }
        var hunks: [(a: Range<Int>, b: Range<Int>)] = []
        var i = 0, j = 0, si = 0, sj = 0
        func close() {
            if si < i || sj < j { hunks.append((si..<i, sj..<j)) }
        }
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                close()
                i += 1; j += 1
                si = i; sj = j
            } else if j < m, i == n || l[i][j + 1] >= l[i + 1][j] {
                j += 1
            } else {
                i += 1
            }
        }
        close()
        return hunks
    }

    static func containsWord(_ term: String, in text: String) -> Bool {
        let pattern = "(?<!\\w)" + NSRegularExpression.escapedPattern(for: term) + "(?!\\w)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}
