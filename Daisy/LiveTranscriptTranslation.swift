// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LiveTranscriptTranslation.swift
//  Daisy
//
//  Live translation of the meeting transcript, on this Mac (Egor 29.11,
//  ported from the iPhone's F-4, DaisyLite 4aec817 + 900002e,
//  `Views/LiveTranslation.swift`). Apple's Translation framework and
//  nothing else: no model, no cloud, nothing leaves the Mac. The language
//  packs download through Apple's own sheet (`translationTask` +
//  `prepareTranslation()`), on the person's click.
//
//  As on the iPhone:
//  • a Translate menu over the live transcript picks the target — the
//    same twelve languages, Off by default; the choice lives in memory
//    for as long as Daisy runs (it carries over to the next meeting) and
//    is never written anywhere;
//  • only finished lines are translated — the line still being decoded
//    changes too often;
//  • the translation shows under its line in the accent colour and dies
//    with the meeting: transcript.md, the export and the summary carry
//    the original only;
//  • a line already in the target language shows nothing, and when the
//    whole meeting is in it Daisy says so instead of Apple's «Unable to
//    translate».
//
//  Where the Mac differs, and why:
//  • The work runs here, in a model the recording session owns, through
//    UI-less sessions (`TranslationSession(installedSource:target:)`,
//    macOS 26) — not inside the view's `translationTask` as on the
//    iPhone. The live transcript is a menu-bar popover that closes
//    whenever the person clicks elsewhere; a view-bound session would stop
//    translating each time. The view's `translationTask` is used for the
//    one thing only a view can do: Apple's download sheet.
//  • The source is each stream's own language (the microphone's and the
//    call's can differ): the language the person pinned, or the one
//    auto-detect locked on (`Transcriber.languageHint`). Until it is
//    known the line waits — the iPhone handed Apple a nil source instead,
//    but Whisper on the Mac locks a language per stream after a few lines,
//    and a guess before that would be translated from the wrong language.
//  • A line the engine revises after it was finished (Apple's engine can
//    re-finalize a bucket) is translated again; the iPhone's lines never
//    change.
//  • Turned on in the middle of a long meeting, the last
//    `backlogLimit` finished lines are translated, not all of them — the
//    line being said now would otherwise wait minutes behind the backlog.
//  • macOS 26+, as the Daisy key's translation (`AppleOnDeviceTranslator`):
//    on older macOS the menu isn't there.
//

import Foundation
import Observation
import os
import SwiftUI
import Translation

// MARK: - Languages

/// The target languages offered — the iPhone's list (DaisyLite
/// `LiveTranslationTargets.codes`), in its order.
nonisolated enum LiveTranslationTargets {
    static let codes = ["en", "ru", "uk", "de", "es", "fr", "it", "pt", "pl", "ja", "ko", "zh-Hans"]

    /// «Русский», «Chinese (Simplified)» — in Daisy's own language, as the
    /// Daisy key names a language (`DaisyKeyTranslationTarget.displayName`).
    static func name(_ code: String, ui: Locale = uiLocale) -> String {
        let raw = ui.localizedString(forIdentifier: code) ?? code
        return raw.prefix(1).uppercased(with: ui) + raw.dropFirst()
    }

    static var uiLocale: Locale { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en") }

    /// The list's code for a language («zh-Hans», not the minimal «zh»).
    static func code(for language: Locale.Language) -> String {
        codes.first { Locale.Language(identifier: $0) == language } ?? language.minimalIdentifier
    }

    static func name(of language: Locale.Language) -> String { name(code(for: language)) }

    /// The name as it stands inside a sentence: as the locale writes it,
    /// not capitalized («английский, русский»; "English, Russian").
    static func nameInSentence(of language: Locale.Language, ui: Locale = uiLocale) -> String {
        let code = code(for: language)
        return ui.localizedString(forIdentifier: code) ?? code
    }
}

/// A source and a target.
nonisolated struct LiveTranslationPair: Hashable, Sendable {
    let source: Locale.Language
    let target: Locale.Language
}

nonisolated enum LiveTranslationRules {
    /// A stream's language as the transcriber names it («ru», «ru-RU»,
    /// Whisper's «zh») as Apple's translation names it; nil while it isn't
    /// known (auto-detect not locked yet).
    static func sourceLanguage(_ code: String?) -> Locale.Language? {
        guard let code else { return nil }
        let base = code.split(separator: "-").first.map(String.init)?.lowercased() ?? ""
        guard !base.isEmpty, base != "auto" else { return nil }
        // Whisper writes Chinese as «zh», in simplified characters.
        if base == "zh" { return Locale.Language(identifier: "zh-Hans") }
        return Locale.Language(identifier: base)
    }

    /// The iPhone's rule: the same language on both sides is not a pair.
    static func isSameLanguage(_ source: Locale.Language, _ target: Locale.Language) -> Bool {
        source.languageCode == target.languageCode
    }
}

// MARK: - Who translates

/// Apple's translation on this Mac, or a stand-in in tests.
nonisolated protocol LiveTranscriptTranslating: Sendable {
    func availability(from source: Locale.Language, to target: Locale.Language) async -> OnDeviceTranslationAvailability
    /// One translation per text, in the texts' order.
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String]
    /// Forget any sessions kept: the target changed, or the work stopped.
    func reset()
}

