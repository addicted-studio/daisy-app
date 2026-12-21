// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DaisySubscriptionStatus.swift
//  DaisyCore
//
//  The Daisy Subscription as the server tells it (daisy-api
//  src/subscription.ts, readSubscription): one subscription per account,
//  bought in the App Store on the iPhone, on mydaisy.io through Whop, or
//  given as a comp. Moved here unchanged from daisy-app's DaisyAccount.swift
//  (27.11) on 02.12, when the iPhone began to read it too; `comp` added
//  then, and Codable, so the phone can keep the last answer between
//  launches.
//

import Foundation

/// GET /v1/subscription: `{active, sources:[{source, renewsAt, willRenew?, manageUrl?}], trialRemaining}`,
/// and since the three-day trial (21.12) `trial` while the account is on
/// one and `trialOffer` while it may start one.
public nonisolated struct DaisySubscriptionStatus: Codable, Equatable, Sendable {
    public nonisolated struct Source: Codable, Equatable, Sendable {
        /// The server's `source`. One this build doesn't know is left out
        /// of `sources`; `active` still says whether the account subscribes.
        public enum Kind: String, Codable, Sendable {
            case appStore = "appstore"
            /// Bought on mydaisy.io through Whop.
            case web
            /// Given for free (daisy-api src/comp.ts): nothing to manage.
            case comp
        }

        public let kind: Kind
        /// The end of the paid period; a comp's end, if it has one.
        public let renewsAt: Date?
        /// Known only when the store said.
        public let willRenew: Bool?
        /// Apple's subscriptions page or Whop's billing page, https only.
        public let manageURL: URL?

        public init(kind: Kind, renewsAt: Date?, willRenew: Bool?, manageURL: URL?) {
            self.kind = kind
            self.renewsAt = renewsAt
            self.willRenew = willRenew
            self.manageURL = manageURL
        }
    }

    /// The trial days before the first payment (daisy-api src/subtrial.ts):
    /// when they end and what is used of their own, smaller limits. The
    /// counts are for the whole trial, not for a day or a month.
    public nonisolated struct Trial: Codable, Equatable, Sendable {
        public nonisolated struct Meter: Codable, Equatable, Sendable {
            public let usedSeconds: Int
            public let limitSeconds: Int

            public init(usedSeconds: Int, limitSeconds: Int) {
                self.usedSeconds = usedSeconds
                self.limitSeconds = limitSeconds
            }

            public var fraction: Double {
                limitSeconds > 0 ? min(1, Double(usedSeconds) / Double(limitSeconds)) : 1
            }
        }

        /// Answers to questions about recordings: these are counted by
        /// the day, the trial's own number of them.
        public nonisolated struct Chat: Codable, Equatable, Sendable {
            public let usedToday: Int
            public let limitPerDay: Int

            public init(usedToday: Int, limitPerDay: Int) {
                self.usedToday = usedToday
                self.limitPerDay = limitPerDay
            }
        }

        /// Nil when the store didn't say.
        public let endsAt: Date?
        public let transcription: Meter?
        public let dictation: Meter?
        /// Summaries and text fixes: a share of the trial's budget, 0…1.
        public let aiUsed: Double?
        public let chat: Chat?

        public init(endsAt: Date?, transcription: Meter? = nil, dictation: Meter? = nil, aiUsed: Double? = nil, chat: Chat? = nil) {
            self.endsAt = endsAt
            self.transcription = transcription
            self.dictation = dictation
            self.aiUsed = aiUsed
            self.chat = chat
        }
    }

    /// The server offers this account a trial: how many days, and on
    /// which plans (`month`, `year`). Absent for an account that had one.
    public nonisolated struct TrialOffer: Codable, Equatable, Sendable {
        public let days: Int
        public let plans: [String]

        public init(days: Int, plans: [String]) {
            self.days = days
            self.plans = plans
        }
    }

    public let active: Bool
    public let sources: [Source]
    public let trialRemaining: Int
    /// Set while the subscription is in its trial.
    public let trial: Trial?
    public let trialOffer: TrialOffer?

    public init(active: Bool, sources: [Source], trialRemaining: Int, trial: Trial? = nil, trialOffer: TrialOffer? = nil) {
        self.active = active
        self.sources = sources
        self.trialRemaining = trialRemaining
        self.trial = trial
        self.trialOffer = trialOffer
    }

    /// Bought on the website: its own page manages it. Otherwise the App
    /// Store's, and a comp only when there is nothing else (the server
    /// lists it last).
    public var primary: Source? { sources.first { $0.kind == .web } ?? sources.first }

    public static func parse(_ json: [String: Any]?) -> DaisySubscriptionStatus? {
        guard let json, let active = json["active"] as? Bool else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        let sources: [Source] = (json["sources"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let kind = (raw["source"] as? String).flatMap(Source.Kind.init(rawValue:)) else { return nil }
            let date = (raw["renewsAt"] as? String).flatMap { iso.date(from: $0) ?? plain.date(from: $0) }
            let manage = (raw["manageUrl"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
            return Source(kind: kind, renewsAt: date, willRenew: raw["willRenew"] as? Bool, manageURL: manage)
        }
        func meter(_ raw: Any?) -> Trial.Meter? {
            guard let raw = raw as? [String: Any], let used = whole(raw["usedSeconds"]),
                  let limit = whole(raw["limitSeconds"]), limit > 0 else { return nil }
            return Trial.Meter(usedSeconds: max(0, used), limitSeconds: limit)
        }
        // A trial only on an active subscription: the block alone, without
        // one, is an answer this build can't read.
        let trial: Trial? = (json["trial"] as? [String: Any]).flatMap { raw in
            guard active else { return nil }
            let ends = (raw["endsAt"] as? String).flatMap { iso.date(from: $0) ?? plain.date(from: $0) }
            let ai = ((raw["ai"] as? [String: Any])?["used"] as? NSNumber).flatMap { number -> Double? in
                let share = number.doubleValue
                return share.isFinite ? min(1, max(0, share)) : nil
            }
            let chat: Trial.Chat? = (raw["chat"] as? [String: Any]).flatMap { raw in
                guard let used = whole(raw["usedToday"]), let limit = whole(raw["limitPerDay"]), limit > 0 else { return nil }
                return Trial.Chat(usedToday: min(limit, max(0, used)), limitPerDay: limit)
            }
            return Trial(endsAt: ends, transcription: meter(raw["transcription"]), dictation: meter(raw["dictation"]),
                         aiUsed: ai, chat: chat)
        }
        let offer: TrialOffer? = (json["trialOffer"] as? [String: Any]).flatMap { raw in
            guard !active, let days = whole(raw["days"]), days > 0,
                  let plans = raw["plans"] as? [String], !plans.isEmpty else { return nil }
            return TrialOffer(days: days, plans: plans)
        }
        return DaisySubscriptionStatus(active: active, sources: sources,
                                       trialRemaining: max(0, json["trialRemaining"] as? Int ?? 0),
                                       trial: trial, trialOffer: offer)
    }

    /// A JSON number that is a whole one; a Bool is not a number here.
    private static func whole(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value == value.rounded(), abs(value) < 1e12 else { return nil }
        return Int(value)
    }
}
