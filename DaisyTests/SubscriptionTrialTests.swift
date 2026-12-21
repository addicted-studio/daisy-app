// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SubscriptionTrialTests.swift
//  DaisyTests
//
//  The subscription's three-day trial (21.12.2026): the server's refusals
//  `trial_limit` and `trial_paused` have their own words and never read as
//  «the service is busy»; the offer is said only when the server makes it;
//  the note about this Mac taking over is said once per trial; «start
//  paying now» leads to the store's page. Invented data only.
//

import DaisyCore
import Foundation
import Testing
@testable import Daisy

@Suite("The subscription's trial: refusals, the offer, the note")
struct SubscriptionTrialTests {
    private let english = Locale(identifier: "en_US")
    private let utc = TimeZone(identifier: "UTC")!

    private func status(_ json: [String: Any]) -> DaisySubscriptionStatus? { DaisySubscriptionStatus.parse(json) }

    // MARK: Refusals

    @Test func theServersTrialRefusalsHaveTheirOwnErrors() {
        #expect(DaisySubscriptionError.from(status: 429, body: #"{"error":"trial_limit","trial":{"endsAt":null,"ai":{"used":1}}}"#) == .trialLimit)
        #expect(DaisySubscriptionError.from(status: 503, body: #"{"error":"trial_paused"}"#) == .trialPaused)
        // The codes only with their own statuses; anything else is as before.
        #expect(DaisySubscriptionError.from(status: 503, body: #"{"error":"trial_limit"}"#) == .busy)
        #expect(DaisySubscriptionError.from(status: 429, body: #"{"error":"trial_paused"}"#) == .busy)
        #expect(DaisySubscriptionError.from(status: 429, body: #"{"error":"monthly_limit"}"#) == .monthlyLimit)
    }

    @Test func theLimitSaysWhatHappenedAndWhatToDoAndIsNotBusy() throws {
        let limit = try #require(DaisySubscriptionError.trialLimit.errorDescription)
        #expect(limit == "The trial's limit is used up. The transcript is safe; start paying to get the summary")
        #expect(limit.hasPrefix(SubscriptionTrialCopy.limitReached))
        let paused = try #require(DaisySubscriptionError.trialPaused.errorDescription)
        #expect(paused == "Daisy can't do this right now. The transcript is safe; try again later")
        let busy = try #require(DaisySubscriptionError.busy.errorDescription)
        #expect(limit != busy && paused != busy)
        for text in [limit, paused] {
            #expect(!text.lowercased().contains("busy"))
            #expect(!text.hasSuffix(".") && !text.contains("!"))
        }
    }

    @Test func theLimitLeavesDictationAsRecognizedAndIsHeldLikeTheOthers() {
        #expect(DictationCleanup.outcome(for: DaisySubscriptionError.trialLimit) == .skipped(.trialLimit))
        // Nothing the person did, and it passes: counted as a failure.
        #expect(DictationCleanup.outcome(for: DaisySubscriptionError.trialPaused) == .failed)
        #expect(SubscriptionTrialCopy.cleanupLimit == "The trial's limit is used up, so dictation is inserted as recognized")
    }

    @Test func aSummaryRefusedByTheLimitOffersToPayNotToTryAgain() {
        #expect(SummaryFailureCause.of(DaisySubscriptionError.trialLimit) == .trialLimit)
        #expect(SummaryFailureCause.of(DaisySubscriptionError.trialPaused) == nil)
        #expect(SummaryFailureCause.of(DaisySubscriptionError.monthlyLimit) == nil)
    }

    @Test func aNoteWithTheTrialCauseSurvivesTheDisk() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("trial-note-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let written = SummaryFailureNote.write(message: SubscriptionTrialCopy.summaryLimit, provider: "Daisy", cause: .trialLimit, in: directory)
        let read = try #require(SummaryFailureNote.read(in: directory))
        #expect(read.cause == .trialLimit)
        #expect(read.message == written.message)
        #expect(read.languageSentence == nil)
    }

