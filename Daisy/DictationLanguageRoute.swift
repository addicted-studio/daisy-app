// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationLanguageRoute.swift
//  Daisy
//
//  Which language a dictation is in, as far as it can be told BEFORE any
//  engine has heard it — and so whether Parakeet may take it at all.
//
//  29.11: Parakeet TDT v3 knows 25 European languages
//  (`ParakeetEngine.supportedLanguages`). On Japanese or Chinese speech it
//  doesn't fail or come back empty — it returns European-sounding words —
//  so the Whisper fallback, which runs only on an empty text or an error,
//  never took over, and a Japanese dictation pasted nonsense. Running both
//  engines on every dictation would cost Whisper's latency every time;
//  instead the dictation's language is told from what is known at the
//  key-down, and one outside Parakeet's set goes to Whisper (or to Apple's
//  engine, when that is the chosen one and has the language).
//
//  The rule, in order:
//   1. The language pinned for dictation (Settings → Dictation, else the
//      transcription language) decides on its own, either way: the person
//      said which language they speak.
//   2. On Auto, the input source typing right now, when it is Japanese,
//      Chinese or Korean: an input method is the strongest signal there
//      is — the language the person is writing in this moment.
//   3. Then the language of the last dictation an engine other than
//      Parakeet transcribed (`DictationLanguageMemory`), either way: CJK
//      goes past Parakeet, anything else is Parakeet's.
//   4. Only with no last dictation at all, the Mac's first preferred
//      language, when it is CJK.
//   5. Otherwise Parakeet, as before.
//  Only the CJK languages route on Auto: those are the ones known to come
//  out of Parakeet as nonsense where nothing else would notice, and a
//  weaker signal for another language (a Turkish system language) must
//  not make every dictation slower. The last dictation's language is
//  remembered only from Whisper or Apple, which can write any language:
//  Parakeet's text is European by construction and says nothing. It
//  corrects itself, and it outranks the system language so that a person
//  who speaks Russian on a Mac set to Japanese gets Parakeet back after
//  one dictation (review 29.11): the first goes to Whisper, comes back
//  Russian, and the memory says so from then on.
//
//  A weak signal (3, 4) doesn't make the key wait for a download: with no
//  Whisper on disk, Parakeet takes this one and Whisper is fetched in the
//  background (`skipsParakeet(whisperOnDisk:)`).
//

import Carbon
import DaisyCore
import Foundation
import NaturalLanguage

nonisolated enum DictationLanguageRoute {
    /// Where the language came from — said in the log.
    enum Source: String, Sendable {
        case pinned
        case inputSource = "input source"
        case lastDictation = "last dictation"
        case systemLanguage = "system language"
    }

    struct Signals: Equatable, Sendable {
        /// The pinned dictation language, nil on Auto.
        var pinned: String?
        /// The primary language of the input source typing now.
        var inputSource: String?
        /// `DictationLanguageMemory.last`.
        var lastDictation: String?
        /// `Locale.preferredLanguages.first`.
        var systemLanguage: String?
    }

    struct Decision: Equatable, Sendable {
        /// Two-letter code; nil when nothing says.
        var language: String?
        var source: Source?

        /// Parakeet would return nonsense for this language. On Auto only
        /// a CJK language routes: a last dictation Whisper heard in
        /// Turkish says «not Japanese», not «not Parakeet».
        var skipsParakeet: Bool {
            guard let language, !ParakeetEngine.supportedLanguages.contains(language) else { return false }
            return source == .pinned || DictationLanguageRoute.autoRoutedLanguages.contains(language)
        }

        /// The person said so (a pinned language) or is writing in it now
        /// (an input method): worth waiting for Whisper's download.
        var isStrong: Bool { source == .pinned || source == .inputSource }

        /// `skipsParakeet`, unless the signal is weak and Whisper isn't on
        /// disk: then the key's press would wait minutes on a guess.
        func skipsParakeet(whisperOnDisk: Bool) -> Bool {
            skipsParakeet && (isStrong || whisperOnDisk)
        }

        static let unknown = Decision(language: nil, source: nil)
    }

    /// On Auto, the languages a signal routes for (see the rule above).
    /// "yue": a Cantonese input method.
    static let autoRoutedLanguages: Set<String> = ["ja", "zh", "yue", "ko"]

    static func decide(_ signals: Signals) -> Decision {
        if let pinned = signals.pinned.flatMap(code) {
            return Decision(language: pinned, source: .pinned)
        }
        if let input = signals.inputSource.flatMap(code), autoRoutedLanguages.contains(input) {
            return Decision(language: input, source: .inputSource)
        }
        if let last = signals.lastDictation.flatMap(code) {
            return Decision(language: last, source: .lastDictation)
        }
        if let system = signals.systemLanguage.flatMap(code), autoRoutedLanguages.contains(system) {
            return Decision(language: system, source: .systemLanguage)
        }
        return .unknown
    }

    /// "ja-JP", "zh-Hans", "zh_Hant", "auto", "" → "ja", "zh", "zh", nil, nil.
    static func code(_ raw: String) -> String? {
        let code = LanguageDetector.twoLetterCode(raw.trimmingCharacters(in: .whitespaces))
        guard !code.isEmpty, code != "auto" else { return nil }
        return code
    }

    /// The language a dictation's text is in, for the memory: the
    /// detector (16 characters, 0.55 confidence); for a text too short for
    /// it, kana (only Japanese writes it) or Hangul; and for a short text
    /// with no CJK character at all — «ok, send it», «да, отправляй» —
    /// the recognizer's best guess without the gates. That guess may name
    /// the wrong European language, which costs nothing: the route only
    /// asks whether it is CJK. But only for Cyrillic, or two Latin words
    /// or more: Whisper on a Japanese speaker often returns a bare «OK»,
    /// «Zoom», «LGTM», and one such word must not send the next dictation
    /// to Parakeet, which never records, for good (review 29.11). Chinese
    /// characters alone are Japanese or Chinese and say neither.
    static func language(ofText text: String) -> String? {
        if let detected = LanguageDetector.detect(text) { return detected }
        var kana = false, hangul = false, han = false, cyrillic = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3041...0x3096, 0x30A1...0x30FA, 0x31F0...0x31FF, 0xFF66...0xFF9F: kana = true
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: hangul = true
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: han = true
            case 0x0400...0x052F: cyrillic += 1
            default: break
            }
        }
        if kana { return "ja" }
        if hangul { return "ko" }
        guard !han else { return nil }
        let latinWords = text.split(whereSeparator: \.isWhitespace).filter { word in
            word.unicodeScalars.contains { (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value)
                || (0xC0...0x24F).contains($0.value) }
        }.count
        guard cyrillic >= 2 || latinWords >= 2 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        // «und» when it can't even guess: still a text in no CJK script,
        // which is all the route asks.
        let guess = recognizer.dominantLanguage.map(LanguageDetector.twoLetterCode) ?? NLLanguage.undetermined.rawValue
        return autoRoutedLanguages.contains(guess) ? nil : guess
    }
}

