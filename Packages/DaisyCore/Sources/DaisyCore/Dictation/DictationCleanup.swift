// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationCleanup.swift
//  DaisyCore
//
//  «Fix dictation by context» (28.11.2026 on the Mac, 01.12 on the
//  iPhone's keyboard): between recognition and insertion a dictation's
//  text may go once to a model, which replaces the words the recognizer
//  misheard for the context and fixes grammar, punctuation and false
//  starts. It does not rewrite: the meaning, the wording and the length
//  stay, and nothing is added.
//
//  This file is the deciding both apps share (01.12, moved here from the
//  Mac's Daisy/DictationCleanup.swift, which the phone had copied): how
//  long a dictation may be and how long its answer may take, how a reply
//  ended, and whether the answer is the same text corrected. That last
//  check is what keeps a model's own words out of a person's field, so
//  there is one of it. The rules the model is given are beside it
//  (`DictationCleanupPrompt`).
//
//  Each app keeps what is its own in an extension or next to this: who is
//  asked and with what yes, the errors a provider throws, the race against
//  the deadline, the log (the Mac: Daisy/DictationCleanup.swift).
//
//  Nothing here logs or keeps a word of what was said.
//

import Foundation

public nonisolated enum DictationCleanup {
    /// How long the answer may take. Past it the text goes in as
    /// recognized: a person who has finished speaking is looking at an
    /// empty field. The floor, for a dictation up to `deadlineFlatChars`.
    public static let deadline: Duration = .milliseconds(2500)
    /// A longer dictation gets a second more per 100 characters, up to
    /// `deadlineMax`: its answer is longer to write, and it is the one a
    /// fix is most worth waiting for. The first answers on the Daisy
    /// Subscription (29.11.2026, beta 1.0.8.61) took 0.9–1.7 s for 43–51
    /// characters, and 171 characters ran out at 2.5 s. To be tuned by
    /// the Mac's bench (`DictationCleanupBench`).
    public static let deadlineFlatChars = 100
    public static let deadlineMax: Duration = .milliseconds(5000)

    /// The deadline for a dictation of `characters` UTF-16 units.
    public static func deadline(forCharacters characters: Int) -> Duration {
        let extra = max(0, characters - deadlineFlatChars)
        return min(deadlineMax, deadline + .milliseconds(extra * 10))
    }
    /// Shorter than this there is no context to correct by («да», «ок,
    /// спасибо»), and the round trip costs more than it can fix.
    public static let minChars = 20
    /// The providers that answer in the JSON envelope keep their summary
    /// floor (a text has to be longer than 40 characters), so a dictation
    /// under 41 isn't sent to them.
    public static let envelopeMinChars = 41
    /// Longer than this (in UTF-16 units, as Daisy's server counts its own
    /// 4,000) the answer can't be written inside the deadline. To be tuned
    /// by the Mac's bench (`DictationCleanupBench`).
    public static let maxChars = 1200

    /// The answer's ceiling: about what was read, since nothing is added
    /// and there is no thinking. 2,048 is also the server's own cap for
    /// the task (src/complete.ts in daisy-api).
    public static func maxTokens(userChars: Int) -> Int {
        min(2_048, 64 + userChars)
    }

    // MARK: - Whether to believe the answer

    /// Why an answer that did come wasn't used.
    public enum Rejection: String, Sendable {
        /// Not the same text corrected (`validate`).
        case reply
        /// Cut at the token ceiling: half a sentence.
        case truncated
        /// The model declined.
        case refused
        /// Ended for some other reason than being finished.
        case stopped
    }

    /// A reply that didn't end because the model had finished, for a
    /// reason with no error of its own.
    public struct UnfinishedReply: Error, Equatable, Sendable {
        public let stopReason: String

        public init(stopReason: String) {
            self.stopReason = stopReason
        }
    }

    /// How a reply ended, by Anthropic's `stop_reason` — for the providers
    /// that read its stream.
    public enum Ending: Equatable, Sendable {
        /// `end_turn`: the model had finished. The only whole answer.
        case finished
        /// `max_tokens`: cut at the token ceiling.
        case truncated
        /// `refusal`: the model declined.
        case refused
        /// Any other reason, by its name.
        case stopped(String)
        /// No stop reason at all: the stream broke off.
        case interrupted
    }

    /// Only `end_turn` is a whole answer. `max_tokens` and `refusal`
    /// arrive as HTTP 200 with text in them, so they are told apart here
    /// by name; no stop reason at all is a stream that broke off. Each
    /// app throws its own error for what isn't `.finished`.
    public static func ending(stopReason: String?) -> Ending {
        switch stopReason {
        case "end_turn": .finished
        case "max_tokens": .truncated
        case "refusal": .refused
        case let other?: .stopped(other)
        case nil: .interrupted
        }
    }

    /// The shortest and the longest a believed answer may be against what
    /// was sent. Fillers and false starts taken out leave under half of a
    /// rambling sentence, so the floor is low — it is `sameText` that says
    /// whether what is left is the person's own; the ceiling stays tight,
    /// because a correction adds punctuation and little else.
    public static let minShare = 0.3
    public static let maxShare = 1.3

    /// The reply as the text to insert, or nil when it isn't the same text
    /// corrected. This string is about to be typed into someone's field in
    /// place of what they said, so everything that isn't plainly their own
    /// words put right is refused:
    ///  - nothing but thinking, or nothing at all;
    ///  - most of it gone, or a third longer;
    ///  - the prompt's own fence, or a privacy placeholder left in it;
    ///  - other words than theirs (`sameText`): an answer to what they
    ///    said, a translation, a refusal, a line before or after the text.
    /// Quotes or a code fence the model wrapped the text in are taken off
    /// first, when the text itself has none.
    public static func validate(_ reply: String, input: String) -> String? {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = unwrapped(ModelReasoning.withoutLeadingThinking(reply, unlessIn: input), unlessIn: source)
        guard !text.isEmpty else { return nil }
        guard acceptsPolish(of: source, result: text, minShare: minShare, maxShare: maxShare, slack: 0)
        else { return nil }
        guard !text.contains(DictationCleanupPrompt.dictationOpenMarker),
              !text.contains(DictationCleanupPrompt.dictationCloseMarker) else { return nil }
        // What the prompt puts in a marker's place; the person's own text
        // may hold the same words, and then they stay.
        if text.contains(DictationCleanupPrompt.redactedMarker), !source.contains(DictationCleanupPrompt.redactedMarker) { return nil }
        guard !PseudonymSession.containsUnrestoredMarker(text) else { return nil }
        guard sameText(text, as: source) else { return nil }
        return text
    }

    /// `validate` off the main actor: the comparison folds and aligns both
    /// texts word by word, and a 1,200-character dictation is a few
    /// hundred of them.
    @concurrent
    public static func validated(_ reply: String, input: String) async -> String? {
        validate(reply, input: input)
    }

    /// The pairs a model wraps an answer in.
    private static let wrappers: [(open: Character, close: Character)] = [
        ("\"", "\""), ("“", "”"), ("«", "»"), ("„", "“"), ("'", "'"), ("‘", "’"), ("`", "`"),
        ("「", "」"), ("『", "』"),
    ]

    /// The text without ONE pair of quotes or a Markdown fence around the
    /// whole of it — only when the dictation has no such character itself
    /// and neither has the inside, so «Привет», — сказал он и «ушёл» keeps
    /// both of its own.
    public static func unwrapped(_ text: String, unlessIn source: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```"), text.hasSuffix("```"), text.count > 6, !source.contains("```") {
            var inside = text.dropFirst(3).dropLast(3)
            // The fence's language tag, when there is one: its first line.
            if let firstBreak = inside.firstIndex(where: \.isNewline),
               !inside[..<firstBreak].contains(where: \.isWhitespace) {
                inside = inside[inside.index(after: firstBreak)...]
            }
            let trimmed = inside.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.contains("```") { return trimmed }
        }
        guard text.count > 2, let first = text.first, let last = text.last else { return text }
        for pair in wrappers where first == pair.open && last == pair.close {
            guard !source.contains(pair.open), !source.contains(pair.close) else { continue }
            let inside = text.dropFirst().dropLast()
            guard !inside.contains(pair.open), !inside.contains(pair.close) else { continue }
            return inside.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    // MARK: Same words

    /// How much of a believed answer may be words the dictation didn't
    /// have: a misheard word put right beyond recognition, a number
    /// written in digits, a product's name restored.
    static let maxNewShare = 0.3
    /// Three new words in a row are a sentence of the model's own.
    static let maxNewRun = 2
    /// Words in front of the first one that lines up with the dictation,
    /// or after the last: one or two can be a misheard opening put right,
    /// more is a line added.
    static let maxEdgeRun = 2
    /// How many of the DICTATION's words may be left out in front of what
    /// the reply keeps: «ну, короче, в общем» and the like. Every answer
    /// the corpus hopes for leaves out two at most.
    static let maxUncoveredHead = 3

    /// And how many after it. A reply that is only the first part of what
    /// was said reads as a perfect correction of that part — every word
    /// the person's own, in order — so what it must not do is stop early:
    /// «allow access for Anna but do not give her admin rights» is not
    /// «Allow access for Anna.» Two words in a long dictation (a trailing
    /// «you know», «как-то так»), one in a short one, where two are a
    /// third of what was said. The corpus needs two, once, in 21 words.
    static func maxUncoveredTail(sourceWords: Int) -> Int {
        min(2, max(1, sourceWords / 8))
    }

    // What these numbers are known to refuse that a person would have
    // wanted, each failing safe (the text goes in as recognized). Left as
    // they are until the bench says how often they bite; a place to start
    // the tuning from:
    //  - several product names restored to Latin in one short Russian
    //    sentence: half the words change script (`scriptFlipped`), or
    //    more than `maxNewShare` of them are new;
    //  - a text dense with numbers written out in digits: each number is
    //    a new word, and three in a row are over `maxNewRun`;
    //  - articles or small words added to a short phrase («send report
    //    to client» → «Send the report to the client»): two new words of
    //    six are over the share;
    //  - a first or last word misheard beyond half its letters: nothing
    //    at the edge stands in for it (`similar`);
    //  - two trailing fillers on a dictation under sixteen words, three
    //    or more on any, four or more leading ones
    //    (`maxUncoveredTail`, `maxUncoveredHead`);
    //  - a clause moved to the very start or end of the text;
    //  - a product's name restored to Latin at the very start or end of
    //    a Japanese or Chinese dictation («フィグマで…» → «Figmaで…»): its
    //    four kana are four words gone from the edge, more than
    //    `maxUncoveredHead`, and the Latin word in their place sounds
    //    like none of them one by one (`similar`); inside the text it
    //    passes.

    private enum Script {
        /// `han`: Chinese characters and Japanese kana — the scripts
        /// written without spaces, compared a character at a time.
        case cyrillic, latin, han, hangul, other
    }

    /// One word of a text, folded for comparing: lower case, no
    /// diacritics, Cyrillic in Latin letters («фигму» and “Figma” are one
    /// letter apart then), ASCII letters and digits only.
    ///
    /// In Chinese and Japanese, which put no spaces between words, the
    /// «word» is one character (29.11: a whole clause used to be one
    /// word, so a homophone put right made the entire clause new and
    /// every real correction was refused). `folded` is then the
    /// character itself, and `reading` how it sounds in Latin letters
    /// («会» and «回» are both “hui”): a character that stands in for a
    /// misheard one at the text's edge has to sound like it (`similar`).
    /// One character rather than `NLTokenizer`'s words: its segmentation
    /// of the misheard text and of the corrected one differ around the
    /// very character that was fixed, so one fix would read as two or
    /// three new words; characters line up exactly as they are.
    private struct Word {
        var folded: [UInt8]
        let script: Script
        var isNumber: Bool
        var reading: [UInt8] = []
    }

    /// The reply is the dictation's own words, corrected.
    ///
    /// Both texts are folded into words (case, diacritics, punctuation and
    /// script don't count) and compared twice. As a bag: a reply word is
    /// NEW when no word of the dictation is near it — the same, an edit or
    /// two apart, or sharing a stem — and only so many may be new, and so
    /// many in a row. In order: the longest run of words the two have in
    /// common, in sequence, has to be most of the reply, and what the
    /// reply has in front of it or after it must stand in for the
    /// dictation's own first or last words («They're» for a misheard
    /// «their»), not be added to them («Sure, …», «Here is the corrected
    /// text: …», «… I fixed the punctuation»). The other way round too:
    /// the dictation may have only a few words in front of what the reply
    /// keeps, and fewer after it — a reply that is the first half of what
    /// was said is not what was said. And the script must not change
    /// sides: a Russian dictation that comes back mostly in Latin letters
    /// was translated, while a product's name restored inside it leaves it
    /// Russian.
    ///
    /// What this cannot tell is a change of meaning made with the person's
    /// own words: an answer written in the question's words, a «not»
    /// added or dropped, a number or a name one letter off, a clause gone
    /// from the middle. The prompt is what keeps a model from those; this
    /// is the net under it, and under the net the Mac's dictation history
    /// keeps the text as it was recognized (`DictationEntry.recognized`).
    public static func sameText(_ reply: String, as source: String) -> Bool {
        // Kana on either side: the characters are read as Japanese, not as
        // Mandarin (`reading(of:japanese:)`).
        let japanese = containsKana(reply) || containsKana(source)
        let r = words(reply, japanese: japanese)
        let s = words(source, japanese: japanese)
        guard !r.isEmpty, !s.isEmpty else { return r.isEmpty && s.isEmpty }
        guard !scriptFlipped(from: s, to: r) else { return false }

        let n = r.count, m = s.count
        // Which reply word is near which word of the dictation, asked
        // once per distinct pair.
        var ids: [[UInt8]: Int] = [:]
        func id(_ word: Word) -> Int {
            if let known = ids[word.folded] { return known }
            let next = ids.count
            ids[word.folded] = next
            return next
        }
        let rid = r.map(id), sid = s.map(id)
        var memo: [Int: Bool] = [:]
        var same = [Bool](repeating: false, count: n * m)
        var known = [Bool](repeating: false, count: n)
        for i in 0..<n {
            for j in 0..<m {
                let key = rid[i] &* 100_003 &+ sid[j]
                let isNear: Bool
                if let cached = memo[key] {
                    isNear = cached
                } else {
                    isNear = near(r[i], s[j])
                    memo[key] = isNear
                }
                if isNear {
                    same[i * m + j] = true
                    known[i] = true
                }
            }
        }

        let newCount = known.lazy.filter { !$0 }.count
        guard newCount <= max(1, Int(Double(n) * maxNewShare)) else { return false }
        var run = 0
        for isKnown in known {
            run = isKnown ? 0 : run + 1
            if run > maxNewRun { return false }
        }

        // The longest common subsequence, and which words are in it.
        var table = [Int32](repeating: 0, count: (n + 1) * (m + 1))
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i * (m + 1) + j] = same[i * m + j]
                    ? table[(i + 1) * (m + 1) + j + 1] + 1
                    : max(table[(i + 1) * (m + 1) + j], table[i * (m + 1) + j + 1])
            }
        }
        var alignedReply: [Int] = [], alignedSource: [Int] = []
        var i = 0, j = 0
        while i < n, j < m {
            if same[i * m + j], table[i * (m + 1) + j] == table[(i + 1) * (m + 1) + j + 1] + 1 {
                alignedReply.append(i)
                alignedSource.append(j)
                i += 1
                j += 1
            } else if table[(i + 1) * (m + 1) + j] >= table[i * (m + 1) + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        guard let firstReply = alignedReply.first, let lastReply = alignedReply.last,
              let firstSource = alignedSource.first, let lastSource = alignedSource.last else { return false }
        // Most of the reply is the dictation in its own order; the rest
        // may be a clause moved.
        guard alignedReply.count * 2 >= n else { return false }

        // How much of the dictation the reply leaves out at its ends, by
        // the worst reading: the most words that can go from the front
        // with the common sequence as long as it is, and from the back.
        let longest = table[0]
        var uncoveredHead = 0
        for j in 0...m where table[j] == longest { uncoveredHead = j }
        var above = [Int32](repeating: 0, count: m + 1)
        var row = above
        for i in 1...n {
            row[0] = 0
            for j in 1...m {
                row[j] = same[(i - 1) * m + j - 1] ? above[j - 1] + 1 : max(above[j], row[j - 1])
            }
            swap(&above, &row)
        }
        let covered = above.firstIndex(of: longest) ?? m
        guard uncoveredHead <= maxUncoveredHead, m - covered <= maxUncoveredTail(sourceWords: m) else { return false }

        // In front of the first common word and after the last: only what
        // replaces the dictation's own words there.
        let leading = Array(r[..<firstReply]), trailing = Array(r[(lastReply + 1)...])
        guard leading.count <= maxEdgeRun, trailing.count <= maxEdgeRun else { return false }
        // The dictation's own words there, the nearest few.
        let replacedInFront = Array(s[..<firstSource].suffix(4))
        let replacedAtEnd = Array(s[(lastSource + 1)...].prefix(4))
        for word in leading where !word.isNumber {
            guard replacedInFront.contains(where: { similar(word, $0) }) else { return false }
        }
        for word in trailing where !word.isNumber {
            guard replacedAtEnd.contains(where: { similar(word, $0) }) else { return false }
        }
        return true
    }

    /// Most of the dictation's words were in one script — Cyrillic,
    /// Latin, Chinese characters and kana, Hangul — and fewer than half
    /// of the reply's are: a Japanese or Chinese dictation that comes
    /// back in Latin letters was translated (or romanized), as a Russian
    /// one was. With only Cyrillic and Latin in play this is the check
    /// as it was before 29.11, share for share.
    private static func scriptFlipped(from source: [Word], to reply: [Word]) -> Bool {
        let counted: [Script] = [.cyrillic, .latin, .han, .hangul]
        func shares(_ words: [Word]) -> [Script: Double]? {
            var counts: [Script: Int] = [:]
            for word in words where !word.isNumber && counted.contains(word.script) {
                counts[word.script, default: 0] += 1
            }
            let total = counts.values.reduce(0, +)
            guard total > 0 else { return nil }
            return counts.mapValues { Double($0) / Double(total) }
        }
        guard let before = shares(source), let after = shares(reply),
              let majority = before.first(where: { $0.value > 0.5 })?.key else { return false }
        return after[majority, default: 0] < 0.5
    }

    /// The same word for the bag: equal; or, from four letters up, one
    /// edit apart (two from seven up); or sharing a stem of five letters
    /// that is most of the longer one. Three letters and under have to be
    /// equal — «a» and «I» are an edit apart too. A number is only itself.
    private static func near(_ a: Word, _ b: Word) -> Bool {
        if a.folded == b.folded { return true }
        if a.isNumber || b.isNumber { return false }
        // A Chinese character or a kana is only itself here: its `folded`
        // is its UTF-8, and a four-byte character one byte from another
        // is not one edit from it.
        if a.script == .han || b.script == .han { return false }
        let shorter = min(a.folded.count, b.folded.count), longer = max(a.folded.count, b.folded.count)
        guard shorter > 3 else { return false }
        let allowed = shorter <= 6 ? 1 : 2
        if distance(a.folded, b.folded, atMost: allowed) <= allowed { return true }
        var stem = 0
        while stem < shorter, a.folded[stem] == b.folded[stem] { stem += 1 }
        return stem >= 5 && stem * 10 >= longer * 6
    }

    /// Looser, for a word that stands in for another at the text's edge:
    /// no more than half of the longer one differs («theyre» for «their»,
    /// not «yes» for «do»).
    private static func similar(_ a: Word, _ b: Word) -> Bool {
        if a.folded == b.folded { return true }
        if a.isNumber || b.isNumber { return false }
        // A Chinese character or a kana for another: only one that
        // sounds the same (a homophone put right), never a byte or two
        // of the encoding in common.
        if a.script == .han || b.script == .han {
            return a.script == b.script && !a.reading.isEmpty && a.reading == b.reading
        }
        let shorter = min(a.folded.count, b.folded.count), longer = max(a.folded.count, b.folded.count)
        guard shorter >= 2 else { return false }
        let allowed = longer / 2
        return distance(a.folded, b.folded, atMost: allowed) <= allowed
    }

    /// Edit distance, given up on (as `limit + 1`) once it can't be within
    /// `limit`.
    private static func distance(_ a: [UInt8], _ b: [UInt8], atMost limit: Int) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        if abs(a.count - b.count) > limit { return limit + 1 }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var best = i
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                best = min(best, current[j])
            }
            if best > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// The text's words, folded. An apostrophe inside a word goes with it
    /// («don't» and «dont» are one word); digits that follow digits are
    /// one number («7,99», «25 000», «11:30»).
    private static func words(_ text: String, japanese: Bool = false) -> [Word] {
        var out: [Word] = []
        var folds: [String: [UInt8]] = [:]
        var readings: [Character: [UInt8]] = [:]
        var current = ""
        func flush() {
            guard !current.isEmpty else { return }
            defer { current = "" }
            let folded: [UInt8]
            if let cached = folds[current] {
                folded = cached
            } else {
                folded = fold(current)
                folds[current] = folded
            }
            guard !folded.isEmpty else { return }
            let isNumber = folded.allSatisfy { $0 >= 48 && $0 <= 57 }
            if isNumber, let last = out.indices.last, out[last].isNumber {
                out[last].folded += folded
                return
            }
            out.append(Word(folded: folded, script: script(of: current), isNumber: isNumber))
        }
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            if isUnspaced(character) {
                // One character, one word (see `Word`).
                flush()
                let own = Array(String(character).utf8)
                let reading: [UInt8]
                if let cached = readings[character] {
                    reading = cached
                } else {
                    reading = Self.reading(of: character, japanese: japanese)
                    readings[character] = reading
                }
                out.append(Word(folded: own, script: .han, isNumber: false, reading: reading))
            } else if character.isLetter || character.isNumber {
                current.append(character)
            } else if character == "'" || character == "’", !current.isEmpty,
                      index + 1 < characters.count, characters[index + 1].isLetter {
                continue
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    private static func fold(_ word: String) -> [UInt8] {
        // «дж» and «кс» the way English spells them, before the standard
        // transliteration makes them «dž» and «ks»: «джире» is then one
        // letter from “Jira”, not three, and «фикс» is “fix”.
        // Full-width digits and letters («３時», «ＯＫ») as the ASCII ones.
        let narrow = word.unicodeScalars.contains(where: { (0xFF01...0xFF5E).contains($0.value) })
            ? word.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? word
            : word
        let lowered = narrow.lowercased()
            .replacingOccurrences(of: "дж", with: "j")
            .replacingOccurrences(of: "кс", with: "x")
        let latin = lowered.applyingTransform(.toLatin, reverse: false) ?? lowered
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        return plain.lowercased().utf8.filter { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) }
    }

    private static func script(of word: String) -> Script {
        guard let scalar = word.unicodeScalars.first(where: { CharacterSet.letters.contains($0) }) else { return .other }
        switch scalar.value {
        case 0x0400...0x052F: return .cyrillic
        case 0x0041...0x024F, 0xFF21...0xFF5A: return .latin
        case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: return .hangul
        default: return .other
        }
    }

    /// How a Chinese character or a kana sounds, in Latin letters. In a
    /// Japanese text, the Japanese reading (`CFStringTokenizer`, locale
    /// ja: «橋» and «箸» are both “hashi”); otherwise Mandarin pinyin
    /// (`.toLatin`: «会» and «回» are both “hui”). One reading per
    /// character, out of context — «正» is “tadashi” alone, not the “sei”
    /// of «校正» — so a homophone is recognised where the readings agree
    /// and refused (failing safe) where they don't.
    private static func reading(of character: Character, japanese: Bool) -> [UInt8] {
        let text = String(character)
        if japanese {
            let cf = text as CFString
            let tokenizer = CFStringTokenizerCreate(nil, cf, CFRange(location: 0, length: CFStringGetLength(cf)),
                                                    kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale)
            var latin = ""
            while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
                if let piece = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                    latin += piece
                }
            }
            let folded = fold(latin)
            if !folded.isEmpty { return folded }
        }
        return fold(text)
    }

    private static func containsKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3041...0x3096).contains($0.value) || (0x30A1...0x30FA).contains($0.value) }
    }

    /// A character of a script written without spaces between words:
    /// Chinese characters (with the iteration marks 々〆〇), hiragana and
    /// katakana, «ー» among them, full and half width.
    private static func isUnspaced(_ character: Character) -> Bool {
        // Letters only: «・», «゠» and the like are punctuation.
        guard character.isLetter, let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3005...0x3007, 0x3040...0x309F, 0x30A0...0x30FF, 0x31F0...0x31FF,
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9F,
             0x20000...0x3FFFF:
            return true
        default:
            return false
        }
    }

    // MARK: - Length

    /// The length half of the sanity gate on a text a model gave back in
    /// place of a person's own, on its own so it can be tested. Also what
    /// stops a model that reasons in plain prose, with no tag to strip
    /// (typewhisper-mac#1802: 85 characters in, 2,964 of reasoning out;
    /// «Understood.» for 140).
    /// `slack`: what a result may be longer by on top of `maxShare` — 40
    /// for a rewrite, so a very short dictation doesn't trip the bound;
    /// the cleanup of a dictation passes 0, because 40 characters over a
    /// 20-character phrase is room for a whole answer in its place.
    public static func acceptsPolish(of input: String, result: String,
                                     minShare: Double = 0.4, maxShare: Double = 2.5,
                                     slack: Double = 40) -> Bool {
        let inCount = Double(input.count)
        let outCount = Double(result.count)
        return outCount >= inCount * minShare && outCount <= inCount * maxShare + slack
    }
}

