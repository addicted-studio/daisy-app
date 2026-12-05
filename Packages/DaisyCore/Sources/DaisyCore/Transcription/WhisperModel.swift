// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WhisperModel.swift
//  DaisyCore
//
//  05.12: what DaisyCore needs to know about the Whisper model without
//  linking WhisperKit. The engine itself moved to its own target,
//  DaisyWhisper (`WhisperEngine`), so the iPhone, which has run Parakeet
//  only since 03.12, no longer carries WhisperKit. Here stay the model's
//  names and files (`ModelStore` checks and removes them) and the
//  segment post-filter, which is plain text work.
//

import Foundation

public nonisolated enum WhisperModel {
    /// What `daisy_transcription_model` says — the Mac's
    /// `WhisperEngine.defaultModelID`, character for character.
    public static let modelID = "large-v3-v20240930_626MB"
    /// The variant folder in `argmaxinc/whisperkit-coreml`.
    public static let modelRepo = "argmaxinc/whisperkit-coreml"
    public static let variantFolderName = "openai_whisper-large-v3-v20240930_626MB"
    /// The tokenizer repo WhisperKit resolves for a large-v3 variant, and
    /// the relative folder it looks in under the model directory.
    public static let tokenizerRepo = "openai/whisper-large-v3"
    public static let tokenizerRelativePath = "models/openai/whisper-large-v3"
    public static let tokenizerFiles: Set<String> = ["config.json", "tokenizer.json", "tokenizer_config.json"]
    public static let requiredModelItems: Set<String> = [
        "MelSpectrogram.mlmodelc", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc",
    ]

    public struct RawSegment: Sendable, Equatable {
        public var start: TimeInterval
        public var end: TimeInterval
        public var text: String
        /// The language of the window this segment came from — pinned or
        /// detected. Decides the Chinese punctuation fix.
        public var language: String?
        public init(start: TimeInterval, end: TimeInterval, text: String, language: String? = nil) {
            self.start = start
            self.end = end
            self.text = text
            self.language = language
        }
    }

    /// WhisperKit segments → transcript segments. Sorted by start; empty
    /// text, an exact repeat of the previous segment and a line that is
    /// one phrase repeating (`RepetitionLoop.isLoop`) are dropped — the
    /// post-filter rules from the Mac that one pass can judge. Loops
    /// spread over several lines are the caller's, where blocks join.
    /// Chinese lines get full-width punctuation (`ChinesePunctuation`).
    public static func segments(from raw: [RawSegment], origin: Date) -> [TranscriptSegment] {
        var out: [TranscriptSegment] = []
        var previous: String?
        for s in raw.sorted(by: { $0.start < $1.start }) {
            let text = ChinesePunctuation.fullWidth(
                s.text.trimmingCharacters(in: .whitespacesAndNewlines), language: s.language)
            guard !text.isEmpty else { continue }
            if let previous, previous == text { continue }
            // One phrase going round («я знаю, что я знаю…»): the shape
            // silence makes, whatever the words (Mac incident, 23.09).
            if RepetitionLoop.isLoop(text) { continue }
            previous = text
            out.append(TranscriptSegment(
                startedAt: origin.addingTimeInterval(s.start),
                text: text,
                startSec: s.start,
                endSec: max(s.end, s.start)
            ))
        }
        return out
    }
}