    @Test func onlyTheTrialsOwnRefusalOfAudioIsTheLimit() {
        #expect(SubscriptionTrialNotice.isTrialLimit(CloudTranscriptionError.refused(status: 429, code: "trial_limit")))
        #expect(!SubscriptionTrialNotice.isTrialLimit(CloudTranscriptionError.refused(status: 503, code: "trial_paused")))
        #expect(!SubscriptionTrialNotice.isTrialLimit(CloudTranscriptionError.refused(status: 429, code: "monthly_limit")))
        #expect(!SubscriptionTrialNotice.isTrialLimit(CloudTranscriptionError.unreachable))
        // The cloud pass's word for the log names the code, never a text.
        #expect(CloudFinalPass.reason(CloudTranscriptionError.refused(status: 429, code: "trial_limit")) == "refused 429 trial_limit")
    }

    // MARK: Said once

    @Test func theNoteAboutThisMacIsSaidOncePerTrialAndFeature() throws {
        let name = "trial-notice-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let ends = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(SubscriptionTrialNotice.firstTime(.transcription, account: "a1", trialEnds: ends, defaults: defaults))
        #expect(!SubscriptionTrialNotice.firstTime(.transcription, account: "a1", trialEnds: ends, defaults: defaults))
        // Dictation has its own first time.
        #expect(SubscriptionTrialNotice.firstTime(.dictation, account: "a1", trialEnds: ends, defaults: defaults))
        #expect(!SubscriptionTrialNotice.firstTime(.dictation, account: "a1", trialEnds: ends, defaults: defaults))
        // Another account on this Mac is told too.
        #expect(SubscriptionTrialNotice.firstTime(.transcription, account: "a2", trialEnds: ends, defaults: defaults))
        // An end the store didn't tell: still once.
        #expect(SubscriptionTrialNotice.firstTime(.dictation, account: "a3", trialEnds: nil, defaults: defaults))
        #expect(!SubscriptionTrialNotice.firstTime(.dictation, account: "a3", trialEnds: nil, defaults: defaults))
    }

    @Test func theNoteSaysWhyAndNamesNoCompany() {
        let lines = [SubscriptionTrialNotice.message(.transcription), SubscriptionTrialNotice.message(.dictation)]
        #expect(lines[0] == "The trial's limit is used up, so this Mac transcribes the meeting")
        #expect(lines[1] == "The trial's limit is used up, so this Mac recognizes your dictation")
        let everyLine = lines + [SubscriptionTrialCopy.summaryLimit, SubscriptionTrialCopy.summaryPaused, SubscriptionTrialCopy.cleanupLimit,
                                 SubscriptionTrialCopy.usedTitle, SubscriptionTrialCopy.startPaying, SubscriptionTrialCopy.limitReached]
        for line in everyLine {
            for company in ["Whop", "Deepgram", "Anthropic", "Soniox", "AssemblyAI", "OpenAI", "Apple"] {
                #expect(!line.contains(company), "\(line)")
            }
            #expect(!line.hasSuffix("."))
        }
    }

    // MARK: The offer

