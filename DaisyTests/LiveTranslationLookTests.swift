// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LiveTranslationLookTests.swift
//  DaisyTests
//
//  A way to look at the live transcript with its translation without a
//  meeting: the transcript's header with the Translate menu, the note, and
//  the popover's own rows (`SegmentRow`) with translations under them,
//  drawn into PNG files. Does nothing in a normal run — only with a folder
//  to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -testLanguage ru -testRegion RU -only-testing:DaisyTests/LiveTranslationLookTests
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

@Suite("Live translation look")
@MainActor
struct LiveTranslationLookTests {
    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private var language: String { Locale.current.language.languageCode?.identifier ?? "en" }

    /// A transcript with its header, as the window under the icon laid it
    /// out before it went (01.01.2027).
    private struct Transcript: View {
        let translation: LiveTranscriptTranslation
        let rows: [(TranscriptSegment, String?)]
        let origin: Date

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Transcript")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Label("What did I miss?", systemImage: "arrow.counterclockwise")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                    LiveTranslationMenu(translation: translation)
                    Text(String(localized: "\(rows.count) lines"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                LiveTranslationNoteView(translation: translation)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rows, id: \.0.id) { segment, text in
                        SegmentRow(segment: segment, origin: origin, displayName: "", translation: text)
                    }
                }
            }
            .padding(16)
            .frame(width: 420, alignment: .leading)
            .background(Color.daisyBgPrimary)
        }
    }

    private func write(_ view: some View, name: String, scheme: ColorScheme) throws {
        guard let directory = outputDirectory else { return }
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        let size = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("live-translation-\(name)-\(language)-\(scheme == .dark ? "dark" : "light").png"))
    }

    private func segment(_ text: String, at second: Double, origin: Date, source: SegmentSource = .microphone,
                         speaker: String? = nil, final: Bool = true) -> TranscriptSegment {
        TranscriptSegment(id: UUID(), startedAt: origin.addingTimeInterval(second), text: text, isFinal: final,
                          source: source, speakerId: speaker)
    }

    @Test func drawTheLiveTranscriptWithItsTranslation() async throws {
        guard outputDirectory != nil else { return }
        let origin = Date(timeIntervalSince1970: 1_000)
        // An English Daisy translates a Russian meeting into English; a
        // Russian one, an English meeting into Russian.
        let russianUI = language == "ru"
        let lines: [(String, String, SegmentSource, String?)] = russianUI ? [
            ("Hi everyone, can you hear me?", "Всем привет, меня слышно?", .systemAudio, "A"),
            ("Yes, loud and clear. Let’s start with the release.", "Да, отлично слышно. Давай начнём с релиза.", .microphone, nil),
            ("The build is ready, we only need the notarization.", "Сборка готова, осталась только нотаризация.", .systemAudio, "A"),
            ("Then we ship on Thursday", "Тогда выпускаем в четверг", .microphone, nil),
        ] : [
            ("Всем привет, меня слышно?", "Hi everyone, can you hear me?", .systemAudio, "A"),
            ("Да, отлично слышно. Давай начнём с релиза.", "Yes, loud and clear. Let’s start with the release.", .microphone, nil),
            ("Сборка готова, осталась только нотаризация.", "The build is ready, we only need the notarization.", .systemAudio, "A"),
            ("Тогда выпускаем в четверг", "Then we ship on Thursday", .microphone, nil),
        ]
        let target = Locale.Language(identifier: russianUI ? "ru" : "en")

        // 1. Translating: each finished line with its translation; the line
        //    still being decoded has none yet.
        let on = LiveTranscriptTranslation()
        on.setTarget(target)
        var rows: [(TranscriptSegment, String?)] = lines.enumerated().map { index, line in
            (segment(line.0, at: Double(12 + index * 7), origin: origin, source: line.2, speaker: line.3), line.1)
        }
        rows.append((segment(russianUI ? "And the release notes" : "И заметки к релизу", at: 44, origin: origin, final: false), nil))

        // 2. The languages aren't on this Mac: the note and its button.
        let feed = LiveTranslationTestFeed()
        feed.languages[.microphone] = russianUI ? "en" : "ru"
        feed.add(lines[0].0)
        let translator = LiveTranslationTestTranslator()
        await translator.set(status: .downloadable)
        let missing = LiveTranscriptTranslation(feed: feed, translator: translator)
        missing.setTarget(target)
        await missing.waitUntilIdle()
        if let pair = missing.downloadRequest?.pair { missing.downloadFinished(pair, .dismissed) }
        #expect(missing.note != nil)

        // 3. Off: the icon alone, no translations.
        let off = LiveTranscriptTranslation()

        for scheme in [ColorScheme.light, .dark] {
            try write(Transcript(translation: on, rows: rows, origin: origin), name: "1-on", scheme: scheme)
            try write(Transcript(translation: missing, rows: rows.map { ($0.0, nil) }, origin: origin), name: "2-download", scheme: scheme)
            try write(Transcript(translation: off, rows: rows.map { ($0.0, nil) }, origin: origin), name: "3-off", scheme: scheme)
        }
    }
}
