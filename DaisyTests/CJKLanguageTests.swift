// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CJKLanguageTests.swift
//  DaisyTests
//
//  Japanese and Chinese, 29.11: a dictation in either sent to Parakeet
//  (25 European languages) pasted nonsense; Chinese was never detected
//  ("zh-Hans" isn't "zh"); a Japanese meeting lost every «thank you» said
//  as its own segment to the hallucination list; a vocabulary entry
//  couldn't match inside text without spaces. Invented phrases; scratch
//  defaults only — the person's preferences aren't touched.
//

import enum DaisyCore.LanguageDetector
import Foundation
import Testing
@testable import Daisy

@Suite("Chinese is detected as zh, in either script")
struct ChineseDetectionTests {
    private let simplified = "我们明天下午三点在会议室开会，请大家准时参加，别忘了带上季度报告。"
    private let traditional = "我們明天下午三點在會議室開會，請大家準時參加，別忘了帶上季度報告。"

    @Test("NLLanguageRecognizer's zh-Hans and zh-Hant come out as zh, with the script kept")
    func bothScripts() {
        let hans = LanguageDetector.detectDetailed(simplified)
        let hant = LanguageDetector.detectDetailed(traditional)
        #expect(hans?.code == "zh")
        #expect(hans?.script == "Hans")
        #expect(hant?.code == "zh")
        #expect(hant?.script == "Hant")
        // The other script is not a second language.
        #expect((hans?.runnerUpConfidence ?? 1) < 0.25)
        #expect(LanguageDetector.detect("明日の午後三時に会議室で打ち合わせをしますので、よろしくお願いします。") == "ja")
        #expect(LanguageDetector.detectDetailed("Thanks for jumping on the call, I'll send the numbers by Thursday.")?.script == nil)
    }

    @Test("the summary's language and the transcriber's lock get zh")
    func consumers() {
        #expect(RecordingSession.resolveSummaryLocaleHint(transcript: traditional, transcriptLocale: "auto",
                                                          summaryLanguageOverride: "auto") == "zh")
        #expect(SummaryLabels.for(language: LanguageDetector.detect(simplified)).meeting == "会议")
        #expect(VoiceCorpusClassifier.classify(simplified, pinned: nil, transcriberHint: nil, sticky: nil).language == "zh")
    }
}

@Suite("The hallucination list and the session's language")
struct HallucinationLanguageTests {
    /// A segment heard surely: decoded at the first temperature, high
    /// log-prob, no-speech low.
    private func check(_ text: String, _ language: String?, noSpeech: Double = 0.05,
                       logprob: Double = -0.2, temperature: Double = 0) -> Bool {
        WhisperEngine.isKnownHallucination(text, sessionLanguage: language, noSpeechProb: noSpeech,
                                           avgLogprob: logprob, temperature: temperature)
    }

    @Test("a Japanese thank-you heard surely on a Japanese session is speech")
    func japaneseThankYouKept() {
        for phrase in ["ありがとうございました", "ありがとうございました。", "ありがとうございます。", "バイバイ"] {
            #expect(!check(phrase, "ja"), "\(phrase)")
            #expect(!check(phrase, "ja-JP"), "\(phrase)")
        }
    }

    @Test("on a Japanese session a doubtful thank-you is still a hallucination")
    func japaneseThankYouDoubtful() {
        let phrase = "ありがとうございました。"
        #expect(check(phrase, "ja", noSpeech: 0.5))
        #expect(check(phrase, "ja", logprob: -0.9))
        #expect(check(phrase, "ja", temperature: 0.2))
        // No evidence passed: dropped.
        #expect(WhisperEngine.isKnownHallucination(phrase, sessionLanguage: "ja"))
    }

    @Test("everywhere else a Japanese thank-you is a hallucination, however sure")
    func japaneseThankYouElsewhere() {
        for phrase in ["ありがとうございました", "ありがとうございます。", "バイバイ"] {
            #expect(check(phrase, "en"), "\(phrase)")
            #expect(check(phrase, "ru"), "\(phrase)")
            #expect(check(phrase, nil), "\(phrase)")
        }
    }

