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

/// GET /v1/subscription: `{active, sources:[{source, renewsAt, willRenew?, manageUrl?}], trialRemaining}`.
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

    public let active: Bool
    public let sources: [Source]
    public let trialRemaining: Int

    public init(active: Bool, sources: [Source], trialRemaining: Int) {
        self.active = active
        self.sources = sources
        self.trialRemaining = trialRemaining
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
        return DaisySubscriptionStatus(active: active, sources: sources,
                                       trialRemaining: max(0, json["trialRemaining"] as? Int ?? 0))
    }
}
