// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SubscriptionUsageTests.swift
//  DaisyTests
//
//  «Использовано по подписке» (20.12.2026): the server's answer becomes
//  the block's lines; a part the server left out is not shown; a server
//  without the route shows no block; a failed network keeps the last
//  answer until its day ends; another account never sees it. The stub
//  server of the cloud tests; invented data only.
//

import Foundation
import Testing
@testable import Daisy

nonisolated private let usageAnswer = """
{"resets":{"day":"2027-01-16T00:00:00.000Z","month":"2027-02-01T00:00:00.000Z"},
 "transcription":{"month":{"usedSeconds":9000,"limitSeconds":72000}},
 "dictation":{"day":{"usedSeconds":40,"limitSeconds":7200},"month":{"usedSeconds":5400,"limitSeconds":108000}},
 "ai":{"day":{"used":0.25},"month":{"used":0.004}}}
"""

nonisolated private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

@Suite("Subscription usage: the answer and the lines")
struct SubscriptionUsageCopyTests {
    private let english = Locale(identifier: "en_US")

    private func parsed(_ text: String) -> SubscriptionUsage? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]).flatMap(SubscriptionUsage.init(json:))
    }

    @Test func theAnswerIsReadWhole() throws {
        let usage = try #require(parsed(usageAnswer))
        #expect(usage == SubscriptionUsage(
            transcriptionMonth: .init(usedSeconds: 9_000, limitSeconds: 72_000),
            dictationDay: .init(usedSeconds: 40, limitSeconds: 7_200),
            dictationMonth: .init(usedSeconds: 5_400, limitSeconds: 108_000),
            aiDay: 0.25, aiMonth: 0.004,
            resetsDay: date("2027-01-16T00:00:00Z"), resetsMonth: date("2027-02-01T00:00:00Z")))
        #expect(usage.transcriptionMonth?.fraction == 0.125)
    }

    @Test func whatTheServerLeftOutIsNotThere() throws {
        let usage = try #require(parsed(#"{"resets":{"day":"2027-01-16T00:00:00Z","month":"2027-02-01T00:00:00Z"},"ai":{"day":{"used":0.5},"month":{"used":2}}}"#))
        #expect(usage.transcriptionMonth == nil)
        #expect(usage.dictationDay == nil)
        #expect(usage.dictationMonth == nil)
        #expect(usage.aiDay == 0.5)
        // Never past the whole.
        #expect(usage.aiMonth == 1)
        #expect(!usage.isEmpty)
        #expect(try #require(parsed(#"{"resets":{"day":"2027-01-16T00:00:00Z","month":"2027-02-01T00:00:00Z"}}"#)).isEmpty)
    }

    @Test func anAnswerWithoutTheResetsOrWithBrokenNumbersIsNoAnswer() {
        #expect(parsed(#"{"transcription":{"month":{"usedSeconds":1,"limitSeconds":2}}}"#) == nil)
        #expect(parsed(#"{"resets":{"day":"soon","month":"later"}}"#) == nil)
        let broken = parsed(#"{"resets":{"day":"2027-01-16T00:00:00Z","month":"2027-02-01T00:00:00Z"},"transcription":{"month":{"usedSeconds":"many","limitSeconds":0}},"dictation":{"day":{"usedSeconds":-5,"limitSeconds":100}}}"#)
        #expect(broken?.transcriptionMonth == nil)
        #expect(broken?.dictationDay == .init(usedSeconds: 0, limitSeconds: 100))
    }

    @Test func timeReadsInMinutesUnderAnHourAndInHoursAfter() {
        #expect(SubscriptionUsageCopy.amount(seconds: 0, locale: english) == "0 min")
        // Ten seconds of dictation is not nothing.
        #expect(SubscriptionUsageCopy.amount(seconds: 10, locale: english) == "1 min")
        #expect(SubscriptionUsageCopy.amount(seconds: 3_599, locale: english) == "60 min")
        #expect(SubscriptionUsageCopy.amount(seconds: 3_600, locale: english) == "1 h")
        #expect(SubscriptionUsageCopy.amount(seconds: 9_000, locale: english) == "2.5 h")
        #expect(SubscriptionUsageCopy.amount(seconds: 72_000, locale: english) == "20 h")
        #expect(SubscriptionUsageCopy.amount(seconds: 9_000, locale: Locale(identifier: "ru_RU")).contains("2,5"))
    }

    @Test func theLinesSayHowMuchOfWhat() throws {
        let usage = try #require(parsed(usageAnswer))
        #expect(SubscriptionUsageCopy.month(try #require(usage.transcriptionMonth), locale: english) == "2.5 h of 20 h this month")
        #expect(SubscriptionUsageCopy.day(try #require(usage.dictationDay), locale: english) == "1 min of 2 h today")
        #expect(SubscriptionUsageCopy.month(try #require(usage.dictationMonth), locale: english) == "1.5 h of 30 h this month")
        #expect(SubscriptionUsageCopy.dayShare(0.25) == "25% of today's limit")
        // A share that is not zero never reads as zero.
        #expect(SubscriptionUsageCopy.monthShare(0.004) == "1% of this month's limit")
        #expect(SubscriptionUsageCopy.monthShare(0) == "0% of this month's limit")
        #expect(SubscriptionUsageCopy.dayShare(1) == "100% of today's limit")
    }

    @Test func theResetIsSaidInThePersonsTime() throws {
        let usage = try #require(parsed(usageAnswer))
        let manila = try #require(TimeZone(identifier: "Asia/Manila"))
        let line = SubscriptionUsageCopy.resets(usage, locale: english, timeZone: manila)
        #expect(line.contains("8:00"))
        #expect(line.contains("February 1"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(SubscriptionUsageCopy.resets(usage, locale: english, timeZone: losAngeles).contains("January 31"))
    }
}

