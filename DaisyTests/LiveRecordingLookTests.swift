// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LiveRecordingLookTests.swift
//  DaisyTests
//
//  A way to look at the running recording in the Library without a
//  meeting: its row in the list and its page, drawn into PNG files. Does
//  nothing in a normal run — only with a folder to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -testLanguage ru -testRegion RU -only-testing:DaisyTests/LiveRecordingLookTests
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

@Suite("Live recording look")
@MainActor
struct LiveRecordingLookTests {
    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private var language: String { Locale.current.language.languageCode?.identifier ?? "en" }

    private func write(_ view: some View, size: CGSize, name: String, scheme: ColorScheme) throws {
        guard let directory = outputDirectory else { return }
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, scheme))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("live-recording-\(name)-\(language)-\(scheme == .dark ? "dark" : "light").png"))
    }

    private func page(
        title: String,
        status: RecordingSession.Status,
        elapsed: TimeInterval,
        eventTitle: String? = nil,
        rows: [(TranscriptSegment, String?)] = [],
        origin: Date,
        liveTranscriptOff: Bool = false,
        translation: LiveTranscriptTranslation? = nil
    ) -> some View {
        let translations = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.1.map { (row.0.id, $0) } })
        return LiveRecordingPage(
            title: .constant(title),
            status: status,
            elapsed: elapsed,
            isMeeting: true,
            eventTitle: eventTitle,
            segments: rows.map(\.0),
            origin: origin,
            displayName: "",
            liveTranscriptOff: liveTranscriptOff,
            translation: translation,
            translationFor: { translations[$0.id] },
            resetKey: nil,
            onPause: {},
            onResume: {},
            onStop: {},
            catchUp: { .tooQuiet },
            eventMenu: {
                Image(systemName: eventTitle == nil ? "calendar" : "calendar.badge.checkmark")
                    .foregroundStyle(eventTitle == nil ? Color.secondary : Color.daisyAccent)
            },
            warnings: { EmptyView() }
        )
    }

    @Test func drawTheRunningRecording() throws {
        guard outputDirectory != nil else { return }
        let origin = Date(timeIntervalSince1970: 1_000)
        let russianUI = language == "ru"
        let title = russianUI ? "Созвон по релизу" : "Release sync"
        let event = russianUI ? "Релиз 1.0.9, еженедельный" : "Release 1.0.9, weekly"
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
        let rows: [(TranscriptSegment, String?)] = lines.enumerated().map { index, line in
            (TranscriptSegment(id: UUID(), startedAt: origin.addingTimeInterval(Double(12 + index * 7)), text: line.0,
                               isFinal: true, source: line.2, speakerId: line.3), line.1)
        }
        let translating = LiveTranscriptTranslation()
        translating.setTarget(Locale.Language(identifier: russianUI ? "ru" : "en"))
        let wide = CGSize(width: 680, height: 520)
        let narrow = CGSize(width: 340, height: 520)

        for scheme in [ColorScheme.light, .dark] {
            // 1. Recording, tied to an event, with the live translation.
            try write(page(title: title, status: .recording, elapsed: 724, eventTitle: event, rows: rows, origin: origin,
                           translation: translating), size: wide, name: "1-recording", scheme: scheme)
            // 2. The same in a narrow pane next to a call, without translation.
            try write(page(title: title, status: .recording, elapsed: 724, eventTitle: event,
                           rows: rows.map { ($0.0, nil) }, origin: origin, translation: LiveTranscriptTranslation()),
                      size: narrow, name: "2-narrow", scheme: scheme)
            // 3. A Mac with 8 GB: no live transcript.
            try write(page(title: "", status: .recording, elapsed: 65, origin: origin, liveTranscriptOff: true),
                      size: wide, name: "3-no-live-transcript", scheme: scheme)
            // 4. Paused, then saving.
            try write(page(title: title, status: .paused, elapsed: 3_725, rows: rows.map { ($0.0, nil) }, origin: origin),
                      size: wide, name: "4-paused", scheme: scheme)
            try write(page(title: title, status: .stopping, elapsed: 3_725, rows: rows.map { ($0.0, nil) }, origin: origin),
                      size: wide, name: "5-saving", scheme: scheme)
            // 6. The rows in the list.
            try write(
                VStack(alignment: .leading, spacing: 8) {
                    LiveRecordingRow(title: title, status: .recording, elapsed: 724)
                    LiveRecordingRow(title: "", status: .paused, elapsed: 3_725)
                    LiveRecordingRow(title: title, status: .stopping, elapsed: 0)
                }
                .padding(16)
                .background(Color.daisyBgSidebar),
                size: CGSize(width: 300, height: 170), name: "6-rows", scheme: scheme)
        }
    }
}
