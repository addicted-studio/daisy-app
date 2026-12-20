// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudTranscriptCleanup.swift
//  Daisy
//
//  What the cloud recognizer writes down and Whisper leaves out (Egor,
//  19.12.2026, after the measurement on a lecture): hesitations («э-э»,
//  «м-м», "uh"), a word cut off and said again («коне- конечно»), and a
//  short run of words said twice in a row («это же, это же невозможно»).
//  On four ten-minute pieces of a lecture that was 105–162 extra words a
//  piece next to the local Whisper.
//
//  A dictation loses only the hesitations (`withoutFillerSounds`, 20.12),
//  and only while its setting is on.
//
//  Only what carries no meaning goes. A single repeated word stays unless
//  it is a function word («я я думаю»): «да, да», «очень-очень» and
//  «нет, нет, нет» are said on purpose.
//

import Foundation
import NaturalLanguage

nonisolated enum CloudTranscriptCleanup {
    /// Hesitation sounds, whole words only, compared lowercased and with
    /// the hyphens taken out: «э-э-э» is «эээ».
    static let fillers: Set<String> = [
        "э", "ээ", "эээ", "ээээ", "эм", "эмм", "эммм", "мм", "ммм", "мммм", "хм", "хмм", "гм", "а-а", "аа", "ааа",
        // «о-ох» drawn out (Egor 20.12, cloud dictation). A plain «ох» is a word and stays.
        "оох", "ооох",
        "uh", "uhh", "um", "umm", "uhm", "er", "erm", "hm", "hmm", "mm", "mmm", "mhm",
    ]

    /// Of `fillers`, the ones that are a word somewhere else (night tests
    /// 20.12.2026): «um» is "a" in Portuguese and "um zu" in German, «er»
    /// is "he" in German and "there" in Dutch, "mm" is millimetres. They
    /// go only from a line that reads as English; when the language can't
    /// be told the sound stays, which costs less than a lost word. The
    /// longer spellings ("umm", "uhm", "erm", "hmm") are no word in any
    /// of the app's twelve languages and go everywhere.
    static let englishOnlyFillers: Set<String> = ["uh", "um", "er", "hm", "mm"]

    /// Words whose plain doubling is a stumble, never an emphasis.
    static let stumbleWords: Set<String> = [
        "я", "ты", "он", "она", "мы", "вы", "они", "и", "а", "но", "в", "во", "на", "с", "со", "к", "по", "у", "за", "из", "от",
        "что", "это", "как", "не", "то", "же", "бы", "для", "там", "тут", "вот", "ну", "если", "когда", "чтобы", "или",
        "i", "the", "a", "an", "to", "of", "in", "on", "and", "but", "that", "it", "is", "we", "you", "he", "she", "they", "so", "for",
    ]

    private struct Word {
        /// As written, with the punctuation that stands at it.
        var raw: String
        /// Letters and digits only, lowercased, «ё» as «е».
        var key: String
        var endsCutOff: Bool
        var trailing: String
    }

    private static func words(_ text: String) -> [Word] {
        text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map { piece in
            let raw = String(piece)
            let key = raw.lowercased().replacingOccurrences(of: "ё", with: "е").filter { $0.isLetter || $0.isNumber }
            let trailing = String(raw.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed())
            // «коне-», «коне-,»: a word that stops at a hyphen.
            let cut = trailing.hasPrefix("-")
            return Word(raw: raw, key: key, endsCutOff: cut, trailing: trailing)
        }
    }

    private static func isFiller(_ word: Word, english: Bool) -> Bool {
        guard !word.key.isEmpty else { return false }
        // «ER», «UM», «ММ»: an abbreviation, not a sound.
        let written = word.raw.filter(\.isLetter)
        if written.count >= 2, written.allSatisfy(\.isUppercase) { return false }
        if englishOnlyFillers.contains(word.key) { return english }
        // «э-э», «м-м-м», «uh-uh» is not one: «uh-huh» has other letters.
        let letters = Set(word.key)
        if fillers.contains(word.key) { return true }
        // A lone «м» is a metre, a metro station, «м. Київ»: never a sound.
        guard letters.count == 1, word.key.count <= 5 else { return false }
        return letters.first == "э" || (letters.first == "м" && word.key.count >= 2)
    }

    /// Whether the line reads as English, asked only when one of
    /// `englishOnlyFillers` stands in it. Sure or no: a short or mixed
    /// line is not English here. The sounds themselves are left out of
    /// the reading: «Um, okay, let's do it tomorrow» with its «um» reads
    /// as anything but English to the system's recognizer.
    static func readsAsEnglish(_ text: String) -> Bool {
        let rest = words(text).filter { !fillers.contains($0.key) }.map(\.raw).joined(separator: " ")
        var latin = 0, other = 0
        for character in rest where character.isLetter {
            if character.isASCII { latin += 1 } else { other += 1 }
        }
        // Too little to tell, another script, or accents all over.
        guard latin >= 8, other * 10 <= latin else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .german, .dutch, .portuguese, .spanish, .french, .italian, .polish,
                                          .swedish, .danish, .norwegian, .czech, .turkish, .indonesian]
        recognizer.processString(rest)
        return (recognizer.languageHypotheses(withMaximum: 3)[.english] ?? 0) >= 0.7
    }

    private static func mayBeEnglishFiller(_ list: [Word]) -> Bool {
        list.contains { englishOnlyFillers.contains($0.key) }
    }

    private static let sentenceEnd: Set<Character> = [".", "?", "!", "…"]

    /// A hesitation the person quoted is the thing they are talking about
    /// («пишет „э-э“ и „о-ох“»): it stays.
    private static let quoteMarks: Set<Character> = ["«", "»", "\"", "“", "”", "„", "'", "‘", "’"]

    /// A filler that is one here: not quoted, and not a unit after a
    /// number («5 м», "12 mm").
    private static func isHesitation(_ list: [Word], at index: Int, english: Bool) -> Bool {
        let word = list[index]
        guard isFiller(word, english: english), !word.raw.contains(where: quoteMarks.contains) else { return false }
        if index > 0, let last = list[index - 1].key.last, last.isNumber { return false }
        return true
    }

    /// Hesitations out, and with `cutOffWords` the words cut off and said
    /// again. A sentence end that stood at one moves to the word before it.
    private static func withoutHesitations(_ list: [Word], cutOffWords: Bool, english: Bool) -> [Word] {
        var kept: [Word] = []
        var capitalizeNext = false
        for index in list.indices {
            let word = list[index]
            let next = index + 1 < list.count ? list[index + 1] : nil
            let cutOff = cutOffWords && word.endsCutOff && next.map { !$0.key.isEmpty && $0.key.hasPrefix(word.key) } == true
            if isHesitation(list, at: index, english: english) || cutOff {
                let startsSentence = kept.isEmpty || kept.last.map { $0.trailing.contains(where: sentenceEnd.contains) } == true
                if startsSentence, word.raw.first?.isUppercase == true { capitalizeNext = true }
                if let mark = word.trailing.first(where: sentenceEnd.contains), var last = kept.popLast() {
                    if !last.trailing.contains(where: sentenceEnd.contains) {
                        last.raw = String(last.raw.dropLast(last.trailing.count)) + String(mark)
                        last.trailing = String(mark)
                    }
                    kept.append(last)
                }
                continue
            }
            var out = word
            if capitalizeNext, let first = out.raw.first, first.isLetter {
                out.raw = first.uppercased() + out.raw.dropFirst()
                capitalizeNext = false
            }
            kept.append(out)
        }
        return kept
    }

    /// The words back as a line, without what a removed word leaves
    /// behind: a comma at the very start, two marks in a row. Empty when
    /// only hesitations and marks were there.
    private static func line(_ words: [Word], from text: String) -> String {
        var line = words.map(\.raw).joined(separator: " ")
        // What a removed word leaves behind: a comma at the very start,
        // two marks in a row.
        while let first = line.first, first == "," || first == "." || first == " " || first == "-" || first == "—" { line.removeFirst() }
        for (bad, good) in [(" ,", ","), (",,", ","), (",.", "."), (", .", "."), ("  ", " ")] {
            while line.contains(bad) { line = line.replacingOccurrences(of: bad, with: good) }
        }
        // A line that was only hesitations and marks is nothing.
        guard line.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        if let first = line.first, first.isLowercase, text.first(where: { $0.isLetter })?.isUppercase == true {
            line = first.uppercased() + line.dropFirst()
        }
        return line
    }

    /// One line of a transcript without hesitations, cut-off words and
    /// stumbled repeats. Empty when nothing else was said.
    static func clean(_ text: String) -> String {
        var list = words(text)
        guard !list.isEmpty else { return "" }

        // 1. Hesitations and cut-off words.
        list = withoutHesitations(list, cutOffWords: true, english: mayBeEnglishFiller(list) && readsAsEnglish(text))

        // 2. The same two or three words twice in a row, and a function
        // word doubled. The first telling goes, the second keeps its
        // punctuation; a capital the first one had is kept.
        var index = 0
        var result: [Word] = []
        while index < list.count {
            var dropped = 0
            for length in [3, 2, 1] where index + 2 * length <= list.count {
                let first = list[index..<(index + length)]
                let second = list[(index + length)..<(index + 2 * length)]
                guard zip(first, second).allSatisfy({ !$0.key.isEmpty && $0.key == $1.key }) else { continue }
                // Not across a sentence end: «Хорошо. Хорошо, идём» is two answers.
                if first.contains(where: { $0.trailing.contains(where: sentenceEnd.contains) }) { continue }
                if length == 1, !stumbleWords.contains(first.first!.key) { continue }
                dropped = length
                break
            }
            if dropped > 0 {
                let wasCapital = list[index].raw.first?.isUppercase == true
                index += dropped
                if wasCapital, let first = list[index].raw.first, first.isLowercase {
                    list[index].raw = first.uppercased() + list[index].raw.dropFirst()
                }
                continue
            }
            result.append(list[index])
            index += 1
        }

        return line(result, from: text)
    }

    // MARK: Dictation

    /// UserDefaults key of Settings → Dictation → «Remove “uh” and “um”»
    /// (Egor 20.12.2026). On unless turned off: this Mac's engines write
    /// no hesitations, the cloud one does, and a dictation should read the
    /// same from both.
    static let dictationDefaultsKey = "daisy.dictation.removeFillerSounds"

    static func removesDictationFillers(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: dictationDefaultsKey) as? Bool ?? true
    }

    /// A dictation without the hesitation sounds, and nothing else
    /// touched: repeats, cut-off words and filler words («типа», «как
    /// бы») are the person's wording here. Line breaks stay; a text with
    /// no hesitation in it comes back exactly as it was.
    static func withoutFillerSounds(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        var changed = false
        let cleaned = lines.map { one -> String in
            let list = words(one)
            let english = mayBeEnglishFiller(list) && readsAsEnglish(one)
            guard list.indices.contains(where: { isHesitation(list, at: $0, english: english) }) else { return one }
            changed = true
            return line(withoutHesitations(list, cutOffWords: false, english: english), from: one)
        }
        guard changed else { return text }
        // A line that was only a hesitation goes with its break.
        return zip(lines, cleaned).filter { !($0.1.isEmpty && !$0.0.isEmpty) }.map(\.1).joined(separator: "\n")
    }
}