    @Test func theOfferIsSaidOnlyWhenTheServerMakesItForThatPlan() throws {
        let offered = status(["active": false, "sources": [], "trialRemaining": 3, "trialOffer": ["days": 3, "plans": ["month"]]])
        let line = try #require(SubscriptionTrial.offerLine(for: .month, status: offered))
        #expect(line == "3-day trial, then \(DaisyAccountStore.Plan.month.priceLine)")
        // Not on a plan the server left out, not without the offer, not
        // before the status is read, not for a subscriber.
        #expect(SubscriptionTrial.offerLine(for: .year, status: offered) == nil)
        #expect(SubscriptionTrial.offerLine(for: .month, status: status(["active": false, "sources": [], "trialRemaining": 3])) == nil)
        #expect(SubscriptionTrial.offerLine(for: .month, status: nil) == nil)
        #expect(SubscriptionTrial.offerLine(for: .month, status: DaisySubscriptionStatus(
            active: true, sources: [], trialRemaining: 0, trialOffer: .init(days: 3, plans: ["month"]))) == nil)
    }

    @Test func theOfferNamesTheDaysTheServerGives() {
        #expect(SubscriptionTrialCopy.offer(days: 1, priceLine: "$7.99 a month") == "1-day trial, then $7.99 a month")
        #expect(SubscriptionTrialCopy.offer(days: 7, priceLine: "$59.99 a year") == "7-day trial, then $59.99 a year")
    }

    // MARK: The rows

    @Test func theStatusLineNamesTheDayTheTrialEnds() {
        let ends = ISO8601DateFormatter().date(from: "2026-12-24T09:00:00Z")
        #expect(SubscriptionTrialCopy.until(ends, locale: english, timeZone: utc) == "Trial until December 24")
        #expect(SubscriptionTrialCopy.until(nil) == "Trial")
    }

    @Test func theCountsAreForTheWholeTrial() {
        #expect(SubscriptionTrialCopy.amount(.init(usedSeconds: 1_800, limitSeconds: 10_800), locale: english) == "30 min of 3 h")
        #expect(SubscriptionTrialCopy.share(0.25) == "25% of the limit")
        // A share that is not nothing never reads as 0%.
        #expect(SubscriptionTrialCopy.share(0.001) == "1% of the limit")
    }

    @Test func theLimitIsReachedWhenAnyCountIsFull() {
        typealias Trial = DaisySubscriptionStatus.Trial
        #expect(!SubscriptionTrial.limitReached(Trial(endsAt: nil)))
        #expect(!SubscriptionTrial.limitReached(Trial(endsAt: nil, transcription: .init(usedSeconds: 10, limitSeconds: 100), aiUsed: 0.99)))
        #expect(SubscriptionTrial.limitReached(Trial(endsAt: nil, dictation: .init(usedSeconds: 3_700, limitSeconds: 3_600))))
        #expect(SubscriptionTrial.limitReached(Trial(endsAt: nil, aiUsed: 1)))
    }

    // MARK: Start paying

    @Test func startPayingOpensTheStoresPageOrTheSettingsRow() throws {
        let manage = try #require(URL(string: "https://example.com/billing/manage/"))
        let onTrial = DaisySubscriptionStatus(active: true, sources: [
            .init(kind: .web, renewsAt: nil, willRenew: true, manageURL: manage),
        ], trialRemaining: 0, trial: .init(endsAt: nil))
        #expect(SubscriptionTrial.payTarget(onTrial) == .manage(manage))
        #expect(SubscriptionTrial.payTarget(DaisySubscriptionStatus(active: true, sources: [], trialRemaining: 0)) == .settings)
        #expect(SubscriptionTrial.payTarget(nil) == .settings)
    }

    // MARK: Both languages

    @Test func everyTrialLineIsInTheCatalogInRussian() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Daisy/CloudTranscription.xcstrings")
        let catalog = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: [String: Any]])
        let keys = [
            "Trial", "Trial until %@", "%1$@ of %2$@", "%lld%% of the limit", "Used in the trial",
            "The trial's limit is used up", "Start paying now",
            "The trial's limit is used up. The transcript is safe; start paying to get the summary",
            "Daisy can't do this right now. The transcript is safe; try again later",
            "The trial's limit is used up, so this Mac transcribes the meeting",
            "The trial's limit is used up, so this Mac recognizes your dictation",
            "The trial's limit is used up, so dictation is inserted as recognized",
        ]
        for key in keys {
            let russian = (((strings[key]?["localizations"] as? [String: Any])?["ru"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
            let text = try #require(russian, "\(key) has no Russian")
            #expect(!text.isEmpty && !text.hasSuffix(".") && !text.contains("!"))
        }
        #expect(((strings["The trial's limit is used up"]?["localizations"] as? [String: Any])?["ru"] as? [String: Any])?["stringUnit"]
            .flatMap { ($0 as? [String: Any])?["value"] as? String } == "Лимит пробного периода исчерпан")
        // The offer counts days: one, a few, many.
        let plural = (((strings["%lld-day trial, then %@"]?["localizations"] as? [String: Any])?["ru"] as? [String: Any])?["variations"] as? [String: Any])?["plural"] as? [String: Any]
        #expect(Set(try #require(plural).keys) == ["one", "few", "many", "other"])
        let few = ((plural?["few"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        #expect(few == "Пробный период %lld дня, затем %@")
    }
}
