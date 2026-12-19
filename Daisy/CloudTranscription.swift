// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudTranscription.swift
//  Daisy
//
//  Cloud transcription of a meeting's final pass (Egor, 19.12.2026): the
//  two tracks go to Daisy's server and on to a speech recognition partner,
//  and come back as text. For subscribers who turned it on and agreed to
//  it; off by default. Speakers are still told apart on this Mac.
//
//  This file: the switch, what the app remembers, and the server's routes
//  (daisy-api, docs/cloud-stt.md). The pass itself is in
//  CloudFinalPass.swift.
//
//  Whether an account has it is the server's call (docs/cloud-stt.md:
//  off, a list of accounts, or every subscriber). The app asks only for a
//  signed-in account with a live subscription, remembers the answer for
//  that account, and until the answer is yes there is no row, no offer and
//  no change in how a meeting is finished. A yes turns nothing on: the
//  switch is the person's, and needs their consent.
//  `defaults write app.essazanov.Daisy daisy.debug.cloudTranscription -bool
//  YES` with `daisy.debug.cloudTranscription.baseURL http://127.0.0.1:3000/v1`
//  points it at another server; the key does nothing else.
//
//  The interface names no company and no country (Egor 19.12): the consent
//  says the audio goes to a recognition partner and links to the privacy
//  policy, which says who and where. The version agreed to is the
//  policy's, and comes from the server.
//

import DaisyCore
import Foundation
import Observation
import os

// MARK: - The switch

/// The setting and what the app remembers about the server's side.
@MainActor
@Observable
final class CloudTranscription {
    static let shared = CloudTranscription()

    /// The account the server was last asked about, what it said, and when.
    private(set) var availability: Availability? {
        didSet { defaults.set(availability.flatMap { try? JSONEncoder().encode($0) }, forKey: CloudTranscriptionKeys.availability) }
    }

    struct Availability: Codable, Equatable, Sendable {
        var account: String
        var available: Bool
        var at: Date
    }

    /// A yes is asked about again after this long, a no sooner: a no is
    /// what changes when the feature is opened to more accounts.
    nonisolated static let yesLasts: TimeInterval = 24 * 3600
    nonisolated static let noLasts: TimeInterval = 3 * 3600

    /// The server said this account has it (see the file header). Nothing
    /// is shown and nothing is sent to the cloud without it.
    nonisolated static func isAvailable(account: String?, subscribed: Bool, known: Availability?) -> Bool {
        guard let account, subscribed, let known else { return false }
        return known.account == account && known.available
    }

    /// Whether to ask the server now. Never for someone not signed in or
    /// without a subscription: the server is not told about them at all.
    nonisolated static func shouldAsk(account: String?, subscribed: Bool, known: Availability?, now: Date) -> Bool {
        guard let account, subscribed else { return false }
        guard let known, known.account == account else { return true }
        return now.timeIntervalSince(known.at) >= (known.available ? yesLasts : noLasts)
    }

    var isAvailable: Bool {
        let account = DaisyAccountStore.shared
        return Self.isAvailable(account: account.isSignedIn ? account.account?.id : nil,
                                subscribed: account.subscription?.active == true, known: availability)
    }

    /// Asks the server whether the signed-in subscriber has it, unless the
    /// last answer is fresh. `force`: the subscription just changed.
    func checkAvailability(force: Bool = false, now: Date = Date()) async {
        let store = DaisyAccountStore.shared
        let account = store.isSignedIn ? store.account?.id : nil
        let subscribed = store.subscription?.active == true
        guard Self.shouldAsk(account: account, subscribed: subscribed, known: force ? nil : availability, now: now) else { return }
        _ = await refresh()
    }

