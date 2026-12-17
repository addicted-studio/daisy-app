// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SilentHoldHallucination.swift
//  DaisyCore
//
//  A word Parakeet makes up for a hold with nothing said in it (Egor,
//  17.12.2026: «случайно нажал, задержал на секунду или две, ничего не
//  сказал — она выдумывает „я“, „ох“»). In a week of his dictations:
//  «Yeah.» five times, «Yeah, yeah.», «But», «Just», each a hold of 0.8–
//  2.8 s, alone. Silero let them through: the dictation trim hears speech
//  at a low threshold on purpose (a quiet first word must not be cut), so
//  a breath or a bump counts, and Parakeet writes a word for it.
//
//  Such a text is dropped, so nothing is pasted, when all of these hold:
//    • the hold is short (`maxHoldSec`);
//    • the whole text is one of the words Parakeet makes up for silence
//      (`words`) — «да», «ок», «нет», «yes» are not among them, nor is
//      any word that is a dictation by itself;
//    • and the audio doesn't say it was spoken: a word said aloud is loud
//      (`voicedDB`) and Parakeet is sure of it (`sureConfidence`). Either
//      one missing is enough to drop it.
//

import Foundation

public nonisolated enum SilentHoldHallucination {
    /// Longest hold looked at, in seconds.
    public static let maxHoldSec = 2.5
    /// A spoken word lifts the hold's `peakLevelDB` (RMS of its third-
    /// loudest 100 ms window) above this; room tone sits near -60 dBFS.
    public static let voicedDB = -35.0
    /// Parakeet's own confidence for a word it really heard.
    public static let sureConfidence = 0.8

    /// Parakeet's words for silence, lowercase, without punctuation; a
    /// word repeated («Yeah, yeah.») is the same word.
    static let words: Set<String> = [
        "yeah", "but", "just", "so", "oh", "uh", "um", "hmm", "mm", "mhm", "ah", "you", "the", "and",
        "thank you", "я", "ох", "ах", "эх", "э", "эм", "мм", "хм",
    ]

    /// Whether `text` is only a word Parakeet makes up for silence.
    public static func isSilenceWord(_ text: String) -> Bool {
        var parts: [String] = []
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        where parts.last != word {
            parts.append(word)
        }
        guard !parts.isEmpty, parts.count <= 2 else { return false }
        return words.contains(parts.joined(separator: " "))
    }

    /// Whether to paste nothing for `text`, heard in a hold of `holdSec`
    /// seconds whose `peakLevelDB` and Parakeet `confidence` are given.
    public static func drops(text: String, holdSec: Double, peakLevelDB: Double, confidence: Double?) -> Bool {
        guard holdSec <= maxHoldSec, isSilenceWord(text) else { return false }
        let spoken = peakLevelDB > voicedDB && (confidence ?? 0) >= sureConfidence
        return !spoken
    }
}