nonisolated enum LiveTranslationError: Error {
    /// Not on this macOS.
    case unavailable
}

/// Apple's translation for the live transcript: one UI-less session per
/// language pair (`TranslationSession(installedSource:target:)`), reused
/// batch after batch as the iPhone keeps one per pair — a two-hour meeting
/// would otherwise open a session per batch, a thousand or two of them.
/// Downloaded languages only; nothing is fetched here.
///
/// A cancelled session can't be used again: cancelling a batch drops its
/// session first, so the next batch makes a fresh one. The queue sends one
/// batch at a time, so a session is never used by two tasks at once.
nonisolated final class AppleLiveTranscriptTranslator: LiveTranscriptTranslating {
    /// Pair → `AppleOnDeviceTranslator.SessionBox` (typed loosely so the
    /// class itself needs no macOS 26).
    private let sessions = OSAllocatedUnfairLock<[LiveTranslationPair: any Sendable]>(initialState: [:])

    @concurrent
    func availability(from source: Locale.Language, to target: Locale.Language) async -> OnDeviceTranslationAvailability {
        await AppleOnDeviceTranslator.availability(from: source, to: target)
    }

    @concurrent
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        guard #available(macOS 26.0, *) else { throw LiveTranslationError.unavailable }
        let pair = LiveTranslationPair(source: source, target: target)
        let box = session(for: pair)
        let requests = texts.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
        do {
            return try await withTaskCancellationHandler {
                let responses = try await box.session.translations(from: requests)
                var out = Array(repeating: "", count: texts.count)
                for response in responses {
                    guard let raw = response.clientIdentifier, let index = Int(raw), out.indices.contains(index) else { continue }
                    out[index] = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return out
            } onCancel: {
                // Out of the cache before it is cancelled: a batch that
                // starts meanwhile must not pick up a dead session.
                self.drop(pair, box)
                box.session.cancel()
            }
        } catch {
            // Whatever failed, the next batch starts on a fresh session.
            drop(pair, box)
            throw error
        }
    }

    func reset() {
        sessions.withLock { $0 = [:] }
    }

    @available(macOS 26.0, *)
    private func session(for pair: LiveTranslationPair) -> AppleOnDeviceTranslator.SessionBox {
        sessions.withLock { cache in
            if let box = cache[pair] as? AppleOnDeviceTranslator.SessionBox { return box }
            let box = AppleOnDeviceTranslator.SessionBox(TranslationSession(installedSource: pair.source, target: pair.target))
            cache[pair] = box
            return box
        }
    }

    @available(macOS 26.0, *)
    private func drop(_ pair: LiveTranslationPair, _ box: AppleOnDeviceTranslator.SessionBox) {
        sessions.withLock { cache in
            if (cache[pair] as? AppleOnDeviceTranslator.SessionBox) === box { cache[pair] = nil }
        }
    }
}

// MARK: - What is translated