    /// The person's switch. Off by default; nothing turns it on for them.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: CloudTranscriptionKeys.enabled) }
    }
    /// The policy version this account agreed to, as last heard from the
    /// server. The server's own record is what counts.
    private(set) var agreedVersion: String? {
        didSet { defaults.set(agreedVersion, forKey: CloudTranscriptionKeys.consentVersion) }
    }
    private(set) var allowance: CloudAllowance?
    /// The 8 GB offer was answered, either way: it is made once.
    private(set) var offerDismissed: Bool {
        didSet { defaults.set(offerDismissed, forKey: CloudTranscriptionKeys.offerDismissed) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let log = Logger(subsystem: "app.essazanov.Daisy", category: "CloudTranscription")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: CloudTranscriptionKeys.enabled)
        agreedVersion = defaults.string(forKey: CloudTranscriptionKeys.consentVersion)
        offerDismissed = defaults.bool(forKey: CloudTranscriptionKeys.offerDismissed)
        availability = defaults.data(forKey: CloudTranscriptionKeys.availability)
            .flatMap { try? JSONDecoder().decode(Availability.self, from: $0) }
        if defaults.object(forKey: CloudTranscriptionKeys.limitSeconds) != nil,
           defaults.string(forKey: CloudTranscriptionKeys.allowanceMonth) == Self.month(of: Date()) {
            allowance = CloudAllowance(limitSeconds: defaults.integer(forKey: CloudTranscriptionKeys.limitSeconds),
                                       remainingSeconds: defaults.integer(forKey: CloudTranscriptionKeys.remainingSeconds))
        }
    }

    /// The server counts by calendar month, UTC.
    nonisolated static func month(of date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    func note(_ allowance: CloudAllowance?, now: Date = Date()) {
        guard let allowance else { return }
        self.allowance = allowance
        defaults.set(allowance.limitSeconds, forKey: CloudTranscriptionKeys.limitSeconds)
        defaults.set(allowance.remainingSeconds, forKey: CloudTranscriptionKeys.remainingSeconds)
        defaults.set(Self.month(of: now), forKey: CloudTranscriptionKeys.allowanceMonth)
    }

    func noteAgreed(_ version: String?) { agreedVersion = version }

    func dismissOffer() { offerDismissed = true }

    /// Whether a meeting that just stopped should be finished through the
    /// cloud: the account has the feature, the person turned it on and agreed,
    /// is signed in with a live subscription, and the network is there.
    /// Pure, for tests; `takesFinalPass` reads the app's own state.
    nonisolated static func takesFinalPass(available: Bool, enabled: Bool, agreed: Bool, signedIn: Bool,
                                          subscribed: Bool, online: Bool) -> Bool {
        available && enabled && agreed && signedIn && subscribed && online
    }

    var takesFinalPass: Bool {
        let account = DaisyAccountStore.shared
        return Self.takesFinalPass(
            available: isAvailable, enabled: isEnabled, agreed: agreedVersion != nil,
            signedIn: account.isSignedIn, subscribed: account.subscription?.active == true,
            online: NetworkMonitor.shared.isOnline)
    }

    /// The client for the signed-in account.
    func client(session: URLSession = .shared) -> CloudTranscriptionClient {
        CloudTranscriptionClient(
            base: CloudTranscriptionClient.resolvedBase(defaults: defaults, standard: DaisyAccountStore.base),
            session: session,
            token: { await MainActor.run { DaisyAccountStore.shared.sessionToken } })
    }

    // MARK: Consent, from the settings row

    /// What the server knows: the version to show, whether it was agreed
    /// to, and the month. Nil when the server couldn't say.
    /// The same answer is how the app learns the account has the feature:
    /// an answer means yes, a refusal means no, no answer changes nothing.
    func refresh(using client: CloudTranscriptionClient? = nil, account: String? = nil, now: Date = Date()) async -> CloudTranscriptionClient.Consent? {
        let account = account ?? DaisyAccountStore.shared.account?.id
        do {
            let consent = try await (client ?? self.client()).consent()
            if let account { availability = Availability(account: account, available: true, at: now) }
            agreedVersion = consent.current ? consent.version : nil
            if !consent.current { isEnabled = false }
            note(consent.allowance)
            return consent
        } catch CloudTranscriptionError.refused(let status, _) where status != 401 && status != 429 && status < 500 {
            // Not for this account (off, not listed, no subscription): the
            // row goes, and the switch stays as the person left it.
            if let account { availability = Availability(account: account, available: false, at: now) }
            log.info("Cloud transcription: not available for this account (\(status))")
            return nil
        } catch {
            log.info("Cloud transcription: the consent couldn't be read (\(String(describing: error), privacy: .public))")
            return nil
        }
    }

    /// The person said yes to this version: recorded on the server, then on.
    func agree(to version: String, using client: CloudTranscriptionClient? = nil) async throws {
        try await (client ?? self.client()).giveConsent(version: version)
        agreedVersion = version
        isEnabled = true
        offerDismissed = true
        log.notice("Cloud transcription: consent given for \(version, privacy: .public)")
    }

    /// Withdrawn: off at once on this Mac, and the server deletes what it has.
    func withdraw(using client: CloudTranscriptionClient? = nil) async throws {
        isEnabled = false
        try await (client ?? self.client()).withdrawConsent()
        agreedVersion = nil
        log.notice("Cloud transcription: consent withdrawn")
    }
}

/// The one-time offer on a Mac with 8 GB of memory: transcription there
/// is slow, and the cloud is the way round. Never turned on by itself.
nonisolated enum CloudTranscriptionOffer {
    /// The same line as the light mode's (LowMemoryMac): below 12 GB.
    static let thresholdBytes: UInt64 = 12 << 30

    static func applies(physicalMemory: UInt64, available: Bool, subscribed: Bool, enabled: Bool, dismissed: Bool) -> Bool {
        available && subscribed && !enabled && !dismissed && physicalMemory < thresholdBytes
    }
}
