// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SubscriptionTrial.swift
//  Daisy
//
//  The subscription's three-day trial (Egor 21.12: «давай пробный 3 дня»).
//  The server decides everything (daisy-api src/subtrial.ts): who may
//  start a trial (`trialOffer` in GET /v1/subscription), when it ends and
//  what is used of its own, smaller limits (`trial` there), and it refuses
//  with `trial_limit` (429) or `trial_paused` (503). This file is the
//  Mac's side of that: the words, the rows in Settings, the one-time note
//  when a limit sends the work back to this Mac, and where «start paying
//  now» leads.
//
//  Not the three free summaries of an account without a subscription
//  (`trialRemaining`): those are older and stay as they are.
//
//  The strings live in CloudTranscription.xcstrings with the usage block's.
//

import AppKit
import DaisyCore
import SwiftUI

// MARK: - The words

nonisolated enum SubscriptionTrialCopy {
    /// «Trial until December 24»; without a date when the store
    /// didn't say when it ends.
    static func until(_ date: Date?, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        guard let date else { return CloudCopy.text("Trial") }
        var style = Date.FormatStyle(locale: locale).day().month(.wide)
        style.timeZone = timeZone
        return String(format: CloudCopy.text("Trial until %@"), date.formatted(style))
    }

    /// «3-day trial, then $7.99 a month». The days are the server's.
    static func offer(days: Int, priceLine: String) -> String {
        CloudCopy.text("\(days)-day trial, then \(priceLine)")
    }

    /// «3-day trial», where the price stands on a line of its own (the
    /// tour's «В облаке» card).
    static func days(_ days: Int) -> String {
        CloudCopy.text("\(days)-day trial")
    }

    /// «30 min of 3 h»: the trial's counts are for all of it, so no
    /// «today» and no «this month».
    static func amount(_ meter: DaisySubscriptionStatus.Trial.Meter, locale: Locale = .current) -> String {
        String(format: CloudCopy.text("%1$@ of %2$@"),
               SubscriptionUsageCopy.amount(seconds: meter.usedSeconds, locale: locale),
               SubscriptionUsageCopy.amount(seconds: meter.limitSeconds, locale: locale))
    }

    static func share(_ share: Double) -> String {
        String(format: CloudCopy.text("%lld%% of the limit"), SubscriptionUsageCopy.percent(share))
    }

    static var usedTitle: String { CloudCopy.text("Used in the trial") }
    static var limitReached: String { CloudCopy.text("The trial's limit is used up") }
    static var startPaying: String { CloudCopy.text("Start paying now") }

    /// The summary's refusals, worded as its other ones are.
    static var summaryLimit: String {
        CloudCopy.text("The trial's limit is used up. The transcript is safe; start paying to get the summary")
    }
    static var summaryPaused: String {
        CloudCopy.text("Daisy can't do this right now. The transcript is safe; try again later")
    }

    /// Said once when a limit sends the work back to this Mac.
    static var transcriptionOnThisMac: String {
        CloudCopy.text("The trial's limit is used up, so this Mac transcribes the meeting")
    }
    static var dictationOnThisMac: String {
        CloudCopy.text("The trial's limit is used up, so this Mac recognizes your dictation")
    }
    /// The line under «Fix dictation by context» in Settings.
    static var cleanupLimit: String {
        CloudCopy.text("The trial's limit is used up, so dictation is inserted as recognized")
    }
}

// MARK: - The offer, the limit, the way to pay

nonisolated enum SubscriptionTrial {
    /// What goes beside a plan's price where the subscription is bought:
    /// only when the server offers this account a trial on that plan.
    static func offerLine(for plan: DaisyAccountStore.Plan, status: DaisySubscriptionStatus?) -> String? {
        guard let status, !status.active, let offer = status.trialOffer, offer.plans.contains(plan.rawValue) else { return nil }
        return SubscriptionTrialCopy.offer(days: offer.days, priceLine: plan.priceLine)
    }

    /// Any of the trial's counts is at its end.
    static func limitReached(_ trial: DaisySubscriptionStatus.Trial) -> Bool {
        [trial.transcription?.fraction, trial.dictation?.fraction, trial.aiUsed].contains { ($0 ?? 0) >= 1 }
    }

    nonisolated enum PayTarget: Equatable {
        /// The store's own page for this subscription.
        case manage(URL)
        /// No page known: the subscription's row in Settings.
        case settings
    }

    static func payTarget(_ status: DaisySubscriptionStatus?) -> PayTarget {
        status?.primary?.manageURL.map(PayTarget.manage) ?? .settings
    }

    @MainActor
    static func startPaying(store: DaisyAccountStore = .shared) {
        switch payTarget(store.subscription) {
        case .manage(let url): NSWorkspace.shared.open(url)
        case .settings: AppNavigation.shared.openInSettings(.ai, row: .daisySubscription)
        }
    }
}