/// What the live translation reads from the recording session (and a
/// stand-in in tests).
@MainActor
protocol LiveTranslationFeed: AnyObject {
    /// A meeting is being recorded (or paused): the live transcript shows.
    var liveTranslationIsLive: Bool { get }
    /// Changes when a new meeting starts.
    var liveTranslationMeeting: Date? { get }
    /// The live transcript, in time order.
    var liveTranslationSegments: [TranscriptSegment] { get }
    /// The stream's language code, nil while it isn't known.
    func liveTranslationLanguage(for source: SegmentSource) -> String?
}

extension RecordingSession: LiveTranslationFeed {
    var liveTranslationIsLive: Bool {
        currentMode == .meeting && (status == .recording || status == .paused)
    }

    var liveTranslationMeeting: Date? { startedAt }

    var liveTranslationSegments: [TranscriptSegment] { displaySegments }

    func liveTranslationLanguage(for source: SegmentSource) -> String? {
        (source == .microphone ? micTranscriber : systemTranscriber).languageHint
    }
}

// MARK: - The queue

/// The live translation of one recording session: the target, the
/// translations, and a small queue that translates each finished line
/// once, in order, off the main actor.
@MainActor
@Observable
final class LiveTranscriptTranslation {
    /// Why nothing is translated just now — nil while it works.
    nonisolated enum Note: Equatable, Sendable {
        /// Auto-detect hasn't locked a language yet.
        case waitingForLanguage
        /// The meeting is in the target language already.
        case sameLanguage(target: Locale.Language)
        /// The pair is supported; its languages aren't on this Mac.
        case needsDownload(LiveTranslationPair)
        /// Apple's download sheet ended in an error.
        case downloadFailed(LiveTranslationPair)
        /// Apple doesn't translate this pair.
        case unsupported
        /// A batch failed; its lines were skipped.
        case failed
    }

    /// A download the view should start (Apple's sheet is bound to a view).
    nonisolated struct DownloadRequest: Equatable, Sendable {
        let id: Int
        let pair: LiveTranslationPair
    }

    nonisolated enum DownloadOutcome: Equatable, Sendable {
        case ready
        /// The person closed Apple's sheet.
        case dismissed
        case failed
    }

    /// The language translated into; nil = Off (the default, as on the
    /// iPhone). In memory only.
    private(set) var target: Locale.Language?
    private(set) var note: Note?
    private(set) var downloadRequest: DownloadRequest?

    /// Per line: the text it was translated from, and the translation —
    /// nil while it waits in the queue, "" for nothing to show.
    private(set) var entries: [UUID: Entry] = [:]
    nonisolated struct Entry: Equatable, Sendable {
        let source: String
        var text: String?
    }

    /// Finished lines looked at when the translation is turned on.
    static let backlogLimit = 40
    /// Lines per request to Apple.
    static let batchSize = 8
    /// How long after the choice Apple's sheet may come up by itself.
    static let autoPromptSeconds: TimeInterval = 10
    /// Lines that may wait; past that the oldest are skipped, so a
    /// translation that can't keep up trails by a bounded amount.
    static let queueLimit = 40

    @ObservationIgnored private weak var feed: (any LiveTranslationFeed)?
    @ObservationIgnored private let translator: any LiveTranscriptTranslating
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// Bumped by everything that drops the work in flight.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pairStatus: [LiveTranslationPair: OnDeviceTranslationAvailability] = [:]
    /// Pairs whose languages aren't downloaded: their lines wait.
    @ObservationIgnored private var parked: Set<LiveTranslationPair> = []
    @ObservationIgnored private var meeting: Date?
    @ObservationIgnored private var observing = false
    /// Apple's sheet comes up by itself only right after the person picked
    /// the language — never minutes later, in the middle of a meeting.
    @ObservationIgnored private var autoPromptUntil: Date?
    @ObservationIgnored private var nextDownloadID = 0
    /// What the last batch's error was, kept until a batch succeeds.
    @ObservationIgnored private var failure: Note?
    @ObservationIgnored private var lastScan: Note?
    @ObservationIgnored private var downloadNeeded: LiveTranslationPair?

    private struct Job {
        let id: UUID
        let text: String
        let pair: LiveTranslationPair
    }

    /// The clock the 10-second rule for Apple's sheet reads (tests set it).
    @ObservationIgnored private let now: () -> Date

    init(feed: (any LiveTranslationFeed)? = nil,
         translator: any LiveTranscriptTranslating = AppleLiveTranscriptTranslator(),
         now: @escaping () -> Date = Date.init) {
        self.feed = feed
        self.translator = translator
        self.now = now
    }

