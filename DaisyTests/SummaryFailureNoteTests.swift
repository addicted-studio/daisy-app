// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SummaryFailureNoteTests.swift
//  DaisyTests
//
//  A provider that can't write a meeting's language: a meeting that got
//  no summary for that reason keeps a note the banner can tell apart from
//  an ordinary failure (backlog 32 A-3, 19.10.2026). From the Apple
//  Intelligence language gate's tests; the gate went with Apple
//  Intelligence on 13.12.2026, and notes it left still read.
//

import Foundation
import Testing
@testable import Daisy

struct SummaryFailureNoteTests {
    @Test func theSentenceNamesTheLanguage() {
        #expect(SummaryProviderError.cannotWritePhrase(provider: "Apple Intelligence", languageCode: "ru")
                == "Apple Intelligence doesn't write in Russian yet.")
        #expect(SummaryProviderError.cannotWritePhrase(provider: "Apple Intelligence", languageCode: "ru-RU")
                == "Apple Intelligence doesn't write in Russian yet.")
        #expect(SummaryProviderError.cannotWritePhrase(provider: "Apple Intelligence", languageCode: nil)
                == "Apple Intelligence doesn't write in this language yet.")
        #expect(SummaryProviderError.cannotWritePhrase(provider: "Apple Intelligence", languageCode: "kk")
                == "Apple Intelligence doesn't write in Kazakh yet.")
    }

    @Test func theProviderErrorCarriesTheCause() {
        let error = SummaryProviderError.unsupportedLanguage(provider: "Apple Intelligence", languageCode: "ru")
        #expect(error.localizedDescription
                == "Apple Intelligence doesn't write in Russian yet. Choose another provider in Settings → Meetings → Summaries, commands and fixes.")
        #expect(SummaryFailureCause.of(error) == .unsupportedLanguage(languageCode: "ru"))
        #expect(SummaryFailureCause.of(SummaryProviderError.transcriptTooShort) == nil)
        #expect(SummaryFailureCause.of(CancellationError()) == nil)
    }

    @Test func theNoteKeepsTheCauseAndReadsOldNotes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("summary-failure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        SummaryFailureNote.write(
            message: "Apple Intelligence doesn't write in Russian yet.",
            provider: "Apple Intelligence",
            cause: .unsupportedLanguage(languageCode: "ru"),
            in: directory
        )
        let note = try #require(SummaryFailureNote.read(in: directory))
        #expect(note.cause == .unsupportedLanguage(languageCode: "ru"))
        #expect(note.languageSentence == "Apple Intelligence doesn't write in Russian yet.")

        // An ordinary failure, and a note from before the field existed:
        // no cause, no language sentence — the banner keeps Try again.
        SummaryFailureNote.write(message: "HTTP 500", provider: "Anthropic", in: directory)
        let plain = try #require(SummaryFailureNote.read(in: directory))
        #expect(plain.cause == nil)
        #expect(plain.languageSentence == nil)

        let old = #"{"message":"it doesn't write in Russian yet.","provider":"Apple Intelligence","date":"2026-10-07T10:00:00Z"}"#
        try Data(old.utf8).write(to: directory.appendingPathComponent(SummaryFailureNote.fileName))
        let legacy = try #require(SummaryFailureNote.read(in: directory))
        #expect(legacy.cause == nil)
        #expect(legacy.message == "it doesn't write in Russian yet.")
    }
}
