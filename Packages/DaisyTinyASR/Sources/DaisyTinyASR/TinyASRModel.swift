// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
import CTinyASR
import Foundation

public enum TinyASRError: Error, LocalizedError, Equatable {
    /// The model files wouldn't load; the library's reason.
    case load(String)
    /// The loaded package has no such language.
    case language(String)

    public var errorDescription: String? {
        switch self {
        case .load(let reason): reason
        case .language(let code): "TinyASR: no language \(code) in this model"
        }
    }
}

/// One TinyASR package in memory (a `.tzf` file and Silero VAD), ready to
/// transcribe whole clips. A recognition takes ONE language of the
/// package's; the library never guesses it.
///
/// Calls block the calling thread and are serialized: call from a
/// background task, not the main actor.
public final class TinyASRModel: @unchecked Sendable {
    private let handle: OpaquePointer
    private let lock = NSLock()

    /// The package's own language codes («en», «ru», «zh-Hans»…), in its order.
    public let languages: [String]

    /// `threads`: how many threads a pass may use (1: the caller's only).
    /// The text is the same to the bit for any number.
    public init(model: URL, vad: URL, threads: Int = 1) throws {
        var reason = [CChar](repeating: 0, count: 512)
        guard let handle = tinyasr_load_file(model.path, vad.path, &reason, reason.count) else {
            throw TinyASRError.load(String(cString: reason))
        }
        self.handle = handle
        if threads > 1 { tinyasr_set_threads(handle, UInt32(threads)) }
        self.languages = (0..<tinyasr_lang_count(handle)).compactMap { index in
            tinyasr_lang(handle, index).map { String(cString: $0) }
        }
    }

    deinit { tinyasr_free(handle) }

    /// The library accepts at most this many phrases (`MAX_PHRASES * 2` in
    /// its `context.rs`); the rest of a longer list is not looked at.
    public static let phraseLimit = 64

    /// The whole clip (16 kHz mono, −1…1) as text. `phrases`: exact words
    /// and names to lean toward — the first `phraseLimit` count.
    public func transcribe(_ samples: [Float], language: String,
                           phrases: [String] = [], beam: Int = 4) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        var reason = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(handle, language, UInt32(max(1, beam)), &reason, reason.count) else {
            throw TinyASRError.language(language)
        }
        defer { tinyasr_file_free(file) }
        let list = Self.phraseList(phrases)
        if !list.isEmpty { tinyasr_file_set_phrases(file, list, 0) }
        var words: [TinyASRWord] = []
        func drain() {
            while let json = tinyasr_file_next(file) {
                words += TinyASRWord.decode(Data(bytes: json, count: strlen(json)))
            }
        }
        // Five seconds at a time, as the library's own examples do.
        let step = 16_000 * 5
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let count = min(step, buffer.count - offset)
                tinyasr_file_push(file, base + offset, count)
                offset += count
                drain()
            }
        }
        tinyasr_file_finish(file)
        drain()
        return TinyASRWord.text(words)
    }

    /// One phrase per line, as `tinyasr_file_set_phrases` reads them.
    static func phraseList(_ phrases: [String]) -> String {
        var seen = Set<String>()
        return phrases
            .map { $0.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\0", with: "")
                .trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(phraseLimit)
            .joined(separator: "\n")
    }
}

/// A word as the library returns it.
struct TinyASRWord: Decodable, Equatable {
    var text: String
    /// Written without a space before it (Chinese characters, kana).
    var join: Bool?

    static func decode(_ json: Data) -> [TinyASRWord] {
        (try? JSONDecoder().decode([TinyASRWord].self, from: json)) ?? []
    }

    static func text(_ words: [TinyASRWord]) -> String {
        var text = ""
        for word in words {
            if word.join != true, !text.isEmpty, !text.hasSuffix("\n") { text += " " }
            text += word.text
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
