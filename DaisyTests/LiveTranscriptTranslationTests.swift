// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LiveTranscriptTranslationTests.swift
//  DaisyTests
//
//  The live translation of the meeting transcript (Egor 29.11, the
//  iPhone's F-4): the queue translates each finished line once, in order;
//  a revised line again; nothing after Off or the meeting's end; nothing
//  while the language is unknown or already the target; the download and
//  failure paths; the iPhone's language list. Apple's translation never
//  runs here — a stand-in takes its place.
//

import Foundation
import Observation
import Testing
@testable import Daisy

/// A stand-in for Apple's translation: «T(text)», with a switchable state.
actor LiveTranslationTestTranslator: LiveTranscriptTranslating {
    private(set) var status: OnDeviceTranslationAvailability = .installed
    private(set) var calls: [[String]] = []
    private(set) var pairs: [LiveTranslationPair] = []
    private(set) var cancelled = 0
    private var failNext = false
    private var hold = false

    func set(status: OnDeviceTranslationAvailability) { self.status = status }
    func failNextBatch() { failNext = true }
    /// The next batches wait until released or cancelled.
    func holdBatches() { hold = true }
    func release() { hold = false }
    nonisolated func reset() {}

    func availability(from source: Locale.Language, to target: Locale.Language) async -> OnDeviceTranslationAvailability {
        status
    }

    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        calls.append(texts)
        pairs.append(LiveTranslationPair(source: source, target: target))
        while hold {
            do {
                try await Task.sleep(for: .milliseconds(5))
            } catch {
                cancelled += 1
                throw error
            }
        }
        if failNext {
            failNext = false
            throw URLError(.unknown)
        }
        return texts.map { "T(\($0))" }
    }
}

/// A stand-in for the recording session.
@MainActor
@Observable
final class LiveTranslationTestFeed: LiveTranslationFeed {
    var isLive = true
    var meeting: Date? = Date(timeIntervalSince1970: 1_000)
    var segments: [TranscriptSegment] = []
    var languages: [SegmentSource: String] = [:]

    var liveTranslationIsLive: Bool { isLive }
    var liveTranslationMeeting: Date? { meeting }
    var liveTranslationSegments: [TranscriptSegment] { segments }
    func liveTranslationLanguage(for source: SegmentSource) -> String? { languages[source] }

    @discardableResult
    func add(_ text: String, final: Bool = true, source: SegmentSource = .microphone) -> UUID {
        let id = UUID()
        segments.append(TranscriptSegment(id: id, startedAt: Date(timeIntervalSince1970: 1_000 + Double(segments.count)),
                                          text: text, isFinal: final, source: source))
        return id
    }
}

@Suite("Live transcript translation")
@MainActor
struct LiveTranscriptTranslationTests {
    private let english = Locale.Language(identifier: "en")
    private let russian = Locale.Language(identifier: "ru")

    private func make(_ feed: LiveTranslationTestFeed, _ translator: LiveTranslationTestTranslator,
                      // A clock that stands still: under a loaded machine a test
                      // can take longer than the 10-second sheet rule, and only
                      // the tests about that rule move it.
                      now: @escaping () -> Date = { Date(timeIntervalSince1970: 50_000) }) -> LiveTranscriptTranslation {
        LiveTranscriptTranslation(feed: feed, translator: translator, now: now)
    }

    private func shown(_ translation: LiveTranscriptTranslation, _ feed: LiveTranslationTestFeed) -> [String?] {
        feed.segments.map { translation.translation(for: $0) }
    }

    private func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<300 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    // MARK: The queue

    @Test func finishedLinesAreTranslatedOnceInOrder() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        for i in 1...10 { feed.add("строка \(i)") }
        feed.add("ещё говорят", final: false)
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        #expect(translation.target == nil)

        translation.setTarget(english)
        await translation.waitUntilIdle()
        let calls = await translator.calls
        // Two batches (eight, then two), in the transcript's order; the
        // line still being decoded is not sent.
        #expect(calls.map(\.count) == [8, 2])
        #expect(calls.flatMap { $0 } == (1...10).map { "строка \($0)" })
        #expect(await translator.pairs.allSatisfy { $0 == LiveTranslationPair(source: russian, target: english) })
        #expect(shown(translation, feed) == (1...10).map { "T(строка \($0))" } + [nil])
        #expect(translation.note == nil)