// MARK: - Said once

/// Transcription and dictation go on without the cloud when the trial's
/// limit is used: this Mac does them. The person is told why once per
/// trial and per feature, never at every dictation.
nonisolated enum SubscriptionTrialNotice {
    nonisolated enum Feature: String, Sendable { case transcription, dictation }

    static func defaultsKey(_ feature: Feature) -> String { "subscriptionTrial.told.\(feature.rawValue)" }

    /// Whose trial it is: the account and the trial's end. Without an end
    /// the account alone, so it is still said once.
    static func mark(account: String?, trialEnds: Date?) -> String {
        "\(account ?? "-")|\(trialEnds.map { String(Int($0.timeIntervalSince1970)) } ?? "trial")"
    }

    /// True the first time for this feature in this trial, and records it.
    static func firstTime(_ feature: Feature, account: String?, trialEnds: Date?, defaults: UserDefaults = .standard) -> Bool {
        let mark = mark(account: account, trialEnds: trialEnds)
        guard defaults.string(forKey: defaultsKey(feature)) != mark else { return false }
        defaults.set(mark, forKey: defaultsKey(feature))
        return true
    }

    static func message(_ feature: Feature) -> String {
        switch feature {
        case .transcription: SubscriptionTrialCopy.transcriptionOnThisMac
        case .dictation: SubscriptionTrialCopy.dictationOnThisMac
        }
    }

    /// The server's refusal that means the trial's limit, not trouble.
    static func isTrialLimit(_ error: any Error) -> Bool {
        if case CloudTranscriptionError.refused(429, "trial_limit") = error { return true }
        return false
    }

    @MainActor
    static func tell(_ feature: Feature, store: DaisyAccountStore = .shared, defaults: UserDefaults = .standard) {
        guard !TestHost.isActive,
              firstTime(feature, account: store.account?.id, trialEnds: store.subscription?.trial?.endsAt, defaults: defaults) else { return }
        ToastCenter.shared.showAction(message(feature), actionLabel: SubscriptionTrialCopy.startPaying,
                                      style: .warning, duration: .seconds(15)) {
            SubscriptionTrial.startPaying(store: store)
        }
    }
}

// MARK: - The rows

/// «Used in the trial» in Settings, where a paying subscriber sees «Used
/// on the subscription»: the same bars, counted over the whole trial.
struct SubscriptionTrialRows: View {
    let trial: DaisySubscriptionStatus.Trial
    @Bindable var store: DaisyAccountStore

    var body: some View {
        let reached = SubscriptionTrial.limitReached(trial)
        if trial.transcription != nil || trial.dictation != nil || trial.aiUsed != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text(SubscriptionTrialCopy.usedTitle)
                if let meter = trial.transcription {
                    SubscriptionUsageRows.meter(CloudCopy.text("Cloud transcription"), SubscriptionTrialCopy.amount(meter), meter.fraction)
                }
                if let meter = trial.dictation {
                    SubscriptionUsageRows.meter(CloudCopy.text("Cloud dictation"), SubscriptionTrialCopy.amount(meter), meter.fraction)
                }
                if let share = trial.aiUsed {
                    SubscriptionUsageRows.meter(CloudCopy.text("Summaries and text fixes"), SubscriptionTrialCopy.share(share), share)
                }
                if reached {
                    HStack(spacing: 10) {
                        Text(SubscriptionTrialCopy.limitReached)
                            .font(.caption)
                            .foregroundStyle(Color.daisyWarning)
                        Spacer(minLength: 8)
                        Button(SubscriptionTrialCopy.startPaying) { SubscriptionTrial.startPaying(store: store) }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}