    /// Whether this Mac can do it at all.
    static var isSupported: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    /// The translation to show under a line: nil when there is none (yet),
    /// or when the line changed since it was translated.
    func translation(for segment: TranscriptSegment) -> String? {
        guard target != nil, let entry = entries[segment.id], entry.source == segment.text,
              let text = entry.text, !text.isEmpty else { return nil }
        return text
    }

    /// True while lines wait or a batch is with Apple.
    var isTranslating: Bool { worker != nil }

    // MARK: Target

    /// The menu's choice. A new target drops the old translations (as on
    /// the iPhone); Off drops everything and stops the queue.
    func setTarget(_ language: Locale.Language?) {
        guard language != target else { return }
        stopWork()
        target = language
        pairStatus = [:]
        guard language != nil else {
            autoPromptUntil = nil
            return
        }
        autoPromptUntil = now().addingTimeInterval(Self.autoPromptSeconds)
        observe()
        refresh()
    }

    // MARK: Download (Apple's sheet)

    /// The Download button: asks the view to bring up Apple's sheet.
    func requestDownload() {
        if let downloadNeeded {
            request(downloadNeeded)
        } else if case let .downloadFailed(pair)? = failure {
            request(pair)
        }
    }

    private func request(_ pair: LiveTranslationPair) {
        nextDownloadID += 1
        downloadRequest = DownloadRequest(id: nextDownloadID, pair: pair)
        if case .downloadFailed? = failure { failure = nil }
        updateNote()
    }

    /// What Apple's sheet ended with.
    func downloadFinished(_ pair: LiveTranslationPair, _ outcome: DownloadOutcome) {
        if downloadRequest?.pair == pair { downloadRequest = nil }
        // Never by itself again: a closed sheet is the person's answer.
        autoPromptUntil = nil
        switch outcome {
        case .ready, .dismissed:
            // Ask Apple again rather than trust the sheet: a closed popover
            // can end the sheet's task while the download goes on. Still
            // missing, the line parks again and the button stays.
            if case .downloadFailed? = failure { failure = nil }
            if outcome == .ready, downloadNeeded == pair { downloadNeeded = nil }
            pairStatus[pair] = nil
            parked.remove(pair)
            kick()
        case .failed:
            failure = .downloadFailed(pair)
        }
        updateNote()
    }

    // MARK: Reading the transcript

