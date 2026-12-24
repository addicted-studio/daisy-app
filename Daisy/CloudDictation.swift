// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudDictation.swift
//  Daisy
//
//  Cloud dictation (Egor, 19.12.2026): while the dictation key is held the
//  microphone is streamed to a speech recognition partner and the text
//  comes back as it is spoken. For subscribers who turned it on and agreed
//  to it; off by default. The model on this Mac stays the fallback for
//  every single dictation (CloudDictationStream.swift).
//
//  Measured on 50 phrases the same day: the text is ready 0.45 s after
//  the last word (0.12 s on a free Mac), exact terms 52 of 53 with the
//  vocabulary in the stream's context and Bloom after it (44 on the
//  device). So it is not about speed on a free Mac: it is about a Mac
//  whose memory is taken, and about terms.
//
//  This file: the switch, what the app remembers, the server's routes
//  (daisy-api, src/dictation.ts) and the keys. As with cloud transcription
//  (CloudTranscription.swift) whether an account has it is the server's
//  call, with a switch of its own there: the app asks only for a signed-in
//  subscriber, and until the answer is yes there is no row and no change
//  in how a dictation runs. The consent is its own, apart from the
//  meetings': people dictate private things. The interface names no
//  company and no country; the privacy policy does.
//
//  Keys. The service's key never reaches the app: the server hands out a
//  temporary one, good for one stream. Asking for it at the key press
//  would cost the first dictation a third of a second, so one is kept
//  ready: asked for when the feature is turned on and after each
//  dictation, in the request that also reports what the last key was used
//  for. A key that ran out unused is reported as such and replaced at the
//  next press.
//
//  The model on this Mac. On a Mac with 12 GB or more nothing changes:
//  Parakeet stays loaded and a fallback costs the wait plus its 0.1 s.
//  Below that (the light mode's line) the point is to give its memory
//  back: launch and wake don't load Parakeet while cloud dictation is on,
//  a press doesn't either, and one loaded earlier is released after a
//  cloud dictation once ten minutes passed without this Mac's model being
//  needed. The price is the first fallback: the wait, then a load of a few
//  seconds. A failure known while the key is still held (no network, no
//  key, a dropped stream) starts that load at once, so most of it is over
//  by the release; and after a fallback the model stays for ten minutes,
//  so a bad connection costs one slow dictation, not each of them.
//

import DaisyCore
import Foundation
import Observation
import os

nonisolated enum CloudDictationKeys {
    static let enabled = "daisy.cloudDictation.enabled"
    static let availability = "daisy.cloudDictation.availability"
    static let consentVersion = "daisy.cloudDictation.consentVersion"
    /// Debug: how long the final text is waited for, in milliseconds.
    static let debugWaitMs = "daisy.debug.cloudDictation.waitMs"
}

// MARK: - The routes

extension CloudTranscriptionClient {
    struct DictationConsent: Equatable, Sendable {
        var version: String
        var current: Bool
    }

    func dictationConsent() async throws -> DictationConsent {
        let json = try await call("dictation-consent", method: "GET")
        guard let version = json["version"] as? String else { throw CloudTranscriptionError.unreachable }
        return DictationConsent(version: version, current: json["current"] as? Bool ?? false)
    }

    func giveDictationConsent(version: String) async throws {
        _ = try await call("dictation-consent", method: "PUT", body: ["version": version])
    }

    func withdrawDictationConsent() async throws {
        _ = try await call("dictation-consent", method: "DELETE")
    }