    @Test("the live pass and the rescues never keep a stock phrase, however sure")
    func liteAndRescueNeverExempt() {
        #expect(WhisperEngine.mayKeepSpokenPhrases(profile: .full, isRescue: false))
        #expect(WhisperEngine.mayKeepSpokenPhrases(profile: .dictationFinal, isRescue: false))
        #expect(!WhisperEngine.mayKeepSpokenPhrases(profile: .lite, isRescue: false))
        #expect(!WhisperEngine.mayKeepSpokenPhrases(profile: .full, isRescue: true))
        #expect(!WhisperEngine.mayKeepSpokenPhrases(profile: .dictationFinal, isRescue: true))
        #expect(WhisperEngine.isKnownHallucination("ありがとうございました。", sessionLanguage: "ja", noSpeechProb: 0,
                                                   avgLogprob: -0.1, temperature: 0, mayKeepSpokenPhrases: false))
    }

    @Test("English and Russian stock phrases are dropped in their own sessions as before")
    func otherLanguages() {
        for (phrase, language) in [("Thank you.", "en"), ("Thank you!", "en"), ("Bye.", "en"),
                                   ("Спасибо за внимание.", "ru"), ("Thank you.", "ru")] {
            #expect(check(phrase, language), "\(phrase) on \(language)")
            #expect(WhisperEngine.isKnownHallucination(phrase, sessionLanguage: language), "\(phrase)")
        }
        #expect(!check("Thank you, see you on Monday.", "en"))
    }

    @Test("channel boilerplate goes in every language, its own included")
    func boilerplate() {
        for phrase in ["ご視聴ありがとうございました", "チョコレートを作る", "次回もお楽しみに。"] {
            #expect(WhisperEngine.isKnownHallucination(phrase, sessionLanguage: "ja"), "\(phrase)")
        }
        #expect(WhisperEngine.isKnownHallucination("Thanks for watching!", sessionLanguage: "en"))
        #expect(WhisperEngine.isKnownHallucination("Субтитры делал DimaTorzok", sessionLanguage: "ru"))
        #expect(WhisperEngine.isKnownHallucination("[Music]", sessionLanguage: "zh"))
        #expect(!WhisperEngine.isKnownHallucination("明日の会議は三時からです。", sessionLanguage: nil))
        // A phrase is in one list or the other, never both.
        #expect(WhisperEngine.japaneseSpokenPhrases.isDisjoint(with: WhisperEngine.hallucinationBlocklist))
        #expect(check("フレッシュ", "ja"))
    }
}

@Suite("Which dictations Parakeet may take")
struct DictationLanguageRouteTests {
    typealias Route = DictationLanguageRoute

    @Test("the model card's 25 languages, and no Asian one among them")
    func parakeetLanguages() {
        #expect(ParakeetEngine.supportedLanguages.count == 25)
        for code in ["en", "ru", "uk", "pl", "es", "fr", "de", "it", "pt"] {
            #expect(ParakeetEngine.supportedLanguages.contains(code), "\(code)")
        }
        for code in ["ja", "zh", "ko"] {
            #expect(!ParakeetEngine.supportedLanguages.contains(code), "\(code)")
        }
        // Every language the transcription picker offers is either
        // Parakeet's or goes past it.
        for (id, _) in Transcriber.availableLocales where id != "auto" {
            let decision = Route.decide(.init(pinned: id))
            #expect(decision.skipsParakeet == ["ja", "zh", "ko"].contains(id), "\(id)")
        }
    }

    @Test("a pinned language decides on its own, either way")
    func pinned() {
        #expect(Route.decide(.init(pinned: "ja")) == .init(language: "ja", source: .pinned))
        #expect(Route.decide(.init(pinned: "zh-Hans")).language == "zh")
        // Pinned English: a Japanese input method doesn't override it.
        let english = Route.decide(.init(pinned: "en", inputSource: "ja", lastDictation: "ja", systemLanguage: "ja-JP"))
        #expect(english == .init(language: "en", source: .pinned))
        #expect(!english.skipsParakeet)
    }

    @Test("on Auto, an input method, the last dictation or the system naming Japanese or Chinese skips Parakeet")
    func autoSignals() {
        #expect(Route.decide(.init(pinned: "auto", inputSource: "ja")) == .init(language: "ja", source: .inputSource))
        #expect(Route.decide(.init(pinned: "", inputSource: "zh-Hans")) == .init(language: "zh", source: .inputSource))
        #expect(Route.decide(.init(pinned: "auto", inputSource: "en", lastDictation: "zh")) == .init(language: "zh", source: .lastDictation))
        #expect(Route.decide(.init(pinned: "auto", inputSource: "ru", systemLanguage: "ja-JP")) == .init(language: "ja", source: .systemLanguage))
        #expect(Route.decide(.init(pinned: "auto", inputSource: "ko")).skipsParakeet)
        // The strongest signal speaks first.
        #expect(Route.decide(.init(pinned: "auto", inputSource: "zh-Hant", lastDictation: "ja")).source == .inputSource)
    }