extension CloudStubSuites {
@Suite("Subscription usage against the stub server", .serialized)
struct SubscriptionUsageStoreTests {
    private func client(token: String? = "session-token") -> CloudTranscriptionClient {
        CloudTranscriptionClient(base: URL(string: "https://cloud.test/v1")!, session: CloudServerStub.session(), token: { token })
    }
    private let now = date("2027-01-15T10:00:00Z")

    @Test func theRouteIsAskedWithTheSession() async throws {
        CloudServerStub.reset(["GET /v1/usage": (200, usageAnswer)])
        let usage = try await client().usage()
        #expect(usage.dictationMonth == .init(usedSeconds: 5_400, limitSeconds: 108_000))
        #expect(CloudServerStub.requests.map { "\($0.method) \($0.path)" } == ["GET /v1/usage"])
        #expect(CloudServerStub.requests.first?.auth == "Bearer session-token")
    }

    @MainActor @Test func theAnswerIsShownToItsAccountOnlyAndKeptForAMinute() async {
        CloudServerStub.reset(["GET /v1/usage": (200, usageAnswer)])
        let store = SubscriptionUsageStore()
        await store.refresh(using: client(), account: "anna", now: now)
        #expect(store.shown(for: "anna", now: now)?.aiDay == 0.25)
        #expect(store.shown(for: "boris", now: now) == nil)
        #expect(store.shown(for: nil, now: now) == nil)

        // Within the minute the server is not asked again.
        await store.refresh(using: client(), account: "anna", now: now.addingTimeInterval(30))
        #expect(CloudServerStub.requests.count == 1)
        await store.refresh(using: client(), account: "anna", now: now.addingTimeInterval(61))
        #expect(CloudServerStub.requests.count == 2)

        // Another account: the old answer goes before the new one comes.
        CloudServerStub.reset(["GET /v1/usage": (402, #"{"error":"subscription_required"}"#)])
        await store.refresh(using: client(), account: "boris", now: now.addingTimeInterval(62))
        #expect(CloudServerStub.requests.count == 1)
        #expect(store.shown(for: "boris", now: now) == nil)
        #expect(store.shown(for: "anna", now: now) == nil)
    }

    @MainActor @Test func aServerWithoutTheRouteShowsNoBlock() async {
        CloudServerStub.reset([:])
        let store = SubscriptionUsageStore()
        await store.refresh(using: client(), account: "anna", now: now)
        #expect(store.shown(for: "anna", now: now) == nil)
        // And is not asked again at once.
        await store.refresh(using: client(), account: "anna", now: now.addingTimeInterval(5))
        #expect(CloudServerStub.requests.count == 1)
    }

    @MainActor @Test func aFailedServerKeepsTheLastAnswerUntilItsDayEnds() async {
        CloudServerStub.reset(["GET /v1/usage": (200, usageAnswer)])
        let store = SubscriptionUsageStore()
        await store.refresh(using: client(), account: "anna", now: now)
        CloudServerStub.reset(["GET /v1/usage": (503, #"{"error":"unavailable"}"#)])
        let later = now.addingTimeInterval(600)
        await store.refresh(using: client(), account: "anna", now: later)
        #expect(CloudServerStub.requests.count == 1)
        #expect(store.shown(for: "anna", now: later)?.transcriptionMonth?.usedSeconds == 9_000)
        // The day it was about is over: yesterday's count is not today's.
        #expect(store.shown(for: "anna", now: date("2027-01-16T00:00:01Z")) == nil)

        // No session for a moment: the last answer still stays.
        await store.refresh(using: client(token: nil), account: "anna", now: later.addingTimeInterval(120))
        #expect(store.shown(for: "anna", now: later)?.aiDay == 0.25)
    }

    @MainActor @Test func anAnswerWithNothingInItShowsNoBlock() async {
        CloudServerStub.reset(["GET /v1/usage": (200, #"{"resets":{"day":"2027-01-16T00:00:00Z","month":"2027-02-01T00:00:00Z"}}"#)])
        let store = SubscriptionUsageStore()
        await store.refresh(using: client(), account: "anna", now: now)
        #expect(store.shown(for: "anna", now: now) == nil)
    }
}
}