    /// Reports what earlier keys were used for and, unless `next` is
    /// false, gets the key for the next stream. Short timeout: this may
    /// run with the dictation key held.
    func dictationKey(used: [CloudDictationTake.Usage], next: Bool = true) async throws -> CloudDictationKey? {
        var body: [String: Any] = ["used": used.map { ["id": $0.keyID, "seconds": $0.seconds] as [String: Any] }]
        if !next { body["next"] = false }
        let json = try await call("dictation-keys", method: "POST", body: body, timeout: next ? 4 : 15)
        guard next else { return nil }
        guard let key = json["key"] as? [String: Any], let stream = json["stream"] as? [String: Any],
              let id = key["id"] as? String, let value = key["value"] as? String, !value.isEmpty,
              let expires = (key["expiresAt"] as? String).flatMap(Self.date),
              let seconds = (key["maxSessionSeconds"] as? NSNumber)?.intValue,
              let url = (stream["url"] as? String).flatMap(URL.init(string:)), url.scheme == "wss",
              let model = stream["model"] as? String else { throw CloudTranscriptionError.unreachable }
        return CloudDictationKey(id: id, value: value, expiresAt: expires, maxSessionSeconds: seconds, url: url, model: model)
    }

    private static func date(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

// MARK: - The switch

@MainActor
@Observable
final class CloudDictation {
    static let shared = CloudDictation()

    typealias Availability = CloudTranscription.Availability

    private(set) var availability: Availability? {
        didSet { defaults.set(availability.flatMap { try? JSONEncoder().encode($0) }, forKey: CloudDictationKeys.availability) }
    }

    /// The person's switch. Off by default; nothing turns it on for them.
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: CloudDictationKeys.enabled)
            if isEnabled { prepareKey() } else { dropKey() }
        }
    }

    /// The policy version this account agreed to, as last heard from the server.
    private(set) var agreedVersion: String? {
        didSet { defaults.set(agreedVersion, forKey: CloudDictationKeys.consentVersion) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let physicalMemory: UInt64
    @ObservationIgnored private let log = Logger(subsystem: "app.essazanov.Daisy", category: "CloudDictation")

    init(defaults: UserDefaults = .standard, physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.defaults = defaults
        self.physicalMemory = physicalMemory
        isEnabled = defaults.bool(forKey: CloudDictationKeys.enabled)
        agreedVersion = defaults.string(forKey: CloudDictationKeys.consentVersion)
        availability = defaults.data(forKey: CloudDictationKeys.availability)
            .flatMap { try? JSONDecoder().decode(Availability.self, from: $0) }
    }

    var isAvailable: Bool {
        let account = DaisyAccountStore.shared
        return CloudTranscription.isAvailable(account: account.isSignedIn ? account.account?.id : nil,
                                              subscribed: account.subscription?.active == true, known: availability)
    }

    /// Asks the server whether the signed-in subscriber has it, unless the
    /// last answer is fresh. `force`: the subscription just changed.
    func checkAvailability(force: Bool = false, now: Date = Date()) async {
        let store = DaisyAccountStore.shared
        let account = store.isSignedIn ? store.account?.id : nil
        let subscribed = store.subscription?.active == true
        guard CloudTranscription.shouldAsk(account: account, subscribed: subscribed,
                                           known: force ? nil : availability, now: now) else { return }
        _ = await refresh()
    }

    /// Whether a dictation that starts now goes to the cloud first. Pure,
    /// for tests; `takesDictation` reads the app's own state.
    nonisolated static func takesDictation(available: Bool, enabled: Bool, agreed: Bool, signedIn: Bool,
                                           subscribed: Bool, online: Bool) -> Bool {
        available && enabled && agreed && signedIn && subscribed && online
    }

    var takesDictation: Bool {
        let account = DaisyAccountStore.shared
        return Self.takesDictation(
            available: isAvailable, enabled: isEnabled, agreed: agreedVersion != nil,
            signedIn: account.isSignedIn, subscribed: account.subscription?.active == true,
            online: NetworkMonitor.shared.isOnline)
    }

    /// How long the final text is waited for after the key comes up. On
    /// 50 phrases the text took 0.45 s (median) and under 1.2 s with the
    /// vocabulary in; with 400 ms added each way, 1.3 s. Past this the
    /// dictation goes to this Mac's model.
    nonisolated static let waitSeconds: Double = 1.5

    var waitSeconds: Double {
        let debug = defaults.integer(forKey: CloudDictationKeys.debugWaitMs)
        return debug > 0 ? Double(debug) / 1000 : Self.waitSeconds
    }

    func client(session: URLSession = .shared) -> CloudTranscriptionClient {
        CloudTranscriptionClient(
            base: CloudTranscriptionClient.resolvedBase(defaults: defaults, standard: DaisyAccountStore.base),
            session: session,
            token: { await MainActor.run { DaisyAccountStore.shared.sessionToken } })
    }

    // MARK: Consent, from the settings row

    /// An answer means the account has the feature, a refusal means it
    /// doesn't, no answer changes nothing (as CloudTranscription.refresh).
    func refresh(using client: CloudTranscriptionClient? = nil, account: String? = nil, now: Date = Date()) async -> CloudTranscriptionClient.DictationConsent? {
        let account = account ?? DaisyAccountStore.shared.account?.id
        do {
            let consent = try await (client ?? self.client()).dictationConsent()
            if let account { availability = Availability(account: account, available: true, at: now) }
            agreedVersion = consent.current ? consent.version : nil
            if !consent.current, isEnabled { isEnabled = false }
            return consent
        } catch CloudTranscriptionError.refused(let status, _) where status != 401 && status != 429 && status < 500 {
            if let account { availability = Availability(account: account, available: false, at: now) }
            log.info("Cloud dictation: not available for this account (\(status))")
            return nil
        } catch {
            log.info("Cloud dictation: the consent couldn't be read (\(String(describing: error), privacy: .public))")
            return nil
        }
    }

    func agree(to version: String, using client: CloudTranscriptionClient? = nil) async throws {
        try await (client ?? self.client()).giveDictationConsent(version: version)
        agreedVersion = version
        isEnabled = true
        log.notice("Cloud dictation: consent given for \(version, privacy: .public)")
    }

    /// Withdrawn: off at once on this Mac, whatever the server answers.
    func withdraw(using client: CloudTranscriptionClient? = nil) async throws {
        isEnabled = false
        agreedVersion = nil
        try await (client ?? self.client()).withdrawDictationConsent()
        log.notice("Cloud dictation: consent withdrawn")
    }

    // MARK: Keys

    @ObservationIgnored private var readyKey: CloudDictationKey?
    @ObservationIgnored private var unreported: [CloudDictationTake.Usage] = []
    @ObservationIgnored private var fetch: Task<CloudDictationKey, Error>?
    /// For tests: the client the keys come through.
    @ObservationIgnored var keyClient: CloudTranscriptionClient?

    /// A key that still has this long to live is worth opening a stream with.
    nonisolated static let keyMargin: TimeInterval = 10

    /// The key for a stream that starts now: the one kept ready, or a
    /// fresh one. The request is not cancelled with its caller — a key the
    /// server made is kept for the next press rather than lost with its
    /// seconds.
    func key(now: Date = Date()) async throws -> CloudDictationKey {
        if let key = takeReadyKey(now: now) { return key }
        if let fetch {
            // One is on its way (asked for after the last dictation).
            _ = try? await fetch.value
            if let key = takeReadyKey(now: Date()) { return key }
        }
        let task = startFetch()
        let key = try await task.value
        if readyKey?.id == key.id { readyKey = nil }
        return key
    }

    private func takeReadyKey(now: Date) -> CloudDictationKey? {
        guard let key = readyKey else { return nil }
        readyKey = nil
        if key.expiresAt.timeIntervalSince(now) > Self.keyMargin { return key }
        unreported.append(.init(keyID: key.id, seconds: 0))
        return nil
    }

    /// Asks for a key ahead of the next press, reporting what is owed.
    func prepareKey() {
        guard takesDictation, readyKey == nil, fetch == nil else { return }
        _ = startFetch()
    }

    @discardableResult
    private func startFetch() -> Task<CloudDictationKey, Error> {
        if let fetch { return fetch }
        let used = unreported
        unreported = []
        let client = keyClient ?? self.client()
        let task = Task { () throws -> CloudDictationKey in
            do {
                guard let key = try await client.dictationKey(used: used) else { throw CloudTranscriptionError.unreachable }
                self.readyKey = key
                self.fetch = nil
                return key
            } catch {
                // Still owed: reported with the next request.
                self.unreported.insert(contentsOf: used, at: 0)
                self.fetch = nil
                self.log.info("Cloud dictation: no key (\(String(describing: error), privacy: .public))")
                // The trial's limit: this Mac recognizes from here on, and
                // the person is told why once.
                if SubscriptionTrialNotice.isTrialLimit(error) { SubscriptionTrialNotice.tell(.dictation) }
                throw error
            }
        }
        fetch = task
        return task
    }

    /// Turned off or withdrawn: the key kept ready is given back.
    private func dropKey() {
        if let key = readyKey {
            readyKey = nil
            unreported.append(.init(keyID: key.id, seconds: 0))
        }
        reportOnly()
    }

    private func reportOnly() {
        guard !unreported.isEmpty, fetch == nil else { return }
        let used = unreported
        unreported = []
        let client = keyClient ?? self.client()
        Task {
            do { _ = try await client.dictationKey(used: used, next: false) } catch { self.unreported.insert(contentsOf: used, at: 0) }
        }
    }

    // MARK: A dictation

    /// When this Mac's model last took a dictation that cloud dictation
    /// had begun: after a fallback it is kept for a while.
    @ObservationIgnored private(set) var lastFallbackAt: Date?
    nonisolated static let keepsLocalModelFor: TimeInterval = 600

    /// A Mac below the light mode's line (CloudTranscriptionOffer): there
    /// the model on this Mac is not kept in memory while cloud dictation
    /// takes the dictations (see the file header).
    nonisolated static func leavesLocalModelOut(takes: Bool, physicalMemory: UInt64) -> Bool {
        takes && physicalMemory < CloudTranscriptionOffer.thresholdBytes
    }

    var leavesLocalModelOut: Bool {
        Self.leavesLocalModelOut(takes: takesDictation, physicalMemory: physicalMemory)
    }

    /// Whether a model loaded earlier is given back after a cloud
    /// dictation: only where it is left out, and not within ten minutes of
    /// a fallback.
    nonisolated static func releasesLocalModel(leavesOut: Bool, lastFallbackAt: Date?, now: Date) -> Bool {
        guard leavesOut else { return false }
        guard let lastFallbackAt else { return true }
        return now.timeIntervalSince(lastFallbackAt) >= keepsLocalModelFor
    }

    /// The written forms of Bloom's trained dictionaries (bloom-dict.tsv,
    /// Russian and English): the terms Daisy already knows how to spell.
    /// With only the brand layer in the context the stream got 39 of 53
    /// terms on the 50 phrases, as with no context at all.
    nonisolated static let trainedTerms: [String] = ["bloom-dict", "bloom-dict-en"].flatMap { name -> [String] in
        guard let url = Bundle.main.url(forResource: name, withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            return parts.count == 2 ? String(parts[1]) : nil
        }
    }

    /// The words the stream is told to expect. Every one is paid for with
    /// each dictation, as text the service reads before the sound: all 430
    /// the app knows came to 2,000 tokens, $0.008 a dictation and thirty
    /// times the sound of a six-second one (the service's usage log,
    /// 19–24.12.2026). So a short list: the person's vocabulary first, the
    /// plain words the service takes for a name («хиро» for Jira), then the
    /// terms, names and abbreviations Daisy writes that this person has
    /// dictated, the most used first. A term never dictated is left to the
    /// rules and Bloom after the text.
    nonisolated static func terms(vocabulary: [String], trained: [String] = trainedTerms, dictated: [String] = [],
                                  limit: Int = 40, characters: Int = 320) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        var room = characters
        func take(_ term: String) {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard out.count < limit, !trimmed.isEmpty, trimmed.count <= 64, trimmed.count <= room,
                  seen.insert(trimmed.lowercased()).inserted else { return }
            out.append(trimmed)
            room -= trimmed.count
        }
        for term in vocabulary + BloomCandidates.spokenPlainTerms { take(term) }
        let uses = Self.uses(in: dictated)
        guard !uses.isEmpty else { return out }
        let known = trained + BrandCorrections.entries.map(\.latin) + SpokenAbbreviations.entries.map(\.written)
        let ranked = known.enumerated()
            .compactMap { index, term -> (term: String, uses: Int, index: Int)? in
                let key = Self.words(of: term).joined(separator: " ")
                guard let count = uses[key] else { return nil }
                return (term, count, index)
            }
            .sorted { $0.uses != $1.uses ? $0.uses > $1.uses : $0.index < $1.index }
        for entry in ranked { take(entry.term) }
        return out
    }

    /// How often each word and pair of words stands in the texts.
    nonisolated static func uses(in texts: [String]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for text in texts {
            let words = Self.words(of: text)
            for (index, word) in words.enumerated() {
                counts[word, default: 0] += 1
                if index + 1 < words.count { counts[word + " " + words[index + 1], default: 0] += 1 }
            }
        }
        return counts
    }

    nonisolated private static func words(of text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// The list for this person, built again at most every ten minutes:
    /// the history is up to 2,000 dictations.
    @ObservationIgnored private var listed: (terms: [String], at: Date, vocabulary: [String])?
    private func personalTerms(now: Date = Date()) -> [String] {
        let vocabulary = DictationDictionary.shared.biasTerms()
        if let listed, listed.vocabulary == vocabulary, now.timeIntervalSince(listed.at) < 600 { return listed.terms }
        let terms = Self.terms(vocabulary: vocabulary, dictated: DictationHistory.shared.entries.map(\.text))
        listed = (terms, now, vocabulary)
        return terms
    }

    /// The take for a dictation that starts now, or nil when this one
    /// stays on the Mac. `language`: the dictation's pinned language, if any.
    func begin(language: String?) -> CloudDictationTake? {
        guard takesDictation else { return nil }
        let config = CloudDictationTake.Config(
            languageHints: language.map { [$0] } ?? [],
            terms: personalTerms())
        let take = CloudDictationTake(
            config: config,
            key: { try await CloudDictation.shared.key() },
            onFailure: { reason in Task { @MainActor in CloudDictation.shared.streamFailed(reason) } })
        Task { await take.start() }
        return take
    }

    /// The stream failed while the key may still be held: this Mac's model
    /// is what will take the dictation, so it starts loading now.
    private func streamFailed(_ reason: CloudDictationTake.Reason) {
        log.notice("Cloud dictation: the stream failed (\(reason.rawValue, privacy: .public)), this Mac takes the dictation")
        lastFallbackAt = Date()
        if ParakeetEngine.isChosen(), !ParakeetEngine.shared.isReady, ParakeetEngine.hasCompleteModel() {
            Task { await ParakeetEngine.shared.ensureLoaded() }
        }
    }

    /// The take is over, with a text or without: its key is reported and
    /// the next one asked for. After a text, a model this Mac no longer
    /// needs in memory is given back.
    func finished(_ take: CloudDictationTake, outcome: CloudDictationTake.Outcome) async {
        if let usage = await take.usage { unreported.append(usage) }
        switch outcome {
        case .text:
            if Self.releasesLocalModel(leavesOut: leavesLocalModelOut, lastFallbackAt: lastFallbackAt, now: Date()),
               ParakeetEngine.shared.isReady {
                // After the dictation's own teardown: nothing is released mid-session.
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    ParakeetEngine.shared.releaseUnderMemoryPressure()
                }
            }
        case .failed(let reason):
            if reason != .cancelled { lastFallbackAt = Date() }
        }
        if takesDictation { prepareKey() } else { reportOnly() }
    }
}