extension DictationLanguageRoute {
    /// The signals as they are at this key-down. TIS wants the main thread.
    @MainActor
    static func currentSignals(pinnedLocale: String,
                               memory: DictationLanguageMemory = .standard) -> Signals {
        Signals(
            pinned: pinnedLocale,
            inputSource: currentInputSourceLanguage(),
            lastDictation: memory.last,
            systemLanguage: Locale.preferredLanguages.first
        )
    }

    /// The first language of the input source selected now — the input
    /// METHOD when one is active («ja» for Kotoeri's Hiragana mode,
    /// «zh-Hans» for Pinyin), not the ASCII layout under it.
    @MainActor
    private static func currentInputSourceLanguage() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return nil }
        let languages = Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue() as? [String]
        return languages?.first
    }
}

/// The language of the last dictation Whisper or Apple's engine
/// transcribed (see `DictationLanguageRoute`). One code in the defaults —
/// the person's own language, never their words.
nonisolated struct DictationLanguageMemory: @unchecked Sendable {
    static let key = "daisy.dictation.lastHeardLanguage"
    static var standard: DictationLanguageMemory { DictationLanguageMemory(defaults: .standard) }

    let defaults: UserDefaults

    var last: String? { defaults.string(forKey: Self.key) }

    /// After a dictation: `engine` is what transcribed it ("whisper",
    /// "parakeet"). Parakeet's text is not evidence, nor is Light's, which
    /// writes in the one language it was told; and a
    /// text whose language can't be told leaves the last one standing.
    func record(text: String, engine: String) {
        guard engine != DictationEngine.parakeet.rawValue, engine != DictationEngine.tinyasr.rawValue,
              let language = DictationLanguageRoute.language(ofText: text) else { return }
        if last != language { defaults.set(language, forKey: Self.key) }
    }
}

/// How often a dictation press may start Whisper's download in the
/// background for a weak signal (`DictationLanguageRoute`): after a
/// failure — offline, say — not again for ten minutes, then twenty,
/// forty, an hour at most; reset by a success, or by a dictation that
/// needs Whisper for sure (a pinned language, an active input method),
/// which waits for it in the open. Review 29.11: every press started a
/// new attempt, and nothing said so.
nonisolated struct WhisperFetchBackoff: Equatable, Sendable {
    static let firstDelay: TimeInterval = 10 * 60
    static let maxDelay: TimeInterval = 60 * 60

    private(set) var failures = 0
    private(set) var lastFailureAt: Date?

    var delay: TimeInterval {
        guard failures > 0 else { return 0 }
        return min(Self.maxDelay, Self.firstDelay * pow(2, Double(failures - 1)))
    }

    func allowsAttempt(now: Date = Date()) -> Bool {
        guard let lastFailureAt else { return true }
        return now.timeIntervalSince(lastFailureAt) >= delay
    }

    mutating func recordFailure(at now: Date = Date()) {
        failures += 1
        lastFailureAt = now
    }

    mutating func reset() {
        failures = 0
        lastFailureAt = nil
    }
}

/// Whisper fetched in the background for a dictation Parakeet took on a
/// weak signal. The model is loaded once fetched, as the launch preload
/// does with every Whisper (`ensureLoaded` is the one way in).
@MainActor
final class DictationWhisperFetch {
    static let shared = DictationWhisperFetch()
    private(set) var backoff = WhisperFetchBackoff()
    private var inFlight = false

    /// Starts the fetch unless one is under way or the backoff holds it;
    /// says so once, on the widget, when it starts. False when not started.
    @discardableResult
    func startIfAllowed() -> Bool {
        guard !inFlight, backoff.allowsAttempt() else { return false }
        inFlight = true
        WidgetBubbleCenter.shared.present(
            WidgetBubbleContent(text: String(localized: "Downloading the speech model for Japanese, Chinese and Korean")),
            notificationTitle: "Daisy")
        Task {
            await WhisperEngine.shared.ensureLoaded()
            inFlight = false
            if WhisperEngine.shared.isReady {
                backoff.reset()
            } else {
                backoff.recordFailure()
            }
        }
        return true
    }

    /// A dictation needs Whisper for sure and waits for it itself.
    func reset() { backoff.reset() }
}