    /// Re-read the transcript when it changes — event-driven, not polled,
    /// so a quiet stretch of the meeting costs nothing.
    private func observe() {
        guard !observing, target != nil, let feed else { return }
        observing = true
        withObservationTracking {
            _ = feed.liveTranslationIsLive
            _ = feed.liveTranslationMeeting
            _ = feed.liveTranslationSegments
            _ = feed.liveTranslationLanguage(for: .microphone)
            _ = feed.liveTranslationLanguage(for: .systemAudio)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.observing = false
                guard self.target != nil else { return }
                self.observe()
                self.refresh()
            }
        }
    }

    /// Queue every finished line not translated yet (or changed since),
    /// oldest first. Cheap: only the tail of the transcript is walked.
    func refresh() {
        guard let target, let feed else { return }
        guard feed.liveTranslationIsLive else {
            // The meeting ended: the translation goes with it.
            if !entries.isEmpty || worker != nil || note != nil || !queue.isEmpty || downloadRequest != nil { stopWork() }
            meeting = nil
            return
        }
        if feed.liveTranslationMeeting != meeting {
            stopWork()
            meeting = feed.liveTranslationMeeting
        }

        var finished: [TranscriptSegment] = []
        for segment in feed.liveTranslationSegments.reversed() where segment.isFinal {
            finished.append(segment)
            if finished.count == Self.backlogLimit { break }
        }

        var languages: [SegmentSource: Locale.Language?] = [:]
        func language(_ source: SegmentSource) -> Locale.Language? {
            if let known = languages[source] { return known }
            let found = LiveTranslationRules.sourceLanguage(feed.liveTranslationLanguage(for: source))
            languages[source] = found
            return found
        }

        var sawUnknown = false, sawSame = false, sawTranslatable = false
        for segment in finished.reversed() {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            guard let source = language(segment.source) else {
                sawUnknown = true
                continue
            }
            if LiveTranslationRules.isSameLanguage(source, target) {
                sawSame = true
                if entries[segment.id]?.source != segment.text {
                    entries[segment.id] = Entry(source: segment.text, text: "")
                }
                continue
            }
            sawTranslatable = true
            if let entry = entries[segment.id], entry.source == segment.text { continue }
            // New, or revised since: (re)translate. The old translation is
            // hidden until the new one lands.
            entries[segment.id] = Entry(source: segment.text, text: nil)
            queue.append(Job(id: segment.id, text: text, pair: LiveTranslationPair(source: source, target: target)))
        }
        if queue.count > Self.queueLimit {
            for job in queue.prefix(queue.count - Self.queueLimit) { skip(job.id, from: job.text) }
            queue.removeFirst(queue.count - Self.queueLimit)
        }

        if sawTranslatable {
            lastScan = nil
        } else if sawUnknown {
            lastScan = .waitingForLanguage
        } else if sawSame {
            lastScan = .sameLanguage(target: target)
        } else {
            lastScan = nil
        }
        updateNote()
        kick()
    }

    // MARK: The worker

    private func kick() {
        guard worker == nil, queue.contains(where: { !parked.contains($0.pair) }) else { return }
        let generation = self.generation
        worker = Task { [weak self] in
            await self?.drain(generation)
        }
    }

    /// One batch at a time, in queue order. Translating happens off the
    /// main actor (`AppleOnDeviceTranslator.translate` is `@concurrent`);
    /// only taking the batch and writing the results back hop in here.
    private func drain(_ generation: Int) async {
        defer { if self.generation == generation { worker = nil } }
        while self.generation == generation, !Task.isCancelled,
              let first = queue.first(where: { !parked.contains($0.pair) }) {
            let pair = first.pair
            let status: OnDeviceTranslationAvailability
            if let known = pairStatus[pair] {
                status = known
            } else {
                status = await translator.availability(from: pair.source, to: pair.target)
                guard self.generation == generation else { return }
                pairStatus[pair] = status
            }
            switch status {
            case .installed:
                let batch = take(pair)
                do {
                    let out = try await translator.translate(batch.map(\.text), from: pair.source, to: pair.target)
                    guard self.generation == generation, !Task.isCancelled else { return }
                    for (index, job) in batch.enumerated() {
                        // Changed while it was with Apple: the newer text
                        // is in the queue already, this result is stale.
                        guard let entry = entries[job.id], entry.text == nil,
                              entry.source.trimmingCharacters(in: .whitespacesAndNewlines) == job.text else { continue }
                        entries[job.id] = Entry(source: entry.source, text: index < out.count ? out[index] : "")
                    }
                    if case .failed? = failure { failure = nil }
                    if case .unsupported? = failure { failure = nil }
                } catch {
                    guard self.generation == generation, !Task.isCancelled else { return }
                    // One bad batch must not stop the queue (the iPhone's
                    // rule): its lines are skipped, not retried forever.
                    for job in batch { skip(job.id, from: job.text) }
                    failure = .failed
                }
            case .sameLanguage:
                for job in take(pair, all: true) { skip(job.id, from: job.text) }
            case .downloadable:
                parked.insert(pair)
                downloadNeeded = pair
                if let until = autoPromptUntil, now() < until, downloadRequest == nil {
                    autoPromptUntil = nil
                    request(pair)
                }
            case .unsupported, .unavailable:
                for job in take(pair, all: true) { skip(job.id, from: job.text) }
                failure = .unsupported
            }
            updateNote()
        }
    }

    /// The next jobs of one pair, in order, out of the queue.
    private func take(_ pair: LiveTranslationPair, all: Bool = false) -> [Job] {
        var batch: [Job] = []
        var rest: [Job] = []
        for job in queue {
            if job.pair == pair, all || batch.count < Self.batchSize { batch.append(job) } else { rest.append(job) }
        }
        queue = rest
        return batch
    }

    /// Nothing to show for this line, and nothing to retry.
    private func skip(_ id: UUID, from text: String) {
        guard let entry = entries[id], entry.text == nil,
              entry.source.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
        entries[id] = Entry(source: entry.source, text: "")
    }

    private func updateNote() {
        let next: Note?
        if let failure {
            next = failure
        } else if let downloadNeeded {
            next = .needsDownload(downloadNeeded)
        } else {
            next = lastScan
        }
        if next != note { note = next }
    }

    /// Drop the queue, the work in flight and the translations.
    private func stopWork() {
        generation &+= 1
        worker?.cancel()
        worker = nil
        translator.reset()
        queue = []
        parked = []
        if !entries.isEmpty { entries = [:] }
        failure = nil
        lastScan = nil
        downloadNeeded = nil
        downloadRequest = nil
        updateNote()
    }

    // MARK: Tests

    /// Waits until the queue is empty and no batch is with Apple.
    func waitUntilIdle() async {
        while let worker { await worker.value }
    }
}