// MARK: - The person's terms where they weren't said

nonisolated public extension DictationCleanup {
    /// How alike (`BloomCandidates.soundAlike`) the words a model replaced
    /// must sound to one of the person's terms for the term to stay.
    /// Measured on Egor's dictations: «Вско» → Daisy 0.0, «Си Джей» and
    /// «йоу» → Daisy 0.2, «войско» → Лакки 0.33; «дейзи» → Daisy 0.8,
    /// «обсидяне» → Obsidian 0.75, «один киды» → LinkedIn 0.62.
    static let termSoundFloor = 0.4
    /// The same for an abbreviation the model wrote that isn't a term:
    /// its letters say little, so it must sound much like what it
    /// replaced. «раз на» → ОСНО 0.5; «эс эм эс» → SMS, «вуза» → ВУЗа 1.0.
    static let abbreviationSoundFloor = 0.7

    /// The same for a product's name from the built-in table
    /// (`BrandCorrections`) that the model wrote where the dictation had
    /// none (Egor, 26.12.2026: «вклад фейер», said «в Cloudflare», came
    /// back «в Firebase»).
    static let brandSoundFloor = 0.4

    /// `answer` with each of the person's terms that the model put in
    /// place of words that don't sound like it put back as the dictation
    /// had them (Egor, 13–14.12.2026: «Си Джей», «йоу», «Вско» became
    /// Daisy, «войско» became Лакки, his first two terms). The prompt
    /// asks for this already; this is the check. The two texts are
    /// lined up word by word; only a stretch whose new words bring a
    /// term the replaced words didn't have is looked at.
    ///
    /// `terms`: each term as written, with the ways it is said (the
    /// vocabulary's «from» spellings): the replaced words are compared
    /// with each.
    ///
    /// An abbreviation in capitals the model wrote that the dictation
    /// didn't have is looked at the same way, term or not (14.12: «отдали
    /// в раз на проверку» came back «в ОСНО проверку»). Read as a word and
    /// letter by letter (`BloomCandidates.key`), it has to sound like what
    /// it replaced: «эс эм эс» → SMS and «вуз» → ВУЗ stay.
    ///
    /// A swear word the model softened or left out goes back as it was
    /// said, with the commas the dictation had around it (27.12).
    static func keepingHeardWords(_ answer: String, input: String,
                                  terms: [(written: String, spoken: [String])]) -> String {
        let terms = terms.filter { !$0.written.trimmingCharacters(in: .whitespaces).isEmpty }
        let inputNS = input as NSString
        let inputRanges = heardWordRegex.matches(in: input, range: NSRange(location: 0, length: inputNS.length)).map(\.range)
        let xs = inputRanges.map { inputNS.substring(with: $0) }
        let ns = answer as NSString
        let ranges = heardWordRegex.matches(in: answer, range: NSRange(location: 0, length: ns.length)).map(\.range)
        let ys = ranges.map { ns.substring(with: $0) }
        let hunks = BloomCandidates.diff(xs.map { $0.lowercased() }, ys.map { $0.lowercased() })
        var out = answer
        // From the end, so the ranges before stay where they are.
        for hunk in hunks.reversed() where !hunk.a.isEmpty {
            let old = xs[hunk.a].joined(separator: " ")
            let new = ys[hunk.b].joined(separator: " ")
            // A swear word softened or left out (27.12: «бля» came back
            // «блин» twice, «нихуя» «ни хрена», and nine more were
            // dropped in a week of Egor's dictations). It was said.
            if BloomCandidates.holdsSwearWord(old), !BloomCandidates.holdsSwearWord(new) {
                if hunk.b.isEmpty {
                    out = puttingBack(hunk.a, before: hunk.b.lowerBound, into: out, answerWords: ranges,
                                      input: inputNS, inputWords: inputRanges)
                    continue
                }
                let start = ranges[hunk.b.lowerBound].location
                let end = ranges[hunk.b.upperBound - 1].location + ranges[hunk.b.upperBound - 1].length
                if let r = Range(NSRange(location: start, length: end - start), in: out) {
                    out.replaceSubrange(r, with: old)
                }
                continue
            }
            guard !hunk.b.isEmpty else { continue }
            var brought = terms.filter {
                BloomCandidates.containsWord($0.written, in: new) && !BloomCandidates.containsWord($0.written, in: old)
            }.map { (spellings: [$0.written] + $0.spoken, floor: termSoundFloor) }
            // A product's name from the built-in table that the model
            // brought (26.12: «вклад фейер» came back Firebase, which is
            // in nobody's vocabulary): the same question, by the ways the
            // table says the name is heard.
            let lowered = new.lowercased()
            for entry in BrandCorrections.entries
            where lowered.contains(entry.latin.lowercased())
                && !terms.contains(where: { $0.written.caseInsensitiveCompare(entry.latin) == .orderedSame })
                && BloomCandidates.containsWord(entry.latin, in: new) && !BloomCandidates.containsWord(entry.latin, in: old) {
                brought.append(([entry.latin] + entry.stems + entry.exact, brandSoundFloor))
            }
            for word in ys[hunk.b] where isAbbreviation(word) && !xs.contains(where: { $0.lowercased() == word.lowercased() }) {
                brought.append(([word], abbreviationSoundFloor))
            }
            // «футер» or «бейджи» swapped for a name (15.12: Flutter, Pidgo),
            // «ресерче» for «рецепции» (17.12): whatever it was swapped for,
            // it was what was said.
            let plainSwapped = BloomCandidates.holdsPlainWord(old) && !BloomCandidates.holdsPlainWord(new)
            guard !brought.isEmpty || plainSwapped else { continue }
            let unheard = plainSwapped || brought.contains { term in
                term.spellings.allSatisfy { BloomCandidates.soundAlike(old, $0) < term.floor }
            }
            guard unheard else { continue }
            let start = ranges[hunk.b.lowerBound].location
            let end = ranges[hunk.b.upperBound - 1].location + ranges[hunk.b.upperBound - 1].length
            guard let r = Range(NSRange(location: start, length: end - start), in: out) else { continue }
            out.replaceSubrange(r, with: old)
        }
        return out
    }

    /// The words of `input` the answer left out, put back with the
    /// punctuation the dictation had around them: before the answer's
    /// word `index`, or after its last one. `out` is the answer with
    /// nothing changed before that place.
    private static func puttingBack(_ dropped: Range<Int>, before index: Int, into out: String,
                                    answerWords: [NSRange], input: NSString, inputWords: [NSRange]) -> String {
        var out = out
        let first = inputWords[dropped.lowerBound]
        let last = inputWords[dropped.upperBound - 1]
        if index < answerWords.count, dropped.upperBound < inputWords.count {
            // «блядь, » before the word that followed it.
            let next = inputWords[dropped.upperBound]
            let piece = input.substring(with: NSRange(location: first.location, length: next.location - first.location))
            let word = answerWords[index]
            let now = out as NSString
            guard word.location + word.length <= now.length else { return out }
            var follows = now.substring(with: word)
            // «Блядь, я пошёл» that came back «Я пошёл»: the capital was
            // the model's, for a sentence it had made start there.
            let said = input.substring(with: next)
            if let saidFirst = said.first, saidFirst.isLowercase, let head = follows.first, head.isUppercase,
               head.lowercased() == String(saidFirst) {
                follows = String(saidFirst) + follows.dropFirst()
            }
            // What the answer has between the two words the swear word
            // stood between: a space, a comma, or the stars it was
            // masked with. Then the dictation's own commas come back
            // with the word; any other mark is the model's and stays.
            if index > 0, dropped.lowerBound > 0 {
                let before = answerWords[index - 1].location + answerWords[index - 1].length
                let gap = NSRange(location: before, length: word.location - before)
                let between = now.substring(with: gap).filter { !"*＊•".contains($0) }
                if between.allSatisfy({ $0 == " " || $0 == "," }) {
                    let previous = inputWords[dropped.lowerBound - 1]
                    let from = previous.location + previous.length
                    let whole = input.substring(with: NSRange(location: from, length: next.location - from))
                    return now.replacingCharacters(in: NSRange(location: before, length: word.location + word.length - before),
                                                   with: whole + follows)
                }
            }
            out = now.replacingCharacters(in: word, with: piece + follows)
        } else if index > 0, dropped.lowerBound > 0 {
            // «, нахуй» after the word it followed.
            let previous = inputWords[dropped.lowerBound - 1]
            let from = previous.location + previous.length
            let piece = input.substring(with: NSRange(location: from, length: last.location + last.length - from))
            let end = answerWords[index - 1].location + answerWords[index - 1].length
            let now = out as NSString
            guard end <= now.length else { return out }
            out = now.replacingCharacters(in: NSRange(location: end, length: 0), with: piece)
        }
        return out
    }

    private static let heardWordRegex = try! NSRegularExpression(pattern: "[\\w.-]*\\w")

    /// Two letters or more, all capitals, of one alphabet: «ОСНО», «SMS».
    private static func isAbbreviation(_ word: String) -> Bool {
        let letters = word.filter(\.isLetter)
        guard letters.count >= 2, letters == letters.uppercased(), letters != letters.lowercased() else { return false }
        return letters.unicodeScalars.allSatisfy { ("А"..."я").contains($0) || $0 == "Ё" || ("A"..."Z").contains($0) }
    }
}
