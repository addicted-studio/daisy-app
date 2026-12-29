// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SessionBlocksLookTests.swift
//  DaisyTests
//
//  A way to look at a stored meeting's blocks without a meeting: a short
//  transcript, the speakers to name, a follow-up that wasn't written,
//  drawn into PNG files. Does nothing in a normal run — only with a
//  folder to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -testLanguage ru -testRegion RU -only-testing:DaisyTests/SessionBlocksLookTests
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

@Suite("Session blocks look")
@MainActor
struct SessionBlocksLookTests {
    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private var language: String { Locale.current.language.languageCode?.identifier ?? "en" }

    private func write(_ view: some View, size: CGSize, name: String) throws {
        guard let directory = outputDirectory else { return }
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
            .background(Color.daisyBgPrimary).environment(\.colorScheme, .light))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("session-blocks-\(name)-\(language).png"))
    }

    private func session(id: String, transcript: String, attendees: [String], followUp: String) throws -> StoredSession {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("daisy-look-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("transcript.md")
        let text = "# Sync\n\n> recorded 28 Dec · 2 min\n\n## Transcript\n\n" + transcript
        try text.write(to: url, atomically: true, encoding: .utf8)
        return StoredSession(
            id: id, directoryURL: root, title: "Sync",
            startedAt: Date(timeIntervalSince1970: 1_798_455_840), durationSec: 109, locale: "auto",
            transcriptPreview: "", transcriptText: text, hasMicAudio: false, hasSystemAudio: false,
            screenshotURLs: [], screenshotOffsets: [:], screenshotHighlights: [],
            summary: MeetingSummary(summary: "A short talk about maps.", sections: [],
                                    actionItems: ["Check the map text"], clientFollowUp: followUp),
            transcriptURL: url, folderSlug: "inbox", kind: .recording, tag: "", meetingAttendees: attendees,
            meetingAttendeeEmails: [], linkedEventTitle: attendees.isEmpty ? nil : "Sync", meetingPreparation: nil,
            planAnalysis: nil, planAnalysisError: nil, speakerMap: [:], speakerCentroidIDs: [],
            systemAudioStatus: "off", kindKnown: true)
    }

    private func draw(_ session: StoredSession, tab: SessionBlockTab, height: CGFloat, name: String) throws {
        UserDefaults.standard.set(tab.rawValue, forKey: "daisy.session.detail.tab")
        try write(SessionDetailView(initialSession: session), size: CGSize(width: 900, height: height), name: name)
    }

    @Test func drawTheBlocks() throws {
        guard outputDirectory != nil else { return }
        let stored = UserDefaults.standard.string(forKey: "daisy.session.detail.tab")
        defer { UserDefaults.standard.set(stored, forKey: "daisy.session.detail.tab") }
        let short = (1...6).map { "**[0:\(10 + $0 * 2) · You]** Line number \($0) of a short talk." }.joined(separator: "\n\n")
        let first = try session(id: "short", transcript: short, attendees: [], followUp: "")
        try draw(first, tab: .summary, height: 600, name: "1-summary")
        try draw(first, tab: .followUp, height: 600, name: "2-no-follow-up")
        try draw(first, tab: .transcript, height: 600, name: "3-short-transcript")
        try draw(first, tab: .audio, height: 600, name: "4-audio")

        let speakers = (1...8).map { "**[0:\(10 + $0 * 3) · Remote \(["A", "B", "C"][$0 % 3])]** What speaker said, line \($0)." }
            .joined(separator: "\n\n")
        try draw(session(id: "speakers", transcript: speakers, attendees: ["Kostya", "Liza"], followUp: "Hi, here is what we agreed."),
                 tab: .transcript, height: 900, name: "5-speakers")

        let long = (1...120).map { "**[\($0 / 6):\(String(format: "%02d", $0 % 6 * 10)) · You]** A longer talk, line \($0)." }
            .joined(separator: "\n\n")
        try draw(session(id: "long", transcript: long, attendees: [], followUp: "Hi."), tab: .transcript, height: 1_000, name: "6-long-transcript")
        try draw(session(id: "silent", transcript: "_No speech detected._\n", attendees: [], followUp: "Hi."),
                 tab: .transcript, height: 500, name: "7-no-speech")
    }
}
