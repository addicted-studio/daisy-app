// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationFillerNu.swift
//  DaisyCore
//
//  The Russian «ну» said to fill a pause, taken out of a dictation
//  (Egor, 27.12.2026: «Ну, давай снизим. Сейчас, короче, эти мне часто,
//  ну, добавляет»). In a week of his dictations the word stood 129 times
//  in 110 of 711 texts, all of them said: the recogniser adds none, and
//  the cleanup by context takes out one in ten.
//
//  A word, not a sound, so it is not part of «Remove “uh” and “um”»: a
//  switch of its own, off unless turned on, and a careful rule. «Ну» goes,
//  with the comma after it, only where the writing itself sets it apart:
//    • a comma follows it,
//    • and it opens a sentence, or stands after a comma or a dash.
//  It stays wherever it is tied to the next word: «ну да», «ну вот», «ну
//  что» (no comma), before и, да, вот, ладно, что, как, так, же, конечно,
//  а, нет, или even across a comma («Ну, как будто всё бесполезно»), in
//  «ну-ка», «да ну», «а ну», inside quotes, alone («Ну.»), and after a
//  word that was cut off («выделя- ну, выде-»).
//
//  On that week: 82 of the 129 go.
//

import Foundation

public nonisolated enum DictationFillerNu {
    /// UserDefaults key of Settings → Dictation → «Remove a stray «ну»».
    /// Off unless turned on.
    public static let defaultsKey = "daisy.dictation.removeFillerNu"

    public static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }

    /// Words «ну» belongs to, comma or not: «ну, и», «ну, как будто».
    private static let tiedTo: Set<String> = [
        "и", "да", "вот", "ладно", "что", "как", "так", "же", "конечно", "а", "нет", "или",
    ]

    /// «ну» as a word of its own (not «ну-ка», not «Нуну»), a comma, and
    /// the word after it on the same line, with what opens a quote or a
    /// bracket before that word.
    private static let regex = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}-])([Нн]у)[ \\t]*,[ \\t]*([«\"“„(]?)([\\p{L}\\p{N}]+(?:-[\\p{L}\\p{N}]+)*)")

    /// «какой-то, ну, небольшой»: the one place where the comma before
    /// «ну» goes too, because the pronoun and the adjective are one
    /// phrase and «какой-то, небольшой» would be a mistake of ours.
    private static let indefinite = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}-])как(?:ой|ая|ое|ие|ого|ому|им|ом|ую|их|ими)-то$", options: [.caseInsensitive])
    private static let adjectiveEndings = [
        "ый", "ий", "ой", "ая", "яя", "ое", "ее", "ые", "ие", "ого", "его", "ому", "ему", "ым", "им", "ом", "ем",
        "ую", "юю", "ей", "ых", "их", "ыми", "ими",
    ]

    /// `text` without the «ну» that only fills a pause. A text with none
    /// comes back exactly as it was.
    public static func withoutNu(_ text: String) -> String {
        guard text.range(of: "ну", options: .caseInsensitive) != nil else { return text }
        // «Ну, ну, давай»: the second one is the first one's next word,
        // so once more over what is left.
        var current = text
        for _ in 0..<4 {
            let next = pass(current)
            if next == current { break }
            current = next
        }
        return current
    }

    private static func pass(_ text: String) -> String {
        let ns = text as NSString
        var out = text
        // From the end, so the ranges before stay where they are.
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let nu = match.range(at: 1)
            let next = ns.substring(with: match.range(at: 3))
            guard !tiedTo.contains(next.lowercased().replacingOccurrences(of: "ё", with: "е")) else { continue }

            // What stands before, on this line, spaces aside.
            let lineStart = ns.lineRange(for: NSRange(location: nu.location, length: 0)).location
            let before = ns.substring(with: NSRange(location: lineStart, length: nu.location - lineStart))
            let lead = before.trimmingCharacters(in: .whitespaces)
            guard !isQuoted(ns.substring(to: nu.location)) else { continue }

            let opensSentence: Bool
            var afterEllipsis = false
            var takesCommaBefore = false
            if lead.isEmpty {
                opensSentence = true
            } else if let last = lead.last, ".!?…".contains(last) {
                opensSentence = true
                afterEllipsis = last == "…" || lead.hasSuffix("..")
            } else if let last = lead.last, ",—–".contains(last) {
                opensSentence = false
                if last == "," {
                    let phrase = String(lead.dropLast()).trimmingCharacters(in: .whitespaces)
                    let whole = NSRange(location: 0, length: (phrase as NSString).length)
                    takesCommaBefore = indefinite.firstMatch(in: phrase, range: whole) != nil && readsAsAdjective(next)
                        && match.range(at: 2).length == 0
                }
            } else if lead.hasSuffix(" -"), before.last?.isWhitespace == true {
                // A hyphen with spaces on both sides is a dash; one that
                // ends a word is a word cut off, and «ну» after it is the
                // person starting again.
                opensSentence = false
            } else {
                continue
            }

            var word = next
            if opensSentence, !afterEllipsis, ns.substring(with: nu).first?.isUppercase == true,
               let first = word.first, first.isLowercase {
                word = first.uppercased() + word.dropFirst()
            }
            var cut = NSRange(location: nu.location, length: match.range.location + match.range.length - nu.location)
            if takesCommaBefore {
                // «какой-то, ну, небольшой» → «какой-то небольшой».
                let comma = ns.range(of: ",", options: .backwards, range: NSRange(location: lineStart, length: nu.location - lineStart))
                if comma.location != NSNotFound {
                    cut = NSRange(location: comma.location, length: cut.location + cut.length - comma.location)
                    word = " " + word
                }
            }
            guard let r = Range(cut, in: out) else { continue }
            out.replaceSubrange(r, with: ns.substring(with: match.range(at: 2)) + word)
        }
        return out
    }

    /// Whether the text so far leaves a quote open: «ну» inside one is
    /// someone's words being told, not a pause.
    private static func isQuoted(_ before: String) -> Bool {
        var guillemets = 0, low = 0, curly = 0, straight = 0
        for ch in before {
            switch ch {
            case "«": guillemets += 1
            case "»": guillemets = max(0, guillemets - 1)
            case "„": low += 1
            // „…“ closes with the mark that opens “…”.
            case "“": if low > 0 { low -= 1 } else { curly += 1 }
            case "”": curly = max(0, curly - 1)
            case "\"": straight += 1
            default: break
            }
        }
        return guillemets > 0 || low > 0 || curly > 0 || straight % 2 == 1
    }

    private static func readsAsAdjective(_ word: String) -> Bool {
        let w = word.lowercased()
        return w.count >= 5 && adjectiveEndings.contains { w.hasSuffix($0) }
    }
}
