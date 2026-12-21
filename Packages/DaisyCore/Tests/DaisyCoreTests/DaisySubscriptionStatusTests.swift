// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DaisySubscriptionStatusTests.swift
//  DaisyCoreTests
//
//  GET /v1/subscription as both apps read it (02.12).
//

import DaisyCore
import Foundation
import Testing

@Suite("The subscription's status")
struct DaisySubscriptionStatusTests {
    @Test func everySourceTheServerNamesIsRead() throws {
        let status = try #require(DaisySubscriptionStatus.parse([
            "active": true,
            "sources": [
                ["source": "appstore", "renewsAt": "2026-12-27T12:00:00.000Z", "manageUrl": "https://apps.apple.com/account/subscriptions"],
                ["source": "web", "renewsAt": "2026-12-20T12:00:00Z", "willRenew": false, "manageUrl": "https://whop.com/billing/manage/mber_x/"],
                ["source": "comp", "renewsAt": NSNull()],
            ],
            "trialRemaining": 0,
        ]))
        #expect(status.active)
        #expect(status.sources.map(\.kind) == [.appStore, .web, .comp])
        #expect(status.sources[0].renewsAt == ISO8601DateFormatter().date(from: "2026-12-27T12:00:00Z"))
        #expect(status.sources[1].willRenew == false)
        #expect(status.sources[1].manageURL?.host == "whop.com")
        #expect(status.sources[2].renewsAt == nil)
        #expect(status.sources[2].manageURL == nil)
        // The website's is the one to show, then the App Store's, a comp last.
        #expect(status.primary?.kind == .web)
    }

    @Test func aCompAloneIsTheOneShown() throws {
        let status = try #require(DaisySubscriptionStatus.parse([
            "active": true, "sources": [["source": "comp", "renewsAt": "2027-01-01T00:00:00.000Z", "willRenew": false]], "trialRemaining": 3,
        ]))
        #expect(status.primary?.kind == .comp)
        #expect(status.primary?.willRenew == false)
        #expect(status.trialRemaining == 3)
    }

    @Test func anUnknownSourceIsLeftOutButActiveStands() throws {
        let status = try #require(DaisySubscriptionStatus.parse([
            "active": true, "sources": [["source": "microsoft", "renewsAt": "2027-01-01T00:00:00Z"]], "trialRemaining": 0,
        ]))
        #expect(status.active)
        #expect(status.sources.isEmpty)
        #expect(status.primary == nil)
    }

    @Test func onlyHttpsManageLinksAndAWellFormedAnswer() throws {
        let status = try #require(DaisySubscriptionStatus.parse([
            "active": true, "sources": [["source": "web", "manageUrl": "javascript:alert(1)"]],
        ]))
        #expect(status.primary?.manageURL == nil)
        #expect(status.trialRemaining == 0)
        #expect(DaisySubscriptionStatus.parse(["sources": []]) == nil)
        #expect(DaisySubscriptionStatus.parse(nil) == nil)
        #expect(DaisySubscriptionStatus.parse(["active": false, "sources": [], "trialRemaining": -2])?.trialRemaining == 0)
    }

    @Test func itSurvivesBeingKept() throws {
        let status = DaisySubscriptionStatus(active: true, sources: [
            .init(kind: .web, renewsAt: Date(timeIntervalSince1970: 1_800_000_000), willRenew: true,
                  manageURL: URL(string: "https://whop.com/billing/manage/")),
            .init(kind: .comp, renewsAt: nil, willRenew: nil, manageURL: nil),
        ], trialRemaining: 0)
        let decoded = try JSONDecoder().decode(DaisySubscriptionStatus.self, from: JSONEncoder().encode(status))
        #expect(decoded == status)
    }

    // MARK: The three-day trial (21.12)

    @Test func aTrialIsReadWithItsEndAndWhatIsUsed() throws {
        let status = try #require(DaisySubscriptionStatus.parse([
            "active": true,
            "sources": [["source": "web", "renewsAt": "2026-12-24T09:00:00.000Z", "trial": true, "trialEndsAt": "2026-12-24T09:00:00.000Z"]],
            "trialRemaining": 0,
            "trial": [
                "endsAt": "2026-12-24T09:00:00.000Z",
                "transcription": ["usedSeconds": 1800, "limitSeconds": 10800],
                "dictation": ["usedSeconds": 3600, "limitSeconds": 3600],
                "ai": ["used": 0.25],
                "chat": ["usedToday": 2, "limitPerDay": 20],
            ],
        ]))
        let trial = try #require(status.trial)
        #expect(trial.endsAt == ISO8601DateFormatter().date(from: "2026-12-24T09:00:00Z"))
        #expect(trial.transcription == .init(usedSeconds: 1800, limitSeconds: 10800))
        #expect(trial.transcription?.fraction == 1800.0 / 10800.0)
        #expect(trial.dictation?.fraction == 1)
        #expect(trial.aiUsed == 0.25)
        #expect(trial.chat == .init(usedToday: 2, limitPerDay: 20))
        #expect(status.trialOffer == nil)
    }

    @Test func aTrialWithoutAnEndOrCountsIsStillATrial() throws {
        let status = try #require(DaisySubscriptionStatus.parse([
            "active": true, "sources": [["source": "appstore"]], "trialRemaining": 0,
            "trial": ["endsAt": NSNull(), "transcription": ["usedSeconds": 5, "limitSeconds": 0], "ai": ["used": 7]],
        ]))
        let trial = try #require(status.trial)
        #expect(trial.endsAt == nil)
        // A limit of nothing is no meter; a share is held to 0…1.
        #expect(trial.transcription == nil)
        #expect(trial.dictation == nil)
        #expect(trial.aiUsed == 1)
        #expect(trial.chat == nil)
    }

    @Test func noTrialBlockMeansAPaidSubscription() throws {
        let status = try #require(DaisySubscriptionStatus.parse([
            "active": true, "sources": [["source": "web", "renewsAt": "2027-01-01T00:00:00Z"]], "trialRemaining": 0,
        ]))
        #expect(status.trial == nil)
        #expect(status.trialOffer == nil)
        // A trial block on an account that isn't subscribed is not a trial.
        #expect(DaisySubscriptionStatus.parse(["active": false, "sources": [], "trial": ["endsAt": NSNull()]])?.trial == nil)
    }

    @Test func theOfferIsReadOnlyWhenTheServerMakesIt() throws {
        let offered = try #require(DaisySubscriptionStatus.parse([
            "active": false, "sources": [], "trialRemaining": 3, "trialOffer": ["days": 3, "plans": ["month", "year"]],
        ]))
        #expect(offered.trialOffer == .init(days: 3, plans: ["month", "year"]))
        #expect(DaisySubscriptionStatus.parse(["active": false, "sources": [], "trialRemaining": 3])?.trialOffer == nil)
        // Nothing to offer: no days, no plans, or a subscriber.
        #expect(DaisySubscriptionStatus.parse(["active": false, "sources": [], "trialOffer": ["days": 0, "plans": ["month"]]])?.trialOffer == nil)
        #expect(DaisySubscriptionStatus.parse(["active": false, "sources": [], "trialOffer": ["days": 3, "plans": [String]()]])?.trialOffer == nil)
        #expect(DaisySubscriptionStatus.parse(["active": false, "sources": [], "trialOffer": ["days": true, "plans": ["month"]]])?.trialOffer == nil)
        #expect(DaisySubscriptionStatus.parse(["active": true, "sources": [], "trialOffer": ["days": 3, "plans": ["month"]]])?.trialOffer == nil)
    }

    @Test func aTrialSurvivesBeingKeptAndAnOlderAnswerStillReads() throws {
        let status = DaisySubscriptionStatus(active: true, sources: [], trialRemaining: 0,
                                             trial: .init(endsAt: Date(timeIntervalSince1970: 1_800_000_000),
                                                          transcription: .init(usedSeconds: 60, limitSeconds: 10800), aiUsed: 0.5))
        #expect(try JSONDecoder().decode(DaisySubscriptionStatus.self, from: JSONEncoder().encode(status)) == status)
        // What a build before the trial kept between launches.
        let old = Data(#"{"active":false,"sources":[],"trialRemaining":2}"#.utf8)
        #expect(try JSONDecoder().decode(DaisySubscriptionStatus.self, from: old)
                == DaisySubscriptionStatus(active: false, sources: [], trialRemaining: 2))
    }
}
