// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MeetingVocabulary.swift
//  Daisy
//
//  The user's vocabulary, applied to meetings.
//
//  Dictation has had this since 1.0.5: their own replacement rules
//  ("клод" → "Claude") plus the built-in transliterated-brand table
//  ("фигма" → Figma) run over the text before it is pasted. Meetings
//  got neither, so the same word came out right when dictated and
//  wrong when recorded — the single most reported inconsistency in the
//  vocabulary feature.
//
//  Three layers now cover a meeting, weakest evidence last:
//
//    1. Decoder bias — the vocabulary is fed to Whisper's prompt on the
//       final pass, so it is more likely to hear the term correctly in
//       the first place (`WhisperEngine`, wired from `finalizePostStop`).
//    2. This module — deterministic text replacement over the finished
//       segments. Exact, auditable, and the only route that works for
//       Parakeet, which has no prompt support at all.
//    3. `TranscriptPolisher` — the LLM pass, which catches what neither
//       rule nor bias did.
//
//  30.11.2026: layer 2 also writes Russian abbreviations said aloud the
//  way they are written («Кпп» → КПП, «О ГРН» → ОГРН) — the shared
//  `SpokenAbbreviations` of DaisyCore, the same call dictation makes.
//
//  Layer 2 runs on segment TEXT only, one segment at a time. It cannot
//  merge, split, drop or reorder anything, which is what makes it safe
//  to run unattended over a transcript nobody is going to re-read.
//

import DaisyCore
import Foundation
import os

nonisolated enum MeetingVocabulary {
    private static let log = Logger(subsystem: "app.essazanov.Daisy", category: "MeetingVocabulary")

    /// What one pass changed, for the log and the fixes widget.
    struct Result {
        /// New text keyed by segment id — changed segments only, so the
        /// caller can apply it as a patch.
        let replacements: [UUID: String]
        /// Replacements from the user's own rules.
        let dictionaryFixes: Int
        /// Replacements from the built-in brand table.
        let brandFixes: Int
        /// Abbreviations written as they are written (`SpokenAbbreviations`).
        let abbreviationFixes: Int

        var isEmpty: Bool { replacements.isEmpty }

        static let empty = Result(replacements: [:], dictionaryFixes: 0, brandFixes: 0, abbreviationFixes: 0)
    }

    /// Apply the user's rules and (when enabled) the brand table to
    /// every segment.
    ///
    /// Order matches the dictation path exactly, and for the same
    /// reason: the user's rules go first and win, then the built-in
    /// table fills gaps while skipping any brand the user has their own
    /// rule for. Two paths producing different text for the same
    /// sentence is a bug report waiting to happen. Abbreviations go last
    /// and by the same rule; they are spelling, not a product's name,
    /// and don't wait for the brand switch.
    static func corrections(
        for segments: [TranscriptSegment],
        rules: [DictationReplacement],
        applyBrandTable: Bool
    ) -> Result {
        let triggers = Set(rules.map { $0.from.lowercased() })
        let owned = DictationDictionary.ownedWords(rules)
        var replacements: [UUID: String] = [:]
        var dictionaryFixes = 0
        var brandFixes = 0
        var abbreviationFixes = 0
        // Decided once for the meeting: a short line of Ukrainian or
        // Bulgarian may show no letter that tells it from Russian.
        let russian = SpokenAbbreviations.looksRussian(lines: segments.map(\.text))

        for segment in segments {
            let original = segment.text
            guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

            var text = original
            let applied = DictationDictionary.applyCounting(to: text, rules: rules)
            text = applied.text
            dictionaryFixes += applied.fixes

            if applyBrandTable {
                let brand = BrandCorrections.apply(to: text, userTriggers: triggers)
                text = brand.text
                brandFixes += brand.fixes
            }

            if russian {
                let abbreviations = SpokenAbbreviations.apply(to: text, userOwned: owned)
                text = abbreviations.text
                abbreviationFixes += abbreviations.fixes
            }
            // Addresses said aloud: «GitHub дотком» → GitHub.com.
            let domains = SpokenDomains.apply(to: text)
            text = domains.text
            abbreviationFixes += domains.fixes

            if text != original { replacements[segment.id] = text }
        }

        if !replacements.isEmpty {
            log.info("Meeting vocabulary: \(replacements.count, privacy: .public) segment(s) corrected (rules=\(dictionaryFixes, privacy: .public), brands=\(brandFixes, privacy: .public), abbreviations=\(abbreviationFixes, privacy: .public))")
        }
        return Result(
            replacements: replacements,
            dictionaryFixes: dictionaryFixes,
            brandFixes: brandFixes,
            abbreviationFixes: abbreviationFixes
        )
    }
}