// MARK: - The menu, the note, Apple's download sheet

/// «Translate» over the live transcript: Off, then the languages. The
/// iPhone's menu (WF №188: the icon alone while Off); on the Mac the
/// language's name stands beside the icon while it is on, because a
/// menu-bar popover's menu button doesn't take the accent tint the iPhone
/// uses to say «on».
struct LiveTranslationMenu: View {
    let translation: LiveTranscriptTranslation

    var body: some View {
        Menu {
            Picker("Translate into", selection: selection) {
                Text("Off").tag("")
                Divider()
                ForEach(LiveTranslationTargets.codes, id: \.self) { code in
                    Text(LiveTranslationTargets.name(code)).tag(code)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if let name = targetName {
                Label(name, systemImage: "translate")
                    .labelStyle(.titleAndIcon)
            } else {
                Image(systemName: "translate")
            }
        }
        // On the menu, not its label: a borderless menu draws its label at
        // its own size and ignores a font set inside it.
        .font(.caption)
        .controlSize(.small)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Translate the transcript as it’s spoken — on this Mac, never saved")
        .accessibilityLabel(targetName.map { String(localized: "Translation: \($0)") } ?? String(localized: "Translate"))
    }

    private var targetName: String? {
        translation.target.map(LiveTranslationTargets.name(of:))
    }

    private var selection: Binding<String> {
        Binding(
            get: {
                translation.target.map(LiveTranslationTargets.code(for:)) ?? ""
            },
            set: { code in
                translation.setTarget(code.isEmpty ? nil : Locale.Language(identifier: code))
            }
        )
    }
}

/// Why the translation isn't showing, under the transcript's header.
struct LiveTranslationNoteView: View {
    let translation: LiveTranscriptTranslation

    var body: some View {
        if let note = translation.note {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.text(note))
                    .font(.caption)
                    .foregroundStyle(Self.isProblem(note) ? AnyShapeStyle(Color.daisyError) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                if Self.offersDownload(note) {
                    Spacer(minLength: 4)
                    Button("Download") { translation.requestDownload() }
                        .controlSize(.small)
                        .disabled(translation.downloadRequest != nil)
                }
            }
        }
    }

    static func text(_ note: LiveTranscriptTranslation.Note) -> String {
        switch note {
        case .waitingForLanguage:
            return String(localized: "Translation starts once Daisy recognizes the meeting’s language")
        case .sameLanguage(let target):
            return String(localized: "The speech is already in \(LiveTranslationTargets.name(of: target)) — pick another language to translate into")
        case .needsDownload(let pair):
            return String(localized: "To translate, download these languages to this Mac: \(LiveTranslationTargets.nameInSentence(of: pair.source)), \(LiveTranslationTargets.nameInSentence(of: pair.target))")
        case .downloadFailed:
            return String(localized: "The languages couldn’t be downloaded. Check your connection and try again. Recording and transcription continue")
        case .unsupported:
            return String(localized: "Translation between these two languages isn’t available on this Mac")
        case .failed:
            return String(localized: "This passage couldn’t be translated. Recording and transcription continue; pick another language or turn translation off")
        }
    }

    static func isProblem(_ note: LiveTranscriptTranslation.Note) -> Bool {
        switch note {
        case .downloadFailed, .unsupported, .failed: return true
        case .waitingForLanguage, .sameLanguage, .needsDownload: return false
        }
    }

    static func offersDownload(_ note: LiveTranscriptTranslation.Note) -> Bool {
        switch note {
        case .needsDownload, .downloadFailed: return true
        default: return false
        }
    }
}

/// The translation as text: the accent's hue, darkened in light mode. The
/// accent itself (0xD97A28) is 3.08:1 on `DaisyPalette.bgPrimary`
/// (0xFFFEFC) — a signal colour, not a reading one (the palette's
/// `warning` / `warningText` split). Light 0xA85A1E: 5.02:1 on bgPrimary,
/// 4.82:1 on bgSidebar; dark 0xF5A14B (the dark accent): 9.19:1 on
/// 0x0D100E. A role of its own that belongs in `DaisyPalette`
/// (Packages/DaisyCore) beside `warningText` — kept here until that
/// package is free to change; `LiveTranscriptTranslationTests` holds the
/// ratios.
nonisolated enum LiveTranslationInk {
    static let light: UInt32 = 0xA85A1E
    static let dark: UInt32 = 0xF5A14B
}

extension Color {
    static let daisyTranslationText = Color(light: Color(hex: LiveTranslationInk.light),
                                            dark: Color(hex: LiveTranslationInk.dark))
}

/// The translation under its line: the accent's hue, as on the iPhone;
/// VoiceOver reads it after the original, as «Translation, …».
struct LiveTranslationLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(Color.daisyTranslationText)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text("Translation"))
            .accessibilityValue(Text(text))
    }
}

