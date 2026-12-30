// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SearchRepeatTests.swift
//  DaisyTests
//
//  One render of the Library asks `SessionStore.sessionsMatching` the
//  same question for the list, the empty state, the selection bar and
//  every row's context menu. The store keeps the last answer; these
//  lock that the kept answer is the right one and never outlives the
//  sessions it was computed from.
//

import Foundation
import Testing
@testable import Daisy

@MainActor
@Suite("Search: repeated questions")
struct SearchRepeatTests {
    private static func session(_ id: String, title: String, body: String, in root: URL) throws -> StoredSession {
        let dir = root.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text = ["---", "title: \"\(title)\"", "started: 2026-11-30T15:00:13Z", "daisy_kind: recording", "---", "", body]
            .joined(separator: "\n")
        try text.write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        return try #require(SessionStore.parseSession(at: dir))
    }

    private static func withRoot(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("search-repeat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    @Test("The same question twice gives the same, correct answer")
    func sameQuestionTwice() throws {
        try Self.withRoot { root in
            let all = [
                try Self.session("a", title: "Планёрка", body: "Привет, обсудим бюджет.", in: root),
                try Self.session("b", title: "Созвон", body: "Сроки и пятница.", in: root),
                try Self.session("c", title: "Бюджет на год", body: "Цифры.", in: root),
            ]
            let store = SessionStore(sessionsForTesting: all)
            let expected = all.filter { $0.matches(query: "бюджет") }.map(\.id)
            #expect(expected == ["a", "c"])
            #expect(store.sessionsMatching("бюджет", in: all).map(\.id) == expected)
            #expect(store.sessionsMatching("бюджет", in: all).map(\.id) == expected)
            // Spaces around the query are not part of it.
            #expect(store.sessionsMatching("  бюджет ", in: all).map(\.id) == expected)
        }
    }

    @Test("Another list or another query is searched anew")
    func anotherPoolOrQuery() throws {
        try Self.withRoot { root in
            let all = [
                try Self.session("a", title: "Планёрка", body: "Привет, обсудим бюджет.", in: root),
                try Self.session("b", title: "Созвон", body: "Сроки и пятница.", in: root),
                try Self.session("c", title: "Бюджет на год", body: "Цифры.", in: root),
            ]
            let store = SessionStore(sessionsForTesting: all)
            #expect(store.sessionsMatching("бюджет", in: all).map(\.id) == ["a", "c"])
            // A project or tag filter narrows the list under the same query.
            #expect(store.sessionsMatching("бюджет", in: [all[1], all[2]]).map(\.id) == ["c"])
            #expect(store.sessionsMatching("бюджет", in: all).map(\.id) == ["a", "c"])
            #expect(store.sessionsMatching("пятница", in: all).map(\.id) == ["b"])
            #expect(store.sessionsMatching("бюджет", in: all).map(\.id) == ["a", "c"])
        }
    }

    @Test("A changed session is never answered from before the change")
    func changedSessions() throws {
        try Self.withRoot { root in
            let before = [
                try Self.session("a", title: "Планёрка", body: "Привет.", in: root),
                try Self.session("b", title: "Созвон", body: "Сроки.", in: root),
            ]
            let store = SessionStore(sessionsForTesting: before)
            #expect(store.sessionsMatching("бюджет", in: before).isEmpty)
            // Same ids, new text: a rename or a finished transcript.
            let after = [
                try Self.session("a", title: "Планёрка", body: "Привет.", in: root),
                try Self.session("b", title: "Бюджет", body: "Сроки.", in: root),
            ]
            store.setSessionsForTesting(after)
            let hits = store.sessionsMatching("бюджет", in: after)
            #expect(hits.map(\.id) == ["b"])
            #expect(hits.first?.title == "Бюджет")
        }
    }
}
