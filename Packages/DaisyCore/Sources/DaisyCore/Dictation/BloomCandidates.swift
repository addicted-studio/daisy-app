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

    /// How a language is written, for where a misheard term can sit
    /// (13.12.2026: Bloom on Daisy's 12 languages). Japanese, Korean and
    /// Chinese have no spaces to split words on, and are compared in Latin
    /// letters (`romanize`).
    public enum Script: Sendable, Equatable {
        case alphabetic, japanese, korean, chinese

        public init(language: String) {
            switch language {
            case "ja": self = .japanese
            case "ko": self = .korean
            case "zh": self = .chinese
            default: self = .alphabetic
            }
        }
    }

    private let script: Script
    /// (sound key, written) for every spoken and written form.
    private let forms: [(key: [Character], written: String)]
    /// The first spoken form of each term: whether its last sound is a
    /// letter name decides if a case ending may be added.
    private let spoken: [String: String]
    /// Japanese, Korean, Chinese: each spoken form and its term, so a form
    /// found as it is in the text is a span of its own.
    private let spokenOf: [String: String]
    /// Every term as written, and those said in more than one word
    /// («эй пи ай» → API): see `fits`.
    private let written: Set<String>
    private let saidInWords: Set<String>

    /// Entries are (spoken, written): «фигма» → «Figma», «и эн эн» → «ИНН».
    public init(entries: [(spoken: String, written: String)], script: Script = .alphabetic) {
        var forms: [(key: [Character], written: String)] = []
        var spoken: [String: String] = [:]
        var spokenOf: [String: String] = [:]
        var saidInWords = Set<String>()
        for entry in entries {
            if entry.spoken.contains(" ") { saidInWords.insert(entry.written) }
            if spoken[entry.written] == nil { spoken[entry.written] = entry.spoken }
            if spokenOf[entry.spoken] == nil { spokenOf[entry.spoken] = entry.written }
            for form in Set([entry.spoken, entry.written]) {
                let k = script == .alphabetic ? Self.key(form) : Self.key(Self.romanize(form))
                if k.count >= 2 { forms.append((k, entry.written)) }
            }
        }
        self.script = script
        self.forms = forms
        self.spoken = spoken
        self.spokenOf = script == .alphabetic ? [:] : spokenOf
        self.written = Set(entries.map(\.written))
        self.saidInWords = saidInWords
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

    /// Letters no table here knows, put to their nearest sound (12.12).
    private static let extra: [Character: String] = [
        "і": "и", "є": "е", "ґ": "г", "ß": "сс", "ł": "л", "ø": "е", "æ": "е", "œ": "е", "đ": "д",
        "І": "И", "Є": "Е", "Ґ": "Г",
    ]

    /// Accents off (Ukrainian ї → і, German ä → a, Polish ą → a) and the
    /// letters `extra` knows mapped: Python's NFD without combining marks.
    static func fold(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars
        where scalar.properties.canonicalCombiningClass == .notReordered {
            scalars.append(scalar)
        }
        var out = ""
        for c in String(scalars) { out += extra[c] ?? String(c) }
        return out
    }

    /// Japanese, Korean and Chinese in Latin letters: ICU's Any-Latin, as
    /// PyICU gave it to the training (`Any-Latin; Latin-ASCII; Lower`).
    static func romanize(_ text: String) -> String {
        text.applyingTransform(StringTransform("Any-Latin; Latin-ASCII; Lower"), reverse: false) ?? text
    }

    /// Rough sound key of a spoken form or a recognised word.
    static func key(_ text: String) -> [Character] {
        let text = fold(text)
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
        if script != .alphabetic { return candidatesCJK(in: text, minScore: minScore, limit: limit) }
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

    // MARK: - Japanese, Korean, Chinese

    private static let japaneseRun = try! NSRegularExpression(pattern: "[\\u30a0-\\u30ffA-Za-z0-9ー・]{2,}")
    private static let koreanStrip = try! NSRegularExpression(pattern: "[^\\uac00-\\ud7afA-Za-z0-9]")
    private static let latinRun = try! NSRegularExpression(pattern: "[A-Za-z0-9]{2,}")
    private static let hanziRun = try! NSRegularExpression(pattern: "[\\u3400-\\u9fff]{2,}")

    /// `s` from scalar `a` up to `b`: Python slices code points.
    private static func slice(_ s: [Unicode.Scalar], _ a: Int, _ b: Int) -> String {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: s[a..<b])
        return String(v)
    }

    /// Where a misheard term can sit, by script. Japanese: runs of katakana
    /// or Latin (brands come out in katakana); Korean: the start of each
    /// spaced word (particles follow); Chinese: Latin runs and windows of
    /// 2–6 hanzi. Every spoken form the dictionary has is a span wherever
    /// it occurs.
    func spansCJK(_ text: String) -> Set<String> {
        var out = Set<String>()
        for sp in spokenOf.keys where !sp.isEmpty && text.contains(sp) { out.insert(sp) }
        switch script {
        case .japanese:
            for run in Self.matches(Self.japaneseRun, in: text) {
                let s = Array(run.unicodeScalars)
                for a in 0..<s.count { for b in stride(from: a + 2, through: s.count, by: 1) { out.insert(Self.slice(s, a, b)) } }
            }
        case .korean:
            for word in text.split(whereSeparator: \.isWhitespace) {
                let w = String(word)
                let ns = w as NSString
                let kept = Self.koreanStrip.stringByReplacingMatches(
                    in: w, range: NSRange(location: 0, length: ns.length), withTemplate: "")
                let s = Array(kept.unicodeScalars)
                if s.count >= 2 { for b in 2...s.count { out.insert(Self.slice(s, 0, b)) } }
            }
        case .chinese:
            for run in Self.matches(Self.latinRun, in: text) { out.insert(run) }
            for run in Self.matches(Self.hanziRun, in: text) {
                let s = Array(run.unicodeScalars)
                for a in 0..<s.count {
                    let end = min(s.count, a + 6)
                    if a + 2 <= end { for b in (a + 2)...end { out.insert(Self.slice(s, a, b)) } }
                }
            }
        case .alphabetic:
            break
        }
        return out
    }

    func candidatesCJK(in text: String, minScore: Double, limit: Int) -> [Candidate] {
        let floor = script == .chinese ? 0.85 : minScore
        var best: [String: (span: String, written: String, score: Double)] = [:]
        for sp in spansCJK(text) {
            let k = Self.key(Self.romanize(sp))
            let exact = spokenOf[sp]
            if k.count < (exact != nil ? 2 : 4) { continue }
            for form in forms {
                if abs(form.key.count - k.count) > max(2, form.key.count / 3) { continue }
                var score = 1 - Double(Self.dist(k, form.key)) / Double(max(k.count, form.key.count))
                if exact == form.written { score = 1 }
                let id = sp + "\u{0}" + form.written
                if score >= floor, (best[id]?.score ?? 0) < score { best[id] = (sp, form.written, score) }
            }
        }
        let out = best.values
            .filter { $0.span != $0.written && !text.contains($0.written) }
            .map { Candidate(span: $0.span, term: $0.written, score: Self.round2($0.score)) }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                let la = a.span.unicodeScalars.count, lb = b.span.unicodeScalars.count
                return la != lb ? la > lb : (a.span, a.term) < (b.span, b.term)
            }
        var seen = Set<String>()
        var result: [Candidate] = []
        for c in out where !seen.contains(c.term) {
            seen.insert(c.term)
            result.append(c)
        }
        return Array(result.prefix(limit))
    }

    // MARK: - The classifier's input

    /// The text with the span in brackets, as scripts/bloom/cls_train.py
    /// `mark` writes it: the first place it occurs.
    public static func mark(_ text: String, span: String) -> String {
        guard let r = text.range(of: span, options: .literal) else { return text }
        return text[..<r.lowerBound] + "[" + span + "]" + text[r.upperBound...]
    }

    /// `text` with each span replaced by its term, once: at word
    /// boundaries, or anywhere for Japanese, Korean and Chinese.
    public static func apply(_ picks: [(span: String, term: String)], to text: String, script: Script) -> String {
        var text = text
        for pick in picks {
            if script != .alphabetic {
                if let r = text.range(of: pick.span, options: .literal) { text.replaceSubrange(r, with: pick.term) }
                continue
            }
            let pattern = "(?<!\\w)" + NSRegularExpression.escapedPattern(for: pick.span) + "(?!\\w)"
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
                  let r = Range(m.range, in: text) else { continue }
            text.replaceSubrange(r, with: pick.term)
        }
        return text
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

// MARK: - Words that are never a term

nonisolated public extension BloomCandidates {
    /// Swear words start like this. Said that often, one of them always
    /// sounds a little like some term: «блять» is a letter from «клод»,
    /// and the classifier put Claude in its place (Egor, 14.12.2026).
    /// A span with such a word is not offered.
    static let swearPrefixes = [
        "бля", "хуй", "хуя", "хуе", "хуи", "хую", "нахуй", "нахуя", "нихуя", "нихуе", "похуй", "похуе",
        "охуе", "охуи", "пизд", "распизд", "спизд", "еба", "ебл", "ебу", "ебн", "заеб", "наеб", "уеб",
        "выеб", "съеб", "отъеб", "долбоеб", "сука", "суки", "суке", "суку", "сукой", "сучар", "мудак",
        "мудил", "гандон", "говн",
    ]

    /// Whether `span` holds a swear word.
    static func holdsSwearWord(_ span: String) -> Bool {
        matches(wordRegex, in: span).contains { word in
            let w = word.lowercased().replacingOccurrences(of: "ё", with: "е")
            return swearPrefixes.contains { w.hasPrefix($0) }
        }
    }

    /// Everyday words of design and code talk that sound like a term but
    /// are just what was said: «футер» is a letter from Flutter, «бейджи»
    /// has the very sound key of «пиджей» (Pidgo). The classifier put
    /// both in on 15.12.2026 («Вот и о Flutter оставим Pidgo», Egor). A
    /// word that starts like this is never offered, nor replaced by the
    /// polish (`DictationCleanup.keepingHeardWords`).
    static let plainWordPrefixes = [
        "футер", "хедер", "хэдер", "бейдж", "бэйдж", "деплой", "деплоя", "деплою", "фича", "фичи", "фичу",
        "фиче", "юзер", "токен", "паддинг", "лейбл", "стейт", "гайдлайн", "мерж", "сетк",
        // «Ресерч», «поресерчим», «присерчить» (17.12.2026: the polish
        // made «удалять по ресерче» into «по рецепции», Egor).
        "ресерч", "рисерч", "поресерч", "порисерч", "присерч", "research",
        // «пипл» (people) is PayPal to Bloom at 0.8: «Олл Пипл» came out
        // «Олл PayPal» (Egor, 17.12.2026).
        "пипл",
        // «трек» and «триал» are a letter from the brand stem «трелл»
        // (0.75, 0.8): «прикрепить свой трек» came out «свой Trello»
        // three times in a week, «в триали» once (Egor, 19.12.2026).
        "трек", "триал",
        // «версию» is a letter from «версель» (0.83): «давай версию с
        // китайскими субтитрами» came out «давай Vercel» (Egor,
        // 23.12.2026), once in some forty «версия» of that week.
        // «версель», «в верселе» don't start so and stay Vercel.
        "верси",
    ]

    /// The same, but whole words only, as too short for a prefix: «ум» in
    /// its cases. With the next word it sounds like «юмани» («ума и» 0.8,
    /// «ума не» 1.0), and «с ума» like Zoom (0.75): «доведем до ума и до
    /// релиза» came out «до ЮMoney до релиза» (Egor, 15.12.2026).
    ///
    /// «демо» is a letter from «тимс» (0.75): «Про демо изучи для начала
    /// наш сайт» came out «Про Teams» (Egor, 22.12.2026). Whole, as
    /// «демон» and «демонтаж» are other words.
    ///
    /// «хиро» is a page's first screen, the hero. Whole, in the forms a
    /// recogniser writes it: «хирург» and «Хиросима» are other words.
    static let plainWords: Set<String> = ["ум", "ума", "уму", "умом", "уме", "демо",
                                          "хиро", "хира", "хиру", "хире", "hero"]

    /// Plain words the cloud speech service is told to expect, beside the
    /// names. On its own it writes «в хиро» as «в Jira», with Jira among
    /// its terms or with no terms at all: «написать информацию в хиро на
    /// главный сайт» came out «в Jira» (Egor, 23.12.2026). On ten
    /// synthetic phrases it wrote Jira in five; told «хиро», in none
    /// («хиро» in eight, «Hira» in two), and Jira in six of six said
    /// «джира».
    static let spokenPlainTerms = ["хиро"]

    /// Whether `span` holds one of `plainWordPrefixes` or `plainWords`, or
    /// a loanword (`isLoanword`, BloomLoanwords.swift).
    static func holdsPlainWord(_ span: String) -> Bool {
        matches(wordRegex, in: span).contains { word in
            let w = word.lowercased().replacingOccurrences(of: "ё", with: "е")
            return plainWords.contains(w) || plainWordPrefixes.contains { w.hasPrefix($0) } || isLoanword(w)
        }
    }

    /// The words every sentence is made of: particles, conjunctions,
    /// prepositions, pronouns, «быть», «мочь» and the like, and numbers.
    /// Short and said all the time, each is a letter from some term:
    /// «три» from the brand stem «трелл» (0.75), «это» is ЭДО (1.0),
    /// «вот» Word, «как» Grok, «давай» DeFi, «по» ПАО. In 964 of Egor's
    /// dictations (13–19.12.2026) such words drew over 1500 offers, and
    /// the classifier took «встречается три раза» as «Trello раза»,
    /// «в три колонки» as «в Trello колонки» (19.12, 17.12), «это» as ЭДО
    /// twice. Lowercase, «ё» as «е».
    static let everydayWords: Set<String> = {
        var words: Set<String> = [
            "и", "а", "но", "да", "нет", "или", "либо", "что", "чтобы", "как", "так", "же", "ли", "бы", "не", "ни",
            "ну", "вот", "вон", "то", "это", "если", "раз", "хоть", "хотя", "пусть", "уж", "ведь", "даже", "лишь",
            "только", "тоже", "также", "еще", "уже", "вроде", "типа", "будто", "ага", "угу", "ладно", "хорошо",
            "этот", "эта", "эти", "этого", "этой", "этому", "этом", "этим", "этих", "эту", "этими",
            "тот", "та", "те", "того", "той", "тому", "том", "тем", "тех", "ту", "теми",
            "такой", "такая", "такое", "такие", "такого", "такую", "таким", "таких",
            "тут", "там", "здесь", "туда", "сюда", "оттуда", "тогда", "когда", "где", "куда", "откуда",
            "сейчас", "потом", "теперь", "пока", "всегда", "никогда", "иногда", "снова", "опять", "сразу",
            "вообще", "просто", "очень", "почти", "совсем", "кстати", "короче", "конечно", "наверное",
            "почему", "потому", "зачем", "поэтому", "сколько", "столько", "много", "мало", "чуть",
            "более", "менее", "больше", "меньше", "лучше", "хуже",
            "я", "ты", "он", "она", "оно", "мы", "вы", "они", "меня", "тебя", "его", "ее", "нас", "вас", "их",
            "мне", "тебе", "ему", "ей", "нам", "вам", "им", "мной", "тобой", "нами", "вами", "ими",
            "него", "нее", "них", "нему", "ней", "ним", "ними", "себя", "себе", "собой",
            "кто", "кого", "кому", "кем", "ком", "чего", "чему", "чем",
            "мой", "моя", "мое", "мои", "моего", "моей", "моему", "моим", "моих", "мою",
            "твой", "твоя", "твое", "твои", "наш", "наша", "наше", "наши", "нашего", "нашей",
            "ваш", "ваша", "ваше", "ваши", "свой", "своя", "свое", "свои", "своего", "своей", "своему", "своим",
            "своих", "свою", "весь", "вся", "все", "всего", "всей", "всему", "всем", "всех", "всю", "всеми",
            "сам", "сама", "само", "сами", "самого", "самой", "самом",
            "какой", "какая", "какое", "какие", "какого", "какую", "каким", "каких",
            "который", "которая", "которое", "которые", "которого", "которой", "которую", "которых",
            "в", "во", "на", "с", "со", "к", "ко", "по", "из", "за", "у", "о", "об", "от", "до", "для", "при",
            "про", "без", "над", "под", "через", "между", "перед", "после", "около", "кроме",
            "есть", "был", "была", "было", "были", "будет", "будут", "буду", "будем",
            "могу", "можешь", "может", "можем", "могут", "можно", "нужно", "надо", "нельзя",
            "давай", "давайте", "хочу", "хочешь", "хочет", "знаю", "думаю",
            "ноль", "один", "одна", "одно", "одни", "одного", "одной", "одному", "одним", "одном", "одну",
            "два", "две", "двух", "двум", "двумя", "три", "трех", "трем", "тремя",
            "четыре", "четырех", "четырем", "пять", "пяти", "пятью", "шесть", "шести", "семь", "семи",
            "восемь", "восьми", "девять", "девяти", "десять", "десяти", "сто", "тысяча", "тысячи", "тысяч",
        ]
        // «третья», «первого»: the first ten in their cases.
        for stem in ["перв", "втор", "трет", "четверт", "пят", "шест", "седьм", "восьм", "девят", "десят"] {
            for ending in ["ый", "ой", "ий", "ая", "ья", "ое", "ье", "ые", "ьи", "ого", "ьего", "ому", "ьему",
                           "ым", "ьим", "ом", "ьем", "ую", "ью", "ьей", "ых", "ьих", "ыми", "ьими"] {
                words.insert(stem + ending)
            }
        }
        return words
    }()

    /// Whether `span` is everyday words and nothing else: «три», «а то»,
    /// «как-то», «в три». Letters spelled out stay an offer, as some are
    /// such words too: «о о о» is ООО, «а о» АО. A span with any other
    /// word in it is offered as before: «и эн эн», «в трелло».
    static func isOnlyEverydayWords(_ span: String) -> Bool {
        let words = matches(wordRegex, in: span).map { $0.lowercased().replacingOccurrences(of: "ё", with: "е") }
        return !words.isEmpty && words.allSatisfy(everydayWords.contains) && !isSpelledOut(span)
    }

    /// A span Bloom must not touch: a swear word or a plain word in it,
    /// or everyday words only.
    static func isNeverATerm(_ span: String) -> Bool {
        holdsSwearWord(span) || holdsPlainWord(span) || isOnlyEverydayWords(span)
    }

    // MARK: - Offers that can't be right (18.12.2026)

    /// The names of letters, Latin and Russian, as a recogniser writes
    /// them when a word is spelled out: «Си Джей», «эс эм эс», «пэ эс эн».
    static let letterNameWords: Set<String> = [
        "эй", "би", "си", "ди", "и", "эф", "джи", "эйч", "ай", "джей", "кей", "эл", "эм", "эн", "оу",
        "пи", "кью", "ар", "эс", "ти", "ю", "ви", "дабл", "экс", "икс", "уай", "зед", "зи",
        "а", "бэ", "бе", "вэ", "ве", "гэ", "ге", "дэ", "де", "е", "жэ", "же", "зэ", "зе", "й", "ка",
        "эль", "о", "пэ", "пе", "эр", "тэ", "те", "у", "цэ", "це", "чэ", "че", "ха", "ша", "ща", "ы", "э", "я",
    ]

    /// Whether `span` is two words or more, each a letter's name.
    static func isSpelledOut(_ span: String) -> Bool {
        let words = matches(wordRegex, in: span).map { $0.lowercased().replacingOccurrences(of: "ё", with: "е") }
        return words.count >= 2 && words.allSatisfy(letterNameWords.contains)
    }

    /// Two capitals or more of one alphabet, maybe with a case ending
    /// after them: «ОСНО», «KPI», «ОКВЭДы».
    static func isAbbreviation(_ term: String) -> Bool {
        var letters = term.filter(\.isLetter)
        for _ in 0..<3 {
            guard let last = letters.last, ("а"..."я").contains(last) || last == "ё" else { break }
            letters.removeLast()
        }
        return letters.count >= 2 && (all(letters, in: "А"..."Я", "Ё"..."Ё") || all(letters, in: "A"..."Z"))
    }

    /// Whether offer `c` can be right in `text`; `candidates` makes offers
    /// by sound alone, these by what the words are (Egor's live phrases
    /// of 15.12, where the classifier took them):
    /// - A word written as one of the terms is that term: «Кипиани» stays.
    /// - A term the text has in other capitals is offered for those words
    ///   only: with «Псн» said, ОСНО isn't ПСН («с ОСНО на Псн» came out
    ///   «с ПСН на Псн»).
    /// - Letters spelled out make an abbreviation, not a name: «Си Джей»
    ///   isn't Pidgo («пиджей»). And an abbreviation said as a word
    ///   («осно») isn't two words that aren't letters: «отдали в раз на
    ///   проверку» isn't ОСНО. A term said in several words («эй пи ай»,
    ///   «гит хаб») is offered for several words as before.
    /// - A name that doesn't decline because its cases are a word
    ///   (`BrandCorrections.Entry.inflects`) is that word unless it comes
    ///   after «в» or «из»: «Карта не подходит» is a card, «задачу в
    ///   карты» is Karto.
    /// - A name with Apple's small «i» is said «ай» first: «Cloud» alone
    ///   isn't iCloud (`hearsLeadingI`).
    func fits(_ c: Candidate, in text: String) -> Bool {
        if written.contains(c.span) { return false }
        if Self.startsWithSmallI(c.term), !Self.hearsLeadingI(c.span) { return false }
        let term = c.term.lowercased()
        if Self.matches(Self.wordRegex, in: text).contains(where: { $0.lowercased() == term && $0 != c.span }) {
            return false
        }
        if let brand = BrandCorrections.entries.first(where: { $0.latin == c.term && !$0.inflects }),
           !brand.stems.contains(c.span.lowercased()) {
            return Self.productPrepositions.contains(Self.word(before: c.span, in: text)?.lowercased() ?? "")
        }
        guard Self.matches(Self.wordRegex, in: c.span).count >= 2,
              !saidInWords.contains(where: { c.term.hasPrefix($0) }) else { return true }
        return Self.isSpelledOut(c.span) == Self.isAbbreviation(c.term)
    }

    /// iCloud, iPhone, iOS: a small «i» and a capital after it.
    static func startsWithSmallI(_ term: String) -> Bool {
        let first = Array(term.prefix(2))
        return first.count == 2 && first[0] == "i" && first[1].isUppercase
    }

    /// Whether `span` starts with the «ай» such a name is said with:
    /// «айклауд», «Ай клауд», «icloud». `key` reads the written «iCloud»
    /// as «иклауд», a letter from «Cloud» (0.83), and Claude is as near
    /// (0.83): Egor said «клод», the cloud service wrote «в правила общие
    /// для Cloud», and of the two offers the classifier took iCloud
    /// (23.12.2026). «и Cloud», with the conjunction, even had its very
    /// key.
    static func hearsLeadingI(_ span: String) -> Bool {
        let s = span.lowercased()
        return s.hasPrefix("ай") || s.hasPrefix("аи") || s.hasPrefix("i")
    }

    /// «в Karto», «из Karto»: where a name that is also a word in its
    /// cases («карта», «карты») can be the name.
    static let productPrepositions: Set<String> = ["в", "во", "из"]

    /// The word right before the first `span` in `text`, as `apply` finds it.
    static func word(before span: String, in text: String) -> String? {
        let pattern = "(?<!\\w)" + NSRegularExpression.escapedPattern(for: span) + "(?!\\w)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        else { return nil }
        return matches(wordRegex, in: (text as NSString).substring(to: m.range.location)).last
    }

    /// Offers `candidates` misses, both sure ones, the classifier to say
    /// whether they are meant:
    /// - A Russian abbreviation of the dictionary written in small letters
    ///   («Псн», «ндс») in capitals. Three letters or more: «ип», «рф»
    ///   stay to it.
    /// - A Latin abbreviation said as a word, «апи» for API: `key` reads
    ///   «API» as its letters' names, never as the word people say. Only
    ///   when the word sounds exactly like it (Egor, 15.12: «Апи отдаёт
    ///   пятисотую» went to Apple, the only offer).
    /// - The same abbreviation in Russian capitals, «КПИ» for KPI, «СМС»
    ///   for SMS (19.12): in capitals `key` reads the Russian letters'
    ///   names, «ка пэ и», and nothing sounds like that.
    /// - A Latin abbreviation of the dictionary in small letters, «cogs»,
    ///   «Cogs» for COGS, as the Russian one above.
    func spellingOffers(in text: String) -> [Candidate] {
        var out: [Candidate] = []
        func offer(_ w: String, _ term: String) {
            if !Self.containsWord(term, in: text), !out.contains(where: { $0.span == w || $0.term == term }) {
                out.append(Candidate(span: w, term: term, score: 1))
            }
        }
        let latin = written.filter { Self.isAbbreviation($0) && Self.all($0, in: "A"..."Z") && $0.count >= 3 }
            .map { (term: $0, key: Self.key($0.lowercased())) }
        for w in Self.matches(Self.wordRegex, in: text)
        where w.count >= 3 && !Self.isUpper(w) && Self.all(w, in: "А"..."Я", "Ё"..."Ё", "а"..."я", "ё"..."ё") {
            let up = w.uppercased()
            if written.contains(up), Self.isAbbreviation(up) { offer(w, up) }
            let k = Self.key(w)
            for t in latin where t.key == k { offer(w, t.term) }
        }
        for w in Self.matches(Self.wordRegex, in: text) where w.count >= 3 {
            if Self.isUpper(w), Self.all(w, in: "А"..."Я", "Ё"..."Ё"), !written.contains(w) {
                let k = Self.key(w.lowercased())
                for t in latin where t.key == k { offer(w, t.term) }
            } else if !Self.isUpper(w), Self.all(w, in: "A"..."Z", "a"..."z") {
                let up = w.uppercased()
                if written.contains(up), Self.isAbbreviation(up) { offer(w, up) }
            }
        }
        return out
    }

    /// The offers for `text` that can be right: `candidates` that `fits`,
    /// and `spellingOffers` first, as the surest.
    func sensibleCandidates(in text: String) -> [Candidate] {
        let sure = spellingOffers(in: text)
        return sure + candidates(in: text).filter { c in fits(c, in: text) && !sure.contains { $0.term == c.term } }
    }

    /// 0…1, how alike `heard` and `term` sound: `key` against `key`, the
    /// last word of `heard` also without its case ending, and the term
    /// also with its capitals read apart («ChatGPT» → Chat GPT, said
    /// «чат джи пи ти») and «ch», «sh» as one sound.
    static func soundAlike(_ heard: String, _ term: String) -> Double {
        let apart = term.replacingOccurrences(of: "(?<=[a-z])(?=[A-Z])", with: " ", options: .regularExpression)
        let digraphs = apart.replacingOccurrences(of: "ch", with: "ч").replacingOccurrences(of: "Ch", with: "Ч")
            .replacingOccurrences(of: "sh", with: "ш").replacingOccurrences(of: "Sh", with: "Ш")
        let termKeys = Set([term, apart, digraphs]).map { key($0) }
        let words = heard.split(separator: " ").map(String.init)
        var keys = [key(heard)]
        if let last = words.last { keys.append(key((words.dropLast() + [stem(last)]).joined(separator: " "))) }
        var best = 0.0
        for k in keys {
            for t in termKeys {
                let n = max(k.count, t.count)
                if n > 0 { best = max(best, 1 - Double(dist(k, t)) / Double(n)) }
            }
        }
        return best
    }
}
