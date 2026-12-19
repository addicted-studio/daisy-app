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
//  Only what carries no meaning goes. A single repeated word stays unless
//  it is a function word («я я думаю»): «да, да», «очень-очень» and
//  «нет, нет, нет» are said on purpose.
//

import Foundation

nonisolated enum CloudTranscriptCleanup {
    /// Hesitation sounds, whole words only, compared lowercased and with
    /// the hyphens taken out: «э-э-э» is «эээ».
    static let fillers: Set<String> = [
        "э", "ээ", "эээ", "ээээ", "эм", "эмм", "эммм", "м", "мм", "ммм", "мммм", "хм", "хмм", "гм", "а-а", "аа", "ааа",
        "uh", "uhh", "um", "umm", "uhm", "er", "erm", "hm", "hmm", "mm", "mmm", "mhm",
    ]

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

    private static func isFiller(_ word: Word) -> Bool {
        guard !word.key.isEmpty else { return false }
        // «э-э», «м-м-м», «uh-uh» is not one: «uh-huh» has other letters.
        let letters = Set(word.key)
        if fillers.contains(word.key) { return true }
        return letters.count == 1 && word.key.count <= 5 && (letters.first == "э" || letters.first == "м")
    }

    private static let sentenceEnd: Set<Character> = [".", "?", "!", "…"]

    /// One line of a transcript without hesitations, cut-off words and
    /// stumbled repeats. Empty when nothing else was said.
    static func clean(_ text: String) -> String {
        var list = words(text)
        guard !list.isEmpty else { return "" }

        // 1. Hesitations and cut-off words. A sentence end that stood at
        // one moves to the word before it.
        var kept: [Word] = []
        var capitalizeNext = false
        for index in list.indices {
            let word = list[index]
            let next = index + 1 < list.count ? list[index + 1] : nil
            let cutOff = word.endsCutOff && next.map { !$0.key.isEmpty && $0.key.hasPrefix(word.key) } == true
            if isFiller(word) || cutOff {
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
        list = kept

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

        var line = result.map(\.raw).joined(separator: " ")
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
}