        // Nothing new: nothing is sent again.
        translation.refresh()
        await translation.waitUntilIdle()
        #expect(await translator.calls.count == 2)

        // The line finishes: only it goes.
        feed.segments[10].isFinal = true
        translation.refresh()
        await translation.waitUntilIdle()
        #expect(await translator.calls.last == ["ещё говорят"])
        #expect(await translator.calls.count == 3)
    }

    @Test func aRevisedLineIsTranslatedAgain() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.add("привет")
        feed.add("как дела")
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()

        feed.segments[0].text = "привет всем"
        // Until the new translation lands, the old one is not shown.
        #expect(translation.translation(for: feed.segments[0]) == nil)
        translation.refresh()
        await translation.waitUntilIdle()
        #expect(await translator.calls == [["привет", "как дела"], ["привет всем"]])
        #expect(shown(translation, feed) == ["T(привет всем)", "T(как дела)"])
    }

    @Test func offStopsTheQueueAndDropsTheTranslations() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        #expect(shown(translation, feed) == ["T(привет)"])

        await translator.holdBatches()
        feed.add("пока")
        translation.refresh()
        #expect(await eventually { await translator.calls.count == 2 })
        #expect(translation.isTranslating)

        translation.setTarget(nil)
        #expect(!translation.isTranslating)
        #expect(translation.entries.isEmpty)
        #expect(shown(translation, feed) == [nil, nil])
        #expect(await eventually { await translator.cancelled == 1 })
        // Off reads nothing more.
        feed.add("ещё")
        translation.refresh()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await translator.calls.count == 2)
    }

    @Test func theMeetingsEndStopsTheQueue() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()

        await translator.holdBatches()
        feed.add("пока")
        translation.refresh()
        #expect(await eventually { await translator.calls.count == 2 })

        feed.isLive = false
        translation.refresh()
        #expect(!translation.isTranslating)
        #expect(translation.entries.isEmpty)
        #expect(await eventually { await translator.cancelled == 1 })
        // The choice stays for the next meeting (as on the iPhone).
        #expect(translation.target == english)
    }

    @Test func aNewMeetingStartsClean() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        let old = feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        #expect(translation.entries[old] != nil)

        feed.meeting = Date(timeIntervalSince1970: 9_000)
        feed.segments = []
        feed.add("добрый день")
        translation.refresh()
        await translation.waitUntilIdle()
        #expect(translation.entries[old] == nil)
        #expect(shown(translation, feed) == ["T(добрый день)"])
    }

    @Test func turnedOnLateTheLastLinesGo() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        for i in 1...60 { feed.add("строка \(i)") }
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        let sent = await translator.calls.flatMap { $0 }
        #expect(sent == (21...60).map { "строка \($0)" })
    }

    @Test func aNewTargetDropsTheOldTranslations() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        translation.setTarget(Locale.Language(identifier: "de"))
        await translation.waitUntilIdle()
        #expect(await translator.calls.count == 2)
        #expect(await translator.pairs.last?.target == Locale.Language(identifier: "de"))
    }

    @Test func aLineRevisedWhileWithTheTranslatorShowsOnlyTheNewText() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        await translator.holdBatches()
        let translation = make(feed, translator)
        translation.setTarget(english)
        #expect(await eventually { await translator.calls.count == 1 })

        feed.segments[0].text = "привет всем"
        translation.refresh()
        await translator.release()
        await translation.waitUntilIdle()
        #expect(await translator.calls == [["привет"], ["привет всем"]])
        #expect(shown(translation, feed) == ["T(привет всем)"])
    }

    @Test func aNewMeetingWhileABatchIsOutDropsItsResult() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        let old = feed.add("старая встреча")
        let translator = LiveTranslationTestTranslator()
        await translator.holdBatches()
        let translation = make(feed, translator)
        translation.setTarget(english)
        #expect(await eventually { await translator.calls.count == 1 })

        feed.meeting = Date(timeIntervalSince1970: 9_000)
        feed.segments = []
        feed.add("новая встреча")
        translation.refresh()
        #expect(await eventually { await translator.cancelled == 1 })
        await translator.release()
        await translation.waitUntilIdle()
        #expect(translation.entries[old] == nil)
        #expect(shown(translation, feed) == ["T(новая встреча)"])
    }

    @Test func aQueueThatCannotKeepUpSkipsItsOldestLines() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        for i in 1...40 { feed.add("строка \(i)") }
        let translator = LiveTranslationTestTranslator()
        await translator.holdBatches()
        let translation = make(feed, translator)
        translation.setTarget(english)
        // Lines 1–8 are with the translator; 9–40 wait.
        #expect(await eventually { await translator.calls.count == 1 })
        for i in 41...60 { feed.add("строка \(i)") }
        translation.refresh()
        await translator.release()
        await translation.waitUntilIdle()
        // 52 waiting, 40 kept: lines 9–20 are skipped, not sent.
        let sent = await translator.calls.flatMap { $0 }
        #expect(sent == (1...8).map { "строка \($0)" } + (21...60).map { "строка \($0)" })
        #expect(shown(translation, feed)[8..<20].allSatisfy { $0 == nil })
        #expect(shown(translation, feed)[59] == "T(строка 60)")
    }

    @Test func applesSheetComesUpByItselfOnlyRightAfterTheChoice() async {
        var clock = Date(timeIntervalSince1970: 50_000)
        let feed = LiveTranslationTestFeed()
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        await translator.set(status: .downloadable)
        let translation = make(feed, translator, now: { clock })
        translation.setTarget(english)
        await translation.waitUntilIdle()
        #expect(translation.note == .waitingForLanguage)

        // The language is known only 11 s after the choice: the note and
        // its button, no sheet.
        clock = clock.addingTimeInterval(11)
        feed.languages[.microphone] = "ru"
        translation.refresh()
        await translation.waitUntilIdle()
        let pair = LiveTranslationPair(source: russian, target: english)
        #expect(translation.note == .needsDownload(pair))
        #expect(translation.downloadRequest == nil)

        // Within the 10 s, it comes up.
        translation.setTarget(nil)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        #expect(translation.downloadRequest?.pair == pair)
    }

    @Test func closingApplesSheetIsNotAFailedDownload() {
        typealias Errors = LiveTranslationDownloadErrors
        #expect(Errors.outcome(of: CancellationError(), taskCancelled: false) == .dismissed)
        #expect(Errors.outcome(of: URLError(.notConnectedToInternet), taskCancelled: true) == .dismissed)
        #expect(Errors.outcome(of: CocoaError(.userCancelled), taskCancelled: false) == .dismissed)
        #expect(Errors.outcome(of: URLError(.notConnectedToInternet), taskCancelled: false) == .failed)
    }

    @Test func theTranslationIsReadableOnBothSurfaces() {
        func luminance(_ hex: UInt32) -> Double {
            let channels = [16, 8, 0].map { Double((hex >> UInt32($0)) & 0xFF) / 255 }
                .map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
        }
        func ratio(_ a: UInt32, _ b: UInt32) -> Double {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        // DaisyPalette.bgPrimary and bgSidebar, light and dark.
        #expect(ratio(LiveTranslationInk.light, 0xFFFEFC) >= 4.5)
        #expect(ratio(LiveTranslationInk.light, 0xFBF9F5) >= 4.5)
        #expect(ratio(LiveTranslationInk.dark, 0x0D100E) >= 4.5)
        #expect(ratio(LiveTranslationInk.dark, 0x151816) >= 4.5)
    }

    // MARK: Source and target

    @Test func anUnknownSourceWaits() async {
        let feed = LiveTranslationTestFeed()
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        #expect(await translator.calls.isEmpty)
        #expect(translation.note == .waitingForLanguage)

        feed.languages[.microphone] = "ru"
        translation.refresh()
        await translation.waitUntilIdle()
        #expect(shown(translation, feed) == ["T(привет)"])
        #expect(translation.note == nil)
    }

    @Test func theSameLanguageShowsNothing() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "en-US"
        feed.add("hello")
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        #expect(await translator.calls.isEmpty)
        #expect(shown(translation, feed) == [nil])
        #expect(translation.note == .sameLanguage(target: english))
    }

    @Test func eachStreamHasItsOwnLanguage() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.languages[.systemAudio] = "en"
        feed.add("привет")
        feed.add("hi there", source: .systemAudio)
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        // The call is already in English: only the microphone's line goes.
        #expect(await translator.calls == [["привет"]])
        #expect(shown(translation, feed) == ["T(привет)", nil])
        #expect(translation.note == nil)
    }

    // MARK: Download and failures

    @Test func aMissingLanguageWaitsForAppleDownload() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        await translator.set(status: .downloadable)
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        let pair = LiveTranslationPair(source: russian, target: english)
        #expect(await translator.calls.isEmpty)
        #expect(translation.note == .needsDownload(pair))
        // Right after the choice Apple's sheet comes up by itself.
        #expect(translation.downloadRequest?.pair == pair)

        // Closed without downloading: the note and its button stay.
        translation.downloadFinished(pair, .dismissed)
        #expect(translation.downloadRequest == nil)
        #expect(translation.note == .needsDownload(pair))

        translation.requestDownload()
        #expect(translation.downloadRequest?.pair == pair)
        translation.downloadFinished(pair, .failed)
        #expect(translation.note == .downloadFailed(pair))

        await translator.set(status: .installed)
        translation.requestDownload()
        translation.downloadFinished(pair, .ready)
        await translation.waitUntilIdle()
        #expect(shown(translation, feed) == ["T(привет)"])
        #expect(translation.note == nil)
    }

    @Test func aFailedBatchIsSkippedNotRetried() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        await translator.failNextBatch()
        let translation = make(feed, translator)
        translation.setTarget(english)
        await translation.waitUntilIdle()
        #expect(translation.note == .failed)
        #expect(shown(translation, feed) == [nil])

        feed.add("пока")
        translation.refresh()
        await translation.waitUntilIdle()
        #expect(await translator.calls == [["привет"], ["пока"]])
        #expect(shown(translation, feed) == [nil, "T(пока)"])
        #expect(translation.note == nil)
    }

    @Test func anUnsupportedPairIsSaid() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        feed.add("привет")
        let translator = LiveTranslationTestTranslator()
        await translator.set(status: .unsupported)
        let translation = make(feed, translator)
        translation.setTarget(Locale.Language(identifier: "ko"))
        await translation.waitUntilIdle()
        #expect(await translator.calls.isEmpty)
        #expect(translation.note == .unsupported)
    }

    @Test func theTranscriptChangingDrivesTheQueue() async {
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = "ru"
        let translator = LiveTranslationTestTranslator()
        let translation = make(feed, translator)
        translation.setTarget(english)
        // No refresh() by hand: observing the session is enough.
        feed.add("привет")
        #expect(await eventually { translation.translation(for: feed.segments[0]) == "T(привет)" })
    }

    // MARK: Languages

    @Test func theIPhonesLanguageList() {
        #expect(LiveTranslationTargets.codes == ["en", "ru", "uk", "de", "es", "fr", "it", "pt", "pl", "ja", "ko", "zh-Hans"])
        let names = LiveTranslationTargets.codes.map { LiveTranslationTargets.name($0, ui: Locale(identifier: "en")) }
        #expect(Set(names).count == names.count)
        #expect(names.first == "English")
        // Apple's own wording («Chinese, Simplified»): the script is named,
        // not just «Chinese».
        #expect(names.last?.hasPrefix("Chinese") == true)
        #expect(names.last != "Chinese")
        #expect(LiveTranslationTargets.name("ru", ui: Locale(identifier: "ru")) == "Русский")
        #expect(LiveTranslationTargets.code(for: Locale.Language(identifier: "zh-Hans")) == "zh-Hans")
    }

    @Test func theStreamsLanguageAsAppleNamesIt() {
        #expect(LiveTranslationRules.sourceLanguage(nil) == nil)
        #expect(LiveTranslationRules.sourceLanguage("auto") == nil)
        #expect(LiveTranslationRules.sourceLanguage("") == nil)
        #expect(LiveTranslationRules.sourceLanguage("ru-RU") == Locale.Language(identifier: "ru"))
        #expect(LiveTranslationRules.sourceLanguage("zh") == Locale.Language(identifier: "zh-Hans"))
        #expect(LiveTranslationRules.isSameLanguage(Locale.Language(identifier: "zh-Hans"), Locale.Language(identifier: "zh")))
        #expect(!LiveTranslationRules.isSameLanguage(russian, english))
    }
}
