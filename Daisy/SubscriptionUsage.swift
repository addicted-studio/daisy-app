// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SubscriptionUsage.swift
//  Daisy
//
//  Settings → AI → «Подписка Daisy» → «Использовано по подписке» (Egor,
//  20.12.2026: «есть ли у людей счётчик, сколько осталось»). One answer of
//  the server, GET /v1/usage, tells what the account has used of cloud
//  transcription, cloud dictation and the model's work on summaries and
//  text fixes, the limits, and when each count starts over. The server
//  leaves out what this account cannot use, and so does the block.
//
//  Asked when the settings open, kept for a minute. A server that doesn't
//  know the route yet (404) or an account without a subscription shows no
//  block; a network that failed shows the last answer until its day ends.
//  The words name no company and no country, like the rows around it.
//

import DaisyCore
import Foundation
import Observation
import os
import SwiftUI

// MARK: - The answer

nonisolated struct SubscriptionUsage: Equatable, Sendable {
    /// Seconds used of seconds allowed.
    struct Meter: Equatable, Sendable {
        var usedSeconds: Int
        var limitSeconds: Int

        var fraction: Double {
            limitSeconds > 0 ? min(1, max(0, Double(usedSeconds) / Double(limitSeconds))) : 0
        }
    }

    var transcriptionMonth: Meter?
    var dictationDay: Meter?
    var dictationMonth: Meter?
    /// Shares of the account's limits for the model's work, 0…1. The cost
    /// itself is not told to the app.
    var aiDay: Double?
    var aiMonth: Double?
    var resetsDay: Date
    var resetsMonth: Date

    var isEmpty: Bool {
        transcriptionMonth == nil && dictationDay == nil && dictationMonth == nil && aiDay == nil && aiMonth == nil
    }

    init(transcriptionMonth: Meter? = nil, dictationDay: Meter? = nil, dictationMonth: Meter? = nil,
         aiDay: Double? = nil, aiMonth: Double? = nil, resetsDay: Date, resetsMonth: Date) {
        self.transcriptionMonth = transcriptionMonth
        self.dictationDay = dictationDay
        self.dictationMonth = dictationMonth
        self.aiDay = aiDay
        self.aiMonth = aiMonth
        self.resetsDay = resetsDay
        self.resetsMonth = resetsMonth
    }

    /// Nil when the answer doesn't say when the counts start over: without
    /// that nothing in it can be shown.
    init?(json: [String: Any]) {
        guard let resets = json["resets"] as? [String: Any],
              let day = (resets["day"] as? String).flatMap(Self.date),
              let month = (resets["month"] as? String).flatMap(Self.date) else { return nil }
        resetsDay = day
        resetsMonth = month
        func meter(_ value: Any?) -> Meter? {
            guard let part = value as? [String: Any],
                  let used = (part["usedSeconds"] as? NSNumber)?.intValue,
                  let limit = (part["limitSeconds"] as? NSNumber)?.intValue, limit > 0 else { return nil }
            return Meter(usedSeconds: max(0, used), limitSeconds: limit)
        }
        func share(_ value: Any?) -> Double? {
            guard let used = ((value as? [String: Any])?["used"] as? NSNumber)?.doubleValue, used.isFinite else { return nil }
            return min(1, max(0, used))
        }
        transcriptionMonth = meter((json["transcription"] as? [String: Any])?["month"])
        let dictation = json["dictation"] as? [String: Any]
        dictationDay = meter(dictation?["day"])
        dictationMonth = meter(dictation?["month"])
        let ai = json["ai"] as? [String: Any]
        aiDay = share(ai?["day"])
        aiMonth = share(ai?["month"])
    }

    private static func date(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

extension CloudTranscriptionClient {
    /// GET /v1/usage. Short: the settings wait for nothing.
    func usage() async throws -> SubscriptionUsage {
        let json = try await call("usage", method: "GET", timeout: 10)
        guard let usage = SubscriptionUsage(json: json) else { throw CloudTranscriptionError.unreachable }
        return usage
    }
}

// MARK: - The words

/// The block's lines. Pure, so the tests read them.
nonisolated enum SubscriptionUsageCopy {
    /// "12 min" under an hour, "2.5 h" from there on. Used time rounds up
    /// to the minute: a dictation of ten seconds is not nothing.
    static func amount(seconds: Int, locale: Locale = .current) -> String {
        if seconds < 3_600 {
            return String(format: CloudCopy.text("%lld min"), Int((Double(max(0, seconds)) / 60).rounded(.up)))
        }
        let hours = (Double(seconds) / 3_600).formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        return String(format: CloudCopy.text("%@ h"), hours)
    }

    static func month(_ meter: SubscriptionUsage.Meter, locale: Locale = .current) -> String {
        String(format: CloudCopy.text("%1$@ of %2$@ this month"),
               amount(seconds: meter.usedSeconds, locale: locale), amount(seconds: meter.limitSeconds, locale: locale))
    }

    static func day(_ meter: SubscriptionUsage.Meter, locale: Locale = .current) -> String {
        String(format: CloudCopy.text("%1$@ of %2$@ today"),
               amount(seconds: meter.usedSeconds, locale: locale), amount(seconds: meter.limitSeconds, locale: locale))
    }

    /// A share that is not zero never reads as 0%.
    static func percent(_ share: Double) -> Int {
        share > 0 ? max(1, Int((share * 100).rounded())) : 0
    }

    static func dayShare(_ share: Double) -> String {
        String(format: CloudCopy.text("%lld%% of today's limit"), percent(share))
    }

    static func monthShare(_ share: Double) -> String {
        String(format: CloudCopy.text("%lld%% of this month's limit"), percent(share))
    }

    /// The counts start over at midnight UTC: said in the person's time.
    static func resets(_ usage: SubscriptionUsage, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        time.timeZone = timeZone
        var date = Date.FormatStyle(locale: locale).day().month(.wide)
        date.timeZone = timeZone
        return String(format: CloudCopy.text("Today's limit starts over at %1$@, the month's on %2$@"),
                      usage.resetsDay.formatted(time), usage.resetsMonth.formatted(date))
    }
}

// MARK: - The store

@Observable
final class SubscriptionUsageStore {
    static let shared = SubscriptionUsageStore()

    /// The last answer, and whose it is.
    private(set) var usage: SubscriptionUsage?
    private(set) var account: String?
    @ObservationIgnored private var askedAt: Date?
    @ObservationIgnored private let log = Logger(subsystem: "app.essazanov.Daisy", category: "SubscriptionUsage")

    /// How long an answer is not asked for again.
    nonisolated static let freshFor: TimeInterval = 60

    /// What the block shows for this account now: nothing once the day the
    /// answer was about has ended, nor for another account.
    func shown(for account: String?, now: Date = Date()) -> SubscriptionUsage? {
        guard let usage, let account, account == self.account, now < usage.resetsDay, !usage.isEmpty else { return nil }
        return usage
    }

    func refresh(using client: CloudTranscriptionClient? = nil, account: String? = nil, now: Date = Date()) async {
        guard let account = account ?? DaisyAccountStore.shared.account?.id else {
            usage = nil
            self.account = nil
            return
        }
        if account != self.account {
            usage = nil
            askedAt = nil
            self.account = account
        }
        if let askedAt, now.timeIntervalSince(askedAt) < Self.freshFor, now >= askedAt { return }
        do {
            let answer = try await (client ?? CloudTranscription.shared.client()).usage()
            guard account == self.account else { return }
            usage = answer
            askedAt = now
        } catch CloudTranscriptionError.refused(let status, _) where status != 401 && status != 429 && status < 500 {
            // A server without the route, or no subscription: no block.
            guard account == self.account else { return }
            usage = nil
            askedAt = now
            log.info("Subscription usage: not told for this account (\(status))")
        } catch {
            // The network or the server failed: the last answer stays.
            log.info("Subscription usage: couldn't be read (\(String(describing: error), privacy: .public))")
        }
    }
}

// MARK: - The rows

struct SubscriptionUsageRows: View {
    @Bindable private var store: DaisyAccountStore
    private var usage: SubscriptionUsageStore { .shared }

    init(store: DaisyAccountStore) {
        self.store = store
    }

    private var subscribed: Bool { store.isSignedIn && store.subscription?.active == true }

    var body: some View {
        Group {
            if subscribed, let shown = usage.shown(for: store.account?.id) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(CloudCopy.text("Used on the subscription"))
                    if let month = shown.transcriptionMonth {
                        Self.meter(CloudCopy.text("Cloud transcription"), SubscriptionUsageCopy.month(month), month.fraction)
                    }
                    if let day = shown.dictationDay {
                        Self.meter(CloudCopy.text("Cloud dictation"), SubscriptionUsageCopy.day(day), day.fraction)
                    }
                    if let month = shown.dictationMonth {
                        Self.meter(shown.dictationDay == nil ? CloudCopy.text("Cloud dictation") : nil,
                              SubscriptionUsageCopy.month(month), month.fraction)
                    }
                    if let day = shown.aiDay {
                        Self.meter(CloudCopy.text("Summaries and text fixes"), SubscriptionUsageCopy.dayShare(day), day)
                    }
                    if let month = shown.aiMonth {
                        Self.meter(shown.aiDay == nil ? CloudCopy.text("Summaries and text fixes") : nil,
                              SubscriptionUsageCopy.monthShare(month), month)
                    }
                    Text(SubscriptionUsageCopy.resets(shown))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .contain)
            }
        }
        // Asked for by the «Subscription» row above (`DaisySubscriptionRows`):
        // a task here would not run while there is nothing to draw.
    }

    /// One count: what it is, how much, and a thin bar. A second count of
    /// the same thing (the month under the day) has no title of its own.
    static func meter(_ title: String?, _ value: String, _ fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if let title {
                    Text(title)
                        .font(.callout)
                }
                Spacer(minLength: 8)
                Text(value)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            SubscriptionUsageBar(fraction: min(1, max(0, fraction)))
                .accessibilityElement()
                .accessibilityLabel(title ?? value)
                .accessibilityValue(value)
        }
    }
}

/// The bar under a count. Drawn by hand: the system bar fills with the
/// app's accent colour, and Daisy's accent (Assets → AccentColor) is a
/// near-white grey, so the filled part was lighter than its own track and
/// nobody could see it (Egor 28.12). Same story as `UpdateProgressBar`.
/// The fill is the text colour, dark on light and light on dark, like the
/// primary buttons; the track is a faint wash of it.
private struct SubscriptionUsageBar: View {
    /// 0...1
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                if fraction > 0 {
                    Capsule()
                        .fill(fraction >= 0.9 ? Color.daisyWarning : Color.daisyTextPrimary)
                        // Never thinner than the bar is tall: a few minutes
                        // out of twenty hours still shows as a dot.
                        .frame(width: max(geo.size.height, geo.size.width * fraction))
                }
            }
        }
        .frame(height: 6)
    }
}
