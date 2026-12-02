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
}