extension View {
    /// Apple's download sheet for the live translation's languages. Only
    /// a view can present it, so the popover carries it; the translating
    /// itself doesn't depend on the popover being open.
    @ViewBuilder
    func liveTranslationDownloads(_ translation: LiveTranscriptTranslation) -> some View {
        if #available(macOS 26.0, *) {
            modifier(LiveTranslationDownloadDriver(translation: translation))
        } else {
            self
        }
    }
}

@available(macOS 26.0, *)
private struct LiveTranslationDownloadDriver: ViewModifier {
    let translation: LiveTranscriptTranslation
    @State private var configuration: TranslationSession.Configuration?
    @State private var pair: LiveTranslationPair?

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { [translation, pair] session in
                guard let pair else { return }
                let outcome = await Self.prepare(AppleOnDeviceTranslator.SessionBox(session))
                await MainActor.run { translation.downloadFinished(pair, outcome) }
            }
            .onChange(of: translation.downloadRequest, initial: true) { _, request in
                guard let request else {
                    // Done, or the meeting ended: leave nothing to come
                    // back up when the popover opens again.
                    configuration = nil
                    pair = nil
                    return
                }
                pair = request.pair
                if configuration?.source == request.pair.source, configuration?.target == request.pair.target {
                    configuration?.invalidate()
                } else {
                    configuration = TranslationSession.Configuration(source: request.pair.source, target: request.pair.target)
                }
            }
    }

    /// Brings up Apple's sheet when a language is missing.
    @concurrent
    nonisolated private static func prepare(_ box: AppleOnDeviceTranslator.SessionBox) async -> LiveTranscriptTranslation.DownloadOutcome {
        do {
            try await box.session.prepareTranslation()
            return .ready
        } catch {
            return LiveTranslationDownloadErrors.outcome(of: error, taskCancelled: Task.isCancelled)
        }
    }
}

/// What an error from Apple's download sheet means. The SDK doesn't say
/// which error closing the sheet throws, so only an error that can't be a
/// closing counts as a failed download: the task cancelled (the popover
/// closed under the sheet), a cancellation, the user's cancel, or Apple's
/// «already cancelled» / «not installed» are all a dismissal — the
/// Download button stays and works again, and no red note claims a
/// download that wasn't tried failed.
nonisolated enum LiveTranslationDownloadErrors {
    static func outcome(of error: any Error, taskCancelled: Bool) -> LiveTranscriptTranslation.DownloadOutcome {
        if taskCancelled || error is CancellationError { return .dismissed }
        if let cocoa = error as? CocoaError, cocoa.code == .userCancelled { return .dismissed }
        if #available(macOS 26.0, *) {
            if TranslationError.alreadyCancelled ~= error || TranslationError.notInstalled ~= error { return .dismissed }
        }
        return .failed
    }
}
