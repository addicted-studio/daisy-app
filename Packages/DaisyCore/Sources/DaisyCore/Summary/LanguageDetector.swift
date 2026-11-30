// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LanguageDetector.swift
//  DaisyCore
//
//  The dominant language of a text, for the summary, the recap, the
//  transcript's `detected_locale` and the voice corpus — the phone's and
//  the Mac's one implementation since 30.11 (the Mac's own copy, where
//  this began in 1.0.7.72, is gone). backlog 6 F-1:
//  the language comes from the TEXT, through `NLLanguageRecognizer`, not
//  from Whisper's per-window token, which said `en` for a plainly Russian
//  recording on the first on-device run (2026-09-20 11:24).
//
//  30.11: how the text is read. One recognizer over the first 1500
//  characters judged a meeting by its opening: a Russian meeting in a
//  conference hall that began with five English lines (people nearby,
//  Whisper's first window) and was then Russian with a dozen «Okay»
//  lines — 95% Cyrillic — read as `bg 0.65, kk 0.19, ru 0.10`. `bg` is
//  not a summary language, `detect` gave nil, the phone fell back to
//  Whisper's first-window `en`, and the summary came out in English.
//  Now the text is read in slices spread over the whole of it, each
//  slice votes, and the language with most of the vote wins.
//
//  Each slice is read with the recognizer held to the summary's
//  languages plus a set of other languages it tells apart reliably, so
//  a Dutch or Turkish meeting still votes for its own language and comes
//  back nil, not as the nearest summary language. The Cyrillic
//  look-alikes (Bulgarian, Kazakh, Macedonian, Serbian, Belarusian…) are
//  left out of that set — they are what it took Russian for — and are
//  heard only on letters Russian doesn't have (`cyrillicLookAlike`):
//  otherwise a Kazakh meeting on Auto would lock Whisper to Russian.
//
//  Still conservative: a non-trivial sample, a winner with most of the
//  vote and a real confidence of its own; below that nil, and the model
//  decides.
//

import Foundation
import NaturalLanguage