    @Test("with no signal for an Asian language, Parakeet stays")
    func noSignal() {
        #expect(!Route.decide(.init(pinned: "auto", inputSource: "ru", lastDictation: "en", systemLanguage: "en-US")).skipsParakeet)
        #expect(Route.decide(.init(pinned: "auto", inputSource: "ru", systemLanguage: "en-US")) == .unknown)
        #expect(!Route.decide(.init()).skipsParakeet)
        // A system language Parakeet lacks that isn't CJK is too weak a
        // signal to make every dictation slower.
        #expect(!Route.decide(.init(pinned: "auto", inputSource: "tr", systemLanguage: "tr-TR")).skipsParakeet)
    }

    @Test("the last dictation outranks the system language, either way (review 29.11)")
    func lastDictationOutranksSystem() {
        // A Russian speaker on a Mac set to Japanese gets Parakeet back.
        let back = Route.decide(.init(pinned: "auto", lastDictation: "en", systemLanguage: "ja-JP"))
        #expect(back.source == .lastDictation)
        #expect(!back.skipsParakeet)
        #expect(!Route.decide(.init(pinned: "auto", lastDictation: "ru", systemLanguage: "zh-Hans-CN")).skipsParakeet)
        // Only with no last dictation does the system language count.
        #expect(Route.decide(.init(pinned: "auto", systemLanguage: "ja-JP")).skipsParakeet)
        // A last dictation outside Parakeet's set but not CJK doesn't route.
        #expect(!Route.decide(.init(pinned: "auto", lastDictation: "tr")).skipsParakeet)
        // An active CJK input method still wins over an English last dictation.
        #expect(Route.decide(.init(pinned: "auto", inputSource: "ja", lastDictation: "en")).skipsParakeet)
    }

    @Test("a weak signal doesn't wait for Whisper's download; a strong one does")
    func weakSignalsDontDownload() {
        let pinned = Route.decide(.init(pinned: "ja"))
        let input = Route.decide(.init(pinned: "auto", inputSource: "zh-Hans"))
        let last = Route.decide(.init(pinned: "auto", lastDictation: "ja"))
        let system = Route.decide(.init(pinned: "auto", systemLanguage: "ja-JP"))
        for strong in [pinned, input] {
            #expect(strong.skipsParakeet(whisperOnDisk: false))
            #expect(strong.skipsParakeet(whisperOnDisk: true))
        }
        for weak in [last, system] {
            #expect(!weak.skipsParakeet(whisperOnDisk: false))
            #expect(weak.skipsParakeet(whisperOnDisk: true))
        }
    }

    @Test("a failed background download waits ten minutes, then doubles up to an hour")
    func fetchBackoff() {
        var backoff = WhisperFetchBackoff()
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        #expect(backoff.allowsAttempt(now: t0))
        backoff.recordFailure(at: t0)
        #expect(!backoff.allowsAttempt(now: t0.addingTimeInterval(9 * 60)))
        #expect(backoff.allowsAttempt(now: t0.addingTimeInterval(10 * 60)))
        backoff.recordFailure(at: t0)
        #expect(backoff.delay == 20 * 60)
        backoff.recordFailure(at: t0)
        backoff.recordFailure(at: t0)
        #expect(backoff.delay == 60 * 60)
        backoff.recordFailure(at: t0)
        #expect(backoff.delay == 60 * 60)
        backoff.reset()
        #expect(backoff.allowsAttempt(now: t0))
    }