public nonisolated enum LanguageDetector {
    /// ISO 639-1 code (`ru`, `en`, …) for the dominant language in
    /// `text`, or nil if the input is too short, no language has most of
    /// it, or the language isn't one the summary prompt knows. Cheap on a
    /// whole transcript: at most `maxSlices` slices of `sliceLength`.
    public static func detect(_ text: String) -> String? {
        detectDetailed(text)?.code
    }

    /// What `detect` found, plus how close the next language came.
    public struct Verdict: Sendable, Equatable {
        public let code: String
        /// The winner's confidence: for a text of one slice the
        /// recognizer's own, for a longer one its share of the vote.
        public let confidence: Double
        /// The same for the best other language, 0 when there was none.
        /// A strong runner-up is the cheapest code-switching signal there
        /// is (the Mac's `VoiceCorpusBucket.codeSwitchSamples`).
        public let runnerUpConfidence: Double
        /// The script, where the language has more than one and `code`
        /// can't say which: "Hans" or "Hant" for Chinese, nil otherwise.
        public var script: String?

        public init(code: String, confidence: Double, runnerUpConfidence: Double, script: String? = nil) {
            self.code = code
            self.confidence = confidence
            self.runnerUpConfidence = runnerUpConfidence
            self.script = script
        }
    }

    /// `detect` with the runner-up and the script.
    public static func detectDetailed(_ text: String) -> Verdict? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Below ~16 chars the recognizer guesses from a couple of glyphs.
        guard trimmed.count >= 16 else { return nil }

        let slices = slices(of: trimmed)
        var votes: [String: Double] = [:]
        var confidenceSum: [String: Double] = [:]
        var sliceCount: [String: Int] = [:]
        var scriptVotes: [String: Double] = [:]
        var single: [(code: String, confidence: Double)] = []
        // Each slice's best other language, for the code-switching signal
        // inside slices that the vote alone can't see (Russian with
        // English terms all through it votes Russian in every slice).
        var inSliceRunnerUp = 0.0
        for slice in slices {
            let recognizer = NLLanguageRecognizer()
            recognizer.languageConstraints = candidates
            recognizer.processString(slice)
            let ranked = recognizer.languageHypotheses(withMaximum: 4).sorted { $0.value > $1.value }
            guard let first = ranked.first else { continue }
            var top = (key: first.key, value: first.value)
            if ["ru", "uk"].contains(twoLetterCode(top.key)), let lookAlike = cyrillicLookAlike(slice) {
                top = lookAlike
            }
            let code = twoLetterCode(top.key)
            votes[code, default: 0] += top.value
            confidenceSum[code, default: 0] += top.value
            sliceCount[code, default: 0] += 1
            if let script = script(of: top.key) { scriptVotes[script, default: 0] += top.value }
            // Simplified and traditional Chinese are two hypotheses for
            // one language; the other script is no runner-up.
            var seen: Set<String> = []
            let byCode: [(code: String, confidence: Double)] = ranked.compactMap { hypothesis in
                let code = twoLetterCode(hypothesis.key)
                return seen.insert(code).inserted ? (code, hypothesis.value) : nil
            }
            inSliceRunnerUp += byCode.first { $0.code != code }?.confidence ?? 0
            if slices.count == 1 { single = byCode }
        }

        let total = votes.values.reduce(0, +)
        guard total > 0,
              let winner = votes.max(by: { $0.value < $1.value }),
              let count = sliceCount[winner.key], count > 0 else { return nil }
        // Below 0.55 the recognizer — or the vote — is a coin toss between
        // two languages, and "no hint" beats "wrong hint". Both gates: a
        // slice's own confidence, so one short text keeps the old bar, and
        // the share of the vote, so an even mix of two languages is nil.
        let meanConfidence = (confidenceSum[winner.key] ?? 0) / Double(count)
        let share = winner.value / total
        guard meanConfidence >= 0.55, share >= 0.55 else { return nil }
        guard supportedSummaryCodes.contains(winner.key) else { return nil }

        let confidence: Double
        let runnerUp: Double
        if slices.count == 1 {
            confidence = single.first?.confidence ?? meanConfidence
            runnerUp = single.dropFirst().first?.confidence ?? 0
        } else {
            confidence = share
            let otherShare = votes.filter { $0.key != winner.key }.values.max().map { $0 / total } ?? 0
            runnerUp = max(otherShare, inSliceRunnerUp / Double(slices.count))
        }
        let script = winner.key == "zh" ? scriptVotes.max(by: { $0.value < $1.value })?.key : nil
        return Verdict(code: winner.key, confidence: confidence, runnerUpConfidence: runnerUp, script: script)
    }

    /// "zh-Hans", "zh-Hant", "ja-JP" → "zh", "zh", "ja". The recognizer
    /// names Chinese by its script (`simplifiedChinese` is "zh-Hans",
    /// `traditionalChinese` "zh-Hant"), and every caller takes the
    /// two-letter code: until 29.11 Chinese was never detected at all.
    public static func twoLetterCode(_ raw: String) -> String {
        String(raw.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "").lowercased()
    }

    public static func twoLetterCode(_ language: NLLanguage) -> String {
        twoLetterCode(language.rawValue)
    }

    // MARK: - Slices

    /// About 400 characters: enough for the recognizer to be sure of a
    /// language, short enough that a few English lines at the start are
    /// a slice or two out of many.
    static let sliceLength = 400
    /// A long transcript is sampled, not read whole: 40 slices are 16 000
    /// characters at most, spread evenly from the first to the last.
    static let maxSlices = 40

    static func slices(of text: String) -> [String] {
        let characters = Array(text)
        guard characters.count > sliceLength else { return [text] }
        let count = min(maxSlices, Int((Double(characters.count) / Double(sliceLength)).rounded(.up)))
        let lastStart = characters.count - sliceLength
        return (0..<count).map { i in
            let start = count == 1 ? 0 : lastStart * i / (count - 1)
            return String(characters[start..<(start + sliceLength)])
        }
    }

    /// A slice the constrained reading calls Russian or Ukrainian, read
    /// again freely: a Cyrillic look-alike counts only on letters Russian
    /// doesn't have — Serbian and Macedonian ј љ њ ђ ћ џ ѓ ќ ѕ,
    /// Belarusian ў, the Turkic and Tajik ә ғ қ ң ө ұ ү һ… — or, for
    /// Bulgarian, which has no letters of its own, on the absence of the
    /// Russian ы э ё and the Ukrainian і ї є ґ (a Russian slice of 400
    /// characters without a single ы is rare; one the recognizer took for
    /// Bulgarian was the 30.11 meeting).
    private static func cyrillicLookAlike(_ slice: String) -> (key: NLLanguage, value: Double)? {
        let letters = Set(slice.lowercased())
        let foreignLetters = !letters.isDisjoint(with: nonRussianCyrillic)
        // The usual case, decided by letters alone without a second
        // reading: ы or і and nothing Russian lacks.
        guard foreignLetters || letters.isDisjoint(with: russianOrUkrainianOnly) else { return nil }
        let free = NLLanguageRecognizer()
        free.processString(slice)
        guard let top = free.languageHypotheses(withMaximum: 1).first,
              lookAlikes.contains(twoLetterCode(top.key)) else { return nil }
        if foreignLetters { return (top.key, top.value) }
        if twoLetterCode(top.key) == "bg", letters.isDisjoint(with: russianOrUkrainianOnly) {
            return (top.key, top.value)
        }
        return nil
    }

    private static let lookAlikes: Set<String> = ["bg", "mk", "sr", "be", "kk", "ky", "mn", "tg", "uz", "tt", "ba"]
    private static let nonRussianCyrillic = Set("јљњђћџѓќѕўәғқңөұүһҳҷӣӯҡҙҫҥӊ")
    private static let russianOrUkrainianOnly = Set("ыэёіїєґ")

    private static func script(of language: NLLanguage) -> String? {
        switch language {
        case .simplifiedChinese: "Hans"
        case .traditionalChinese: "Hant"
        default: nil
        }
    }

    // MARK: - Languages

    /// Mirrors the explicit branches in
    /// `SummaryPrompt.meetingSystemInstructions(localeHint:)`.
    private static let supportedSummaryCodes: Set<String> = [
        "en", "ru", "uk", "pl", "es", "fr", "de", "it", "pt", "ja", "ko", "zh",
    ]

    /// What a slice may be read as: the summary's languages, and others
    /// the recognizer tells apart from them, so a meeting in one of those
    /// is not forced into the nearest summary language. Not the Cyrillic
    /// look-alikes (see the header).
    private static let candidates: [NLLanguage] = [
        .english, .russian, .ukrainian, .polish, .spanish, .french, .german, .italian, .portuguese,
        .japanese, .korean, .simplifiedChinese, .traditionalChinese,
        .dutch, .swedish, .danish, .norwegian, .finnish, .turkish, .czech, .slovak, .hungarian,
        .romanian, .greek, .arabic, .hebrew, .persian, .hindi, .thai, .vietnamese, .indonesian, .catalan,
    ]
}