    @Test("the gate waits for Whisper for such a dictation, except where Whisper can't run")
    func gate() {
        let ready = DictationModelGate.Parakeet(isReady: true, isDownloading: false, hasCompleteModel: true, failedRecently: false)
        #expect(DictationModelGate.plan(engine: .parakeet, parakeet: ready, appleSpeechReady: false,
                                        languageSkipsParakeet: true) == .whisper)
        #expect(DictationModelGate.plan(engine: .parakeet, parakeet: ready, appleSpeechReady: false,
                                        languageSkipsParakeet: false) == .none)
        #expect(DictationModelGate.plan(engine: .parakeet, parakeet: ready, appleSpeechReady: false,
                                        whisperRunsHere: false, languageSkipsParakeet: true) == .none)
        // Other engines aren't Parakeet's to route.
        #expect(DictationModelGate.plan(engine: .appleSpeech, parakeet: ready, appleSpeechReady: true,
                                        languageSkipsParakeet: true) == .none)
    }

    @Test("the last dictation's language is remembered from Whisper and Apple, never from Parakeet")
    func memory() {
        let scratch = ScratchDefaults("DictationLanguageMemory")
        let memory = DictationLanguageMemory(defaults: scratch.make())
        #expect(memory.last == nil)
        memory.record(text: "明日の会議の資料を校正してください。", engine: "whisper")
        #expect(memory.last == "ja")
        // Parakeet's text is European by construction: not evidence.
        memory.record(text: "Please send the slides to everyone before the call tomorrow.", engine: "parakeet")
        #expect(memory.last == "ja")
        // Too short to tell: the last one stands.
        memory.record(text: "会議", engine: "whisper")
        #expect(memory.last == "ja")
        // A single Latin word — «OK», «Figma», «LGTM» from a Japanese
        // speaker — leaves it.
        for word in ["OK", "Figma", "LGTM", "Zoom."] {
            memory.record(text: word, engine: "whisper")
            #expect(memory.last == "ja", "\(word)")
        }
        // Two Latin words or more, or Cyrillic, put Parakeet back: no CJK
        // character, so whatever European language it is.
        memory.record(text: "Ok let's go", engine: "whisper")
        #expect(memory.last.map { !Route.autoRoutedLanguages.contains($0) } == true)
        memory.record(text: "はい", engine: "whisper")
        #expect(memory.last == "ja")
        memory.record(text: "ok, send it", engine: "whisper")
        #expect(memory.last.map { !Route.autoRoutedLanguages.contains($0) } == true)
        memory.record(text: "はい", engine: "whisper")
        #expect(memory.last == "ja")
        memory.record(text: "да, отправляй", engine: "whisper")
        #expect(memory.last.map { !Route.autoRoutedLanguages.contains($0) } == true)
        // Nothing to tell: a single letter, digits.
        let before = memory.last
        memory.record(text: "5", engine: "whisper")
        #expect(memory.last == before)
        // An English dictation Whisper heard puts Parakeet back.
        memory.record(text: "Please send the slides to everyone before the call tomorrow.", engine: "whisper")
        #expect(memory.last == "en")
        memory.record(text: "我们明天下午三点在会议室开会，请大家准时参加。", engine: "apple_speech")
        #expect(memory.last == "zh")
        // Short Japanese is told by its kana.
        #expect(Route.language(ofText: "はい、了解です") == "ja")
        #expect(Route.language(ofText: "好的") == nil)
    }
}

@Suite("Vocabulary entries inside text without spaces")
struct DictionaryCJKBoundaryTests {
    private func replace(_ text: String, _ from: String, _ to: String, caseSensitive: Bool = false) -> String {
        DictationDictionary.replace(in: text, from: from, with: to, caseSensitive: caseSensitive)
    }

    @Test("a Chinese or Japanese entry matches inside a sentence")
    func cjkEntries() {
        #expect(replace("我们明天在会义室开会", "会义室", "会议室") == "我们明天在会议室开会")
        #expect(replace("明日はふぃぐまで作ります", "ふぃぐま", "Figma") == "明日はFigmaで作ります")
        #expect(replace("资料用ジラで管理", "ジラ", "Jira") == "资料用Jiraで管理")
    }

    @Test("a katakana entry ends where katakana does")
    func katakanaEdges() {
        #expect(replace("ゴジラの映画", "ジラ", "Jira") == "ゴジラの映画")
        #expect(replace("ジラーフ", "ジラ", "Jira") == "ジラーフ")
        #expect(replace("ジラとスラック", "ジラ", "Jira") == "Jiraとスラック")
        // «・» separates two katakana words.
        #expect(replace("スラック・ジラ", "ジラ", "Jira") == "スラック・Jira")
    }

    @Test("a one-character Chinese or kana entry is kept but not applied")
    func singleCharacterEntries() {
        let rules = [DictationReplacement(from: "回", to: "会"), DictationReplacement(from: "会义室", to: "会议室")]
        #expect(DictationDictionary.applyCounting(to: "我回家后去会义室", rules: rules).text == "我回家后去会议室")
        // A one-letter Latin entry still applies as a whole word.
        let latin = [DictationReplacement(from: "x", to: "X")]
        #expect(DictationDictionary.applyCounting(to: "press x now", rules: latin).text == "press X now")
    }

    @Test("a Latin entry matches beside Chinese characters, and stays whole-word among Latin ones")
    func latinEntries() {
        #expect(replace("我用figma做设计", "figma", "Figma") == "我用Figma做设计")
        #expect(replace("refigma and figmas", "figma", "Figma") == "refigma and figmas")
        #expect(replace("open figma's file", "figma", "Figma") == "open Figma's file")
        #expect(replace("в фигме и фигма", "фигма", "Figma") == "в фигме и Figma")
        // Symbol-edged entries behave as before.
        #expect(replace("use c++ here", "c++", "C++") == "use C++ here")
    }
}
