// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationCleanup.swift
//  Daisy
//
//  «Fix dictation by context» (28.11.2026): between recognition and
//  insertion a dictation's text may go once through the summary provider,
//  which replaces the words the recognizer misheard for the context and
//  fixes grammar, punctuation and false starts. It does not rewrite: the
//  meaning, the wording and the length stay, and nothing is added. This is
//  not the «in my voice» rewrite that left dictation on 2026-09-12
//  (`SummaryTask.dictationPolish`, still the selection rewrite's).
//
//  Off by default. Audio never leaves the Mac. With a provider that isn't
//  on this Mac the text does, and up to forty words of the person's
//  vocabulary with it, and then only after a yes given for that provider
//  and the place it sends text to (`DictationCleanupConsent`).
//
//  A dictation is never lost to it and never waits on it for long: the
//  answer has 2.5 s, and one that is late, failed, cut off, refused or
//  isn't the same text corrected is dropped — the text is inserted as it
//  was recognized. Everything here is the deciding, kept apart from the
//  app so it can be tested: `DictationPaste.handle` does the asking.
//
//  The half of the deciding the iPhone's keyboard needs too is in
//  DaisyCore since 01.12 (Dictation/DictationCleanup.swift there): the
//  limits and the deadline, how a reply ended, and `validate` — whether
//  an answer is the same text corrected — with the prompt beside it
//  (`DictationCleanupPrompt`). This file extends that type with what is
//  the Mac's: who may be asked and with what yes, what an error comes
//  to, the breaker, the race against the deadline, the log.
//
//  Nothing here logs a word of what was said: the log line carries the
//  provider's kind, the time, the two lengths and the outcome.
//

import DaisyCore
import Foundation
import Observation
import os

nonisolated extension DictationCleanup {
    /// Settings → Dictation → «Fix dictation by context». Read straight
    /// from defaults by `DictationPaste`, which holds no `AppSettings`.
    static let enabledKey = "daisy.dictationCleanup.enabled"

    // MARK: - Whether to ask

    /// The provider that would be asked and where it sends text
    /// (`Summarizer.dictationCleanupRoute`), as they were when the yes was
    /// checked.
    nonisolated struct Route: Equatable, Sendable {
        let kind: SummaryProviderKind
        let destination: String
    }

    /// Why a dictation wasn't corrected, when that is neither a failure
    /// nor an answer that wasn't believed.
    nonisolated enum SkipReason: String, Sendable {
        /// The switch is off.
        case off
        /// The provider can't do it: a CLI started per request, or the
        /// local model, takes longer than a dictation can wait.
        case provider
        /// The Daisy Subscription is the provider and isn't there: signed
        /// out, or no active subscription (known from the last status, or
        /// said by the server).
        case noSubscription
        /// The provider isn't on this Mac and has no yes.
        case consent
        /// The provider is known not to be set up (no key, not installed).
        case notReady
        /// The subscription's allowance for the day, or the month, is used.
        case dailyLimit
        case monthlyLimit
        /// The trial's own limit is used.
        case trialLimit
        /// The provider failed three times running; it is left alone for
        /// a while (`Breaker`).
        case paused
        /// The caret is in a password field.
        case secureField
        case short
        case long
        /// Apple's on-device model doesn't write the dictation's language,
        /// or the language couldn't be told.
        case language
    }

    nonisolated enum Gate: Equatable, Sendable {
        case run
        case skip(SkipReason)
    }

    /// The switch, the provider and the yes, in that order. `kind` nil:
    /// the chosen provider can't clean a dictation
    /// (`Summarizer.dictationCleanupProviderKind`). `allowed` is the yes
    /// stored for this provider and where it sends text now; a provider
    /// that keeps the text on this Mac needs none.
    static func gate(enabled: Bool, kind: SummaryProviderKind?, isLocal: Bool, allowed: Bool) -> Gate {
        guard enabled else { return .skip(.off) }
        guard kind != nil else { return .skip(.provider) }
        guard isLocal || allowed else { return .skip(.consent) }
        return .run
    }

    /// The subscription's allowance that ran out.
    nonisolated enum Limit: String, Sendable {
        case daily, monthly
        /// The trial's limit: it doesn't start over, paying lifts it.
        case trial
    }

    /// Everything that decides whether dictations are sent at all, apart
    /// from the dictation itself: the switch, the provider, the yes, and
    /// what is known of the provider's state. Plain values, so the gate
    /// and the caption in Settings read the same answer from the same
    /// facts (`standingSkip`, `DictationCleanupCaption`).
    nonisolated struct Standing: Equatable, Sendable {
        var enabled = false
        var route: Route?
        /// By the endpoint as it is configured, never by the provider's name.
        var isLocal = false
        var allowed = false
        /// Only for the Daisy Subscription: signed in, confirmed, and the
        /// last status read says active. nil for every other provider.
        var subscriptionActive: Bool?
        /// The provider is known not to be set up.
        var providerMissing = false
        /// An allowance that ran out a moment ago and is not asked about
        /// again yet (`DictationCleanupStatus`).
        var limit: Limit?
        /// The breaker is open for this provider.
        var paused = false
    }

    /// Why nothing is sent with things as they stand, or nil. The order is
    /// the order a person would fix them in: a subscription comes before
    /// its yes, the yes before the provider's own trouble.
    static func standingSkip(_ standing: Standing) -> SkipReason? {
        guard standing.enabled else { return .off }
        guard let route = standing.route else { return .provider }
        if standing.subscriptionActive == false { return .noSubscription }
        if case .skip(let reason) = gate(enabled: true, kind: route.kind, isLocal: standing.isLocal, allowed: standing.allowed) {
            return reason
        }
        if standing.providerMissing { return .notReady }
        if let limit = standing.limit {
            switch limit {
            case .daily: return .dailyLimit
            case .monthly: return .monthlyLimit
            case .trial: return .trialLimit
            }
        }
        if standing.paused { return .paused }
        return nil
    }

    /// Whose yes a request goes by. Sendable by hand: `UserDefaults` is
    /// safe to use from any thread and only isn't marked so.
    nonisolated enum Permission: @unchecked Sendable {
        /// The switch and the yes stored in these defaults: the app's way.
        case stored(UserDefaults)
        /// Given for this run by whoever started it (the bench's
        /// `--allow-cloud`); the stored yes is neither read nor written.
        case granted
    }

    /// The request may not go: the provider, its address, the switch or
    /// the yes is no longer what the dictation was checked against.
    nonisolated struct NotPermitted: Error, Equatable {
        let reason: SkipReason
    }

    /// The last check before a request is built, made in the same turn of
    /// the main actor as the building (`Summarizer.cleanDictation`). The
    /// dictation was checked a moment earlier, and in between its language
    /// was detected off the main actor: the person may meanwhile have
    /// chosen another provider, pointed this one elsewhere, taken the yes
    /// back or switched the whole thing off. Then nothing is sent.
    static func permit(route: Route, current: Route?, isLocal: Bool, permission: Permission) throws {
        guard current == route else { throw NotPermitted(reason: current == nil ? .provider : .consent) }
        guard case .stored(let defaults) = permission else { return }
        let allowed = DictationCleanupConsent(defaults: defaults).isAllowed(route.kind, destination: route.destination)
        if case .skip(let reason) = gate(enabled: defaults.bool(forKey: enabledKey), kind: route.kind,
                                         isLocal: isLocal, allowed: allowed) {
            throw NotPermitted(reason: reason)
        }
    }

    /// The providers that read the answer as plain text; the rest get the
    /// JSON envelope every text-shaped task gets.
    static func repliesInPlainText(_ kind: SummaryProviderKind) -> Bool {
        switch kind {
        case .daisySubscription, .anthropic, .daisyLocal: true
        default: false
        }
    }

    /// The local model with our polish (13.12.2026) answers in 1.5–2.5 s on
    /// this Mac and takes a few seconds more to load after a pause: twice
    /// the cloud's wait, so it isn't cut off mid-sentence.
    static func deadline(forCharacters characters: Int, kind: SummaryProviderKind) -> Duration {
        let base = deadline(forCharacters: characters)
        return kind == .daisyLocal ? base * 2 : base
    }

    /// Too short to have a context, or too long to come back in time.
    static func lengthSkip(_ text: String, kind: SummaryProviderKind) -> SkipReason? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < (repliesInPlainText(kind) ? minChars : envelopeMinChars) { return .short }
        if trimmed.utf16.count > maxChars { return .long }
        return nil
    }

    // MARK: - Whether the reply is whole

    /// Anthropic's `stop_reason`, for the two providers that read its
    /// stream: only `end_turn` is a whole answer. `max_tokens` and
    /// `refusal` arrive as HTTP 200 with text in them, so they are refused
    /// here by name; no stop reason at all is a stream that broke off.
    /// Which is which is DaisyCore's to say (`ending(stopReason:)`); the
    /// errors are the Mac's own, the ones `outcome(for:)` reads.
    static func requireFinished(stopReason: String?, provider: String) throws {
        switch ending(stopReason: stopReason) {
        case .finished: return
        case .truncated: throw SummaryProviderError.outputTruncated(provider: provider)
        case .refused: throw SummaryProviderError.refused(provider: provider)
        case .stopped(let other): throw UnfinishedReply(stopReason: other)
        case .interrupted:
            throw SummaryProviderError.streamInterrupted(provider: provider,
                                                         message: String(localized: "The answer was cut off"))
        }
    }

    // MARK: - Outcome

    nonisolated enum Outcome: Equatable, Sendable {
        /// The corrected text is used.
        case applied
        /// The answer is the text as it was.
        case unchanged
        /// Nothing came inside the deadline.
        case timeout
        /// An answer came and wasn't used.
        case rejected(Rejection)
        /// The request failed: the network, or the provider's own trouble.
        case failed
        /// Nothing was asked — or the provider said it won't, for a reason
        /// that is a state of things rather than a fault: no subscription,
        /// an allowance used up, a yes taken back.
        case skipped(SkipReason)

        var label: String {
            switch self {
            case .applied: "applied"
            case .unchanged: "unchanged"
            case .timeout: "timeout"
            case .rejected(let why): "rejected: \(why.rawValue)"
            case .failed: "failed"
            case .skipped(let why): "skipped: \(why.rawValue)"
            }
        }

        /// The provider didn't answer, as opposed to answering something
        /// unusable or saying why it won't: what `Breaker` counts.
        var isProviderFailure: Bool {
            self == .timeout || self == .failed
        }
    }

    /// What an error from the provider comes to. Only the network and the
    /// provider's own faults are failures (a model that can't be reached
    /// or isn't available among them: an MCP server that didn't answer
    /// comes up under that name). An answer cut off or declined
    /// is an answer; a subscription that isn't there, an allowance used
    /// up, a key that is missing or a yes taken back are states, each with
    /// its own name, and none of them is a reason to stop asking for five
    /// minutes.
    static func outcome(for error: any Error) -> Outcome {
        if let denied = error as? NotPermitted { return .skipped(denied.reason) }
        if error is UnfinishedReply { return .rejected(.stopped) }
        if let ours = error as? DaisySubscriptionError {
            switch ours {
            case .signedOut, .trialUsed, .subscriptionRequired, .consentNeeded: return .skipped(.noSubscription)
            case .dailyLimit: return .skipped(.dailyLimit)
            case .monthlyLimit: return .skipped(.monthlyLimit)
            case .trialLimit: return .skipped(.trialLimit)
            case .busy, .trialPaused: return .failed
            }
        }
        switch error as? SummaryProviderError {
        case .outputTruncated: return .rejected(.truncated)
        case .refused: return .rejected(.refused)
        case .unsupportedLanguage: return .skipped(.language)
        case .missingAPIKey: return .skipped(.notReady)
        case .transcriptTooShort: return .skipped(.short)
        default: return .failed
        }
    }

    /// The error's kind for the log: a name and a status, never its
    /// message — a provider's error body can quote the request.
    static func failureKind(_ error: any Error) -> String {
        if error is CancellationError { return "cancelled" }
        if error is NotPermitted { return "not permitted" }
        if let ours = error as? DaisySubscriptionError { return "daisy \(ours)" }
        if let url = error as? URLError { return "url \(url.code.rawValue)" }
        switch error as? SummaryProviderError {
        case .httpError(_, let status, _): return "http \(status)"
        case .missingAPIKey: return "no key"
        case .invalidResponse: return "invalid response"
        case .parseFailed: return "parse"
        case .modelUnavailable: return "model unavailable"
        case .transcriptTooShort: return "too short"
        case .contextOverflow: return "context overflow"
        case .outputTruncated: return "truncated"
        case .refused: return "refused"
        case .streamInterrupted: return "stream interrupted"
        case .timedOut: return "timed out"
        case .unsupportedLanguage: return "language"
        case nil: return String(describing: type(of: error))
        }
    }

    // MARK: - Breaker

    /// A provider that failed or ran out of time three times running is
    /// left alone for five minutes, then tried once: every dictation would
    /// otherwise wait the whole deadline for a service that is down. In
    /// memory only — a restart tries again. The moments come from the
    /// caller, so a test needs no waiting.
    nonisolated struct Breaker: Equatable, Sendable {
        static let threshold = 3
        static let pause: Duration = .seconds(5 * 60)

        private var failures: [SummaryProviderKind: Int] = [:]
        private var pausedUntil: [SummaryProviderKind: ContinuousClock.Instant] = [:]

        init() {}

        /// Whether `kind` may be asked now. After the pause this is the
        /// one trial: it failing pauses again, it answering clears the count.
        func allows(_ kind: SummaryProviderKind, at now: ContinuousClock.Instant) -> Bool {
            pausedUntil[kind].map { now >= $0 } ?? true
        }

        /// Only a timeout or a failure counts, and only an answer ends
        /// the count; a skip — nothing asked, or a state the provider
        /// named — is neither.
        mutating func record(_ outcome: Outcome, for kind: SummaryProviderKind, at now: ContinuousClock.Instant) {
            if case .skipped = outcome { return }
            guard outcome.isProviderFailure else {
                failures[kind] = nil
                pausedUntil[kind] = nil
                return
            }
            let count = (failures[kind] ?? 0) + 1
            failures[kind] = count
            if count >= Self.threshold { pausedUntil[kind] = now + Self.pause }
        }
    }

    // MARK: - Where the text was going

    /// What had the keyboard when the cleanup began: the app, and the
    /// field when Accessibility could name it.
    nonisolated struct InsertionTarget<Field: Equatable>: Equatable {
        var app: pid_t?
        var field: Field?
    }

    /// The person moved on while the answer was awaited: the text must
    /// not be typed into another field or another app. Two fields that
    /// could both be read are compared; when either couldn't (Chromium
    /// shows no focus, a busy app times out) the app in front decides —
    /// the rule `DictationPaste.deliverNow` goes by after its own wait.
    static func targetMoved<Field: Equatable>(from before: InsertionTarget<Field>,
                                              to after: InsertionTarget<Field>) -> Bool {
        if let was = before.field, let now = after.field { return was != now }
        return before.app != after.app
    }

    // MARK: - Running it

    private static let log = Logger(subsystem: "app.essazanov.Daisy", category: "Dictation")
    private static let signposter = OSSignposter(subsystem: "app.essazanov.Daisy", category: "Dictation")

    /// Ask `clean` for the corrected text and give it `deadline` to answer.
    /// Always returns a text to insert: the corrected one when it came in
    /// time and `validate` believes it, `text` itself otherwise.
    ///
    /// The request and the deadline race for one continuation, whoever
    /// comes first — not a task group, which waits for every child and so
    /// for a request that ignores its cancellation. The loser is cancelled
    /// and left to end by itself.
    ///
    /// `deadline` nil: no limit, for the bench, which measures slow
    /// answers instead of cutting them. `kind` is only named in the log.
    static func run<C: Clock<Duration>>(
        _ text: String,
        kind: SummaryProviderKind,
        deadline: Duration? = DictationCleanup.deadline,
        clock: C = ContinuousClock(),
        clean: @escaping @Sendable (String) async throws -> String
    ) async -> (text: String, outcome: Outcome) {
        let started = clock.now
        let interval = signposter.beginInterval("dictation_cleanup")
        let first = FirstAnswer<Result<String, any Error>?>()
        let work = Task<Void, Never> {
            do {
                first.resume(.success(try await clean(text)))
            } catch {
                first.resume(.failure(error))
            }
        }
        let timer = deadline.map { limit in
            Task<Void, Never> {
                try? await clock.sleep(for: limit)
                guard !Task.isCancelled else { return }
                first.resume(nil)
                work.cancel()
            }
        }
        let answer = await first.value()
        timer?.cancel()

        var result = text
        var failure = ""
        let outcome: Outcome
        switch answer {
        case nil:
            outcome = .timeout
        case .failure(let error):
            outcome = Self.outcome(for: error)
            if outcome == .failed { failure = " " + failureKind(error) }
        case .success(let reply):
            if let cleaned = await validated(reply, input: text) {
                // A space more or less at the ends is not a correction.
                if cleaned == text.trimmingCharacters(in: .whitespacesAndNewlines) {
                    outcome = .unchanged
                } else {
                    outcome = .applied
                    result = cleaned
                }
            } else {
                outcome = .rejected(.reply)
            }
        }
        signposter.endInterval("dictation_cleanup", interval)
        let ms = milliseconds(started.duration(to: clock.now))
        log.notice("Cleanup \(ms, privacy: .public) ms (\(kind.rawValue, privacy: .public), \(text.count, privacy: .public)→\(result.count, privacy: .public) chars, \(outcome.label, privacy: .public)\(failure, privacy: .public))")
        return (result, outcome)
    }

    /// A dictation that wasn't sent, in the log: without it «why wasn't
    /// this one fixed» has no answer. Not for the switch being off.
    static func logSkip(_ reason: SkipReason, kind: SummaryProviderKind?, chars: Int) {
        guard reason != .off else { return }
        log.notice("Cleanup skipped (\(kind?.rawValue ?? "none", privacy: .public), \(chars, privacy: .public) chars, \(reason.rawValue, privacy: .public))")
    }

    static func milliseconds(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }

    /// The dictation's language when it can be told from the text, off
    /// the main actor: only Apple's on-device model needs it, to not be
    /// asked for a language it doesn't write.
    @concurrent
    static func language(of text: String) async -> String? {
        LanguageDetector.detect(text)
    }
}

/// One value for whoever comes first; later ones are dropped. The value
/// may arrive before anyone waits for it.
nonisolated private final class FirstAnswer<Value: Sendable>: @unchecked Sendable {
    private enum State {
        case empty
        case waiting(CheckedContinuation<Value, Never>)
        case answered(Value)
        case taken
    }

    private let lock = NSLock()
    private var state = State.empty

    func resume(_ value: Value) {
        let waiter: CheckedContinuation<Value, Never>? = lock.withLock {
            switch state {
            case .empty:
                state = .answered(value)
                return nil
            case .waiting(let continuation):
                state = .taken
                return continuation
            case .answered, .taken:
                return nil
            }
        }
        waiter?.resume(returning: value)
    }

    func value() async -> Value {
        await withCheckedContinuation { continuation in
            let ready: Value? = lock.withLock {
                if case .answered(let value) = state {
                    state = .taken
                    return value
                }
                state = .waiting(continuation)
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}

// MARK: - The yes

/// The yes to send dictations to a provider that isn't on this Mac: one
/// per provider kind, and for the place that provider sends text to at the
/// moment it was given (`Summarizer.destination(of:)`: the kind, and for
/// Ollama, LM Studio and an MCP server their address). A provider chosen
/// later has none of its own and inherits nothing; the same provider
/// pointed at another server doesn't use the one it had. A yes stays until
/// it is taken back or the switch goes off, and until then it is listed in
/// Settings with its address, whichever provider is chosen now.
nonisolated struct DictationCleanupConsent {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// A yes as it is stored.
    nonisolated struct Grant: Equatable, Hashable, Sendable {
        let kind: SummaryProviderKind
        let destination: String

        /// The address the yes is for, when the provider has one of its
        /// own («10.0.0.5:11434»), and whether its model is a cloud one —
        /// read back out of `Summarizer.destination(kind:…)`. nil for a
        /// provider with one fixed destination.
        var endpoint: (host: String, cloudModel: Bool)? {
            let parts = destination.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count > 1 else { return nil }
            let address = parts[1]
            let host = address.range(of: "://").map { String(address[$0.upperBound...]) } ?? address
            return (host, parts.dropFirst(2).contains("cloud-model"))
        }
    }

    static func key(_ kind: SummaryProviderKind) -> String {
        "daisy.dictationCleanup.cloudAllowed.\(kind.rawValue)"
    }

    /// Where the «allow sending» notice was last shown for, so it comes
    /// once per provider and not with every dictation.
    static func noticeKey(_ kind: SummaryProviderKind) -> String {
        "daisy.dictationCleanup.consentNoticeShown.\(kind.rawValue)"
    }

    func isAllowed(_ kind: SummaryProviderKind, destination: String) -> Bool {
        guard let stored = defaults.string(forKey: Self.key(kind)), !stored.isEmpty else { return false }
        return stored == destination
    }

    func allow(_ kind: SummaryProviderKind, destination: String) {
        defaults.set(destination, forKey: Self.key(kind))
    }

    /// Takes a yes back; the notice may come again.
    func revoke(_ kind: SummaryProviderKind) {
        defaults.removeObject(forKey: Self.key(kind))
        defaults.removeObject(forKey: Self.noticeKey(kind))
    }

    /// The switch going off takes every yes with it: turning it on again
    /// asks again.
    func revokeAll() {
        for kind in SummaryProviderKind.allCases { revoke(kind) }
    }

    /// Every yes there is, whether or not it is for the provider chosen
    /// now or for the address that provider has now: a yes that would come
    /// back into force with a setting must be seen, and revocable, before
    /// it does.
    func grants() -> [Grant] {
        SummaryProviderKind.allCases.compactMap { kind in
            guard let stored = defaults.string(forKey: Self.key(kind)), !stored.isEmpty else { return nil }
            return Grant(kind: kind, destination: stored)
        }
    }

    /// True once per provider and destination: the first dictation that
    /// wasn't sent for want of a yes says so, the next ones don't.
    func shouldShowNotice(_ kind: SummaryProviderKind, destination: String) -> Bool {
        guard defaults.string(forKey: Self.noticeKey(kind)) != destination else { return false }
        defaults.set(destination, forKey: Self.noticeKey(kind))
        return true
    }
}

// MARK: - What is known of the provider

/// What the cleanup has learned about the providers since launch: the
/// breaker, and an allowance that ran out. In memory only. Observable, so
/// the caption in Settings says why dictations aren't being corrected.
@MainActor
@Observable
final class DictationCleanupStatus {
    static let shared = DictationCleanupStatus()

    /// An allowance the server said is used up, and until when it isn't
    /// asked about again: every dictation would otherwise go to the server
    /// only to be refused.
    struct Hold: Equatable {
        let kind: SummaryProviderKind
        let limit: DictationCleanup.Limit
        let until: ContinuousClock.Instant
    }

    /// A quarter of an hour: an allowance comes back at the server's
    /// midnight, which the Mac doesn't know, and one refused request in
    /// fifteen minutes is the price of noticing.
    nonisolated static let limitHold: Duration = .seconds(15 * 60)

    private(set) var breaker = DictationCleanup.Breaker()
    private(set) var hold: Hold?

    init() {}

    func isPaused(_ kind: SummaryProviderKind, at now: ContinuousClock.Instant = .now) -> Bool {
        !breaker.allows(kind, at: now)
    }

    func limit(for kind: SummaryProviderKind, at now: ContinuousClock.Instant = .now) -> DictationCleanup.Limit? {
        guard let hold, hold.kind == kind, now < hold.until else { return nil }
        return hold.limit
    }

    /// What a request came to. The breaker counts timeouts and failures;
    /// an allowance used up is held; an answer clears both.
    func record(_ outcome: DictationCleanup.Outcome, for kind: SummaryProviderKind, at now: ContinuousClock.Instant = .now) {
        breaker.record(outcome, for: kind, at: now)
        switch outcome {
        case .skipped(.dailyLimit): hold = Hold(kind: kind, limit: .daily, until: now + Self.limitHold)
        case .skipped(.monthlyLimit): hold = Hold(kind: kind, limit: .monthly, until: now + Self.limitHold)
        case .skipped(.trialLimit): hold = Hold(kind: kind, limit: .trial, until: now + Self.limitHold)
        case .applied, .unchanged, .rejected:
            if hold?.kind == kind { hold = nil }
        case .timeout, .failed, .skipped:
            break
        }
    }
}

@MainActor
extension DictationCleanup {
    /// Things as they stand now, read from the app's own objects: what
    /// `DictationPaste` gates a dictation on, and what the row in Settings
    /// writes its caption from.
    static func standing(
        summarizer: Summarizer? = nil, defaults: UserDefaults = .standard,
        account: DaisyAccountStore? = nil, status: DictationCleanupStatus? = nil,
        now: ContinuousClock.Instant = .now
    ) -> Standing {
        // nil is the app's own; a default of `.shared` would be read off
        // the main actor.
        let summarizer = summarizer ?? .shared
        let account = account ?? .shared
        let status = status ?? .shared
        var standing = Standing(enabled: defaults.bool(forKey: enabledKey))
        guard let route = summarizer.dictationCleanupRoute else { return standing }
        standing.route = route
        standing.isLocal = summarizer.isEffectivelyLocal(route.kind)
        standing.allowed = DictationCleanupConsent(defaults: defaults).isAllowed(route.kind, destination: route.destination)
        if route.kind == .daisySubscription {
            // From the last status read, never a request of its own: a
            // dictation doesn't wait on the account.
            standing.subscriptionActive = account.isSignedIn && account.hasAcknowledgedCloudDisclosure
                && account.subscription?.active == true
        }
        standing.providerMissing = route.kind == summarizer.providerKind && summarizer.availability.missing != nil
        standing.limit = status.limit(for: route.kind, at: now)
        standing.paused = status.isPaused(route.kind, at: now)
        return standing
    }
}

// MARK: - The caption in Settings

/// What the line under «Fix dictation by context» says: where dictations
/// go, or why they aren't being corrected — the gate's own answer
/// (`DictationCleanup.standingSkip`), so the line can't promise what the
/// gate refuses. The view only puts words to it.
nonisolated enum DictationCleanupCaption: Equatable, Sendable {
    /// The provider can't answer while someone waits.
    case tooSlow(SummaryProviderKind)
    /// The Daisy Subscription isn't there: signed out or not active.
    case needsSubscription
    /// On, and the provider isn't on this Mac and has no yes: nothing is sent.
    case notSentUntilAllowed(DictationCleanup.Route)
    /// The text and up to forty vocabulary words go there.
    case sent(DictationCleanup.Route)
    case notSetUp(SummaryProviderKind)
    case limitReached(DictationCleanup.Limit)
    case paused(SummaryProviderKind)
    case onThisMac

    /// `interactive`: the provider chosen, for naming one that can't do it.
    static func caption(
        for standing: DictationCleanup.Standing, interactive: SummaryProviderKind
    ) -> DictationCleanupCaption {
        // With the switch off the line says what turning it on would do,
        // so the gate is asked as if it were on.
        var asIfOn = standing
        asIfOn.enabled = true
        let reason = DictationCleanup.standingSkip(asIfOn)
        guard let route = standing.route else { return .tooSlow(interactive) }
        switch reason {
        case .provider: return .tooSlow(interactive)
        case .noSubscription: return .needsSubscription
        // Off, there is nothing being withheld yet: turning it on asks.
        case .consent: return standing.enabled ? .notSentUntilAllowed(route) : .sent(route)
        case .notReady where standing.enabled: return .notSetUp(route.kind)
        case .dailyLimit where standing.enabled: return .limitReached(.daily)
        case .monthlyLimit where standing.enabled: return .limitReached(.monthly)
        case .trialLimit where standing.enabled: return .limitReached(.trial)
        case .paused where standing.enabled: return .paused(route.kind)
        default: break
        }
        return standing.isLocal ? .onThisMac : .sent(route)
    }

    /// The «Allow sending to …» button goes with this line only.
    var offersToAllow: Bool {
        if case .notSentUntilAllowed = self { return true }
        return false
    }
}

// MARK: - One dictation, step by step

/// What happens to a dictation between recognition and the field, with
/// every effect handed in, so the order and the bookkeeping can be tested
/// without a history file, a voice profile or a field to type into.
/// `DictationPaste` hands in the real ones.
@MainActor
struct DictationSteps {
    struct Cleaned {
        var text: String
        var outcome: DictationCleanup.Outcome
        /// The person moved to another field or app while the answer was
        /// awaited.
        var targetMoved = false
    }

    /// The person's vocabulary and the brand layer, counted.
    var correct: (String) -> String
    /// Into the dictation history; the entry's id, to replace it later.
    var recordHistory: (String) -> UUID?
    var replaceHistory: (UUID, String) -> Void
    /// Into the voice-profile corpus.
    var appendCorpus: (String) -> Void
    var clean: (String) async -> Cleaned
    /// The person's spellings put back into a text a model wrote.
    var respell: (_ cleaned: String, _ corrected: String) -> String
    /// One more fix for the «fixes made by Daisy» count.
    var countCleanup: () -> Void
    var deliver: (String, _ targetMoved: Bool) async -> Void
    /// The entry is on its way to the field, and then there: a re-paste
    /// asked for in between must not put it in a second time
    /// (`DictationOrder.isInFlight`).
    var began: (UUID) -> Void = { _ in }
    var landed: (UUID) -> Void = { _ in }
    /// Bloom: the misheard terms put right on this Mac
    /// (`DictationBloom`), before the cleanup by context.
    var bloom: (String) async -> String = { $0 }
    /// «Ну» that fills a pause taken out, when the person asked for it
    /// (`DictationFillerNu`, 27.12).
    var dropFillerWords: (String) -> String = { $0 }

    /// The text is in the history and the corpus BEFORE the answer is
    /// awaited: quitting, or a crash, during those seconds must not take
    /// the dictation with it. The corpus keeps that text whatever comes —
    /// the profile learns the person's words, not a model's — and the
    /// history's entry is replaced when the corrected text is what lands,
    /// because a re-paste puts back what was pasted.
    func run(_ transcript: String) async {
        let heard = correct(transcript)
        let entry = recordHistory(heard)
        if let entry { began(entry) }
        appendCorpus(heard)
        // After the history and the corpus have the words as said: the
        // entry keeps them as `recognized` («Copy as recognized»), and
        // the profile learns how the person speaks. Before Bloom and the
        // model, which then read the text that will be pasted.
        let spoken = dropFillerWords(heard)
        if spoken != heard, let entry { replaceHistory(entry, spoken) }
        let corrected = await bloom(spoken)
        if corrected != spoken {
            if let entry { replaceHistory(entry, corrected) }
            countCleanup()
        }
        let cleaned = await clean(corrected)
        var pasted = corrected
        if cleaned.outcome == .applied {
            // A model may write a term its own way: the person's rules
            // have the last word.
            let respelled = respell(cleaned.text, corrected)
            if respelled != corrected {
                pasted = respelled
                if let entry { replaceHistory(entry, pasted) }
                countCleanup()
            }
        }
        await deliver(pasted, cleaned.targetMoved)
        if let entry { landed(entry) }
    }
}

/// Dictations go through their steps one after another, in the order they
/// were said: the cleanup may take up to its deadline, and a short
/// dictation said right after a long one must not overtake it into the
/// field.
///
/// It also knows which history entries are still on their way. The text
/// is in the history before the answer is awaited (so nothing is lost),
/// which makes it the newest entry while it hasn't landed yet: «Paste my
/// last dictation» pressed in those seconds would put the recognized text
/// in, and the corrected one would follow it. For an entry in flight the
/// re-paste does nothing — the dictation is about to land by itself, once.
@MainActor
final class DictationOrder {
    private var last: Task<Void, Never>?
    private var inFlight: Set<UUID> = []

    func began(_ entry: UUID) { inFlight.insert(entry) }
    func landed(_ entry: UUID) { inFlight.remove(entry) }
    func isInFlight(_ entry: UUID) -> Bool { inFlight.contains(entry) }

    func run(_ work: @escaping @MainActor () async -> Void) async {
        let previous = last
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        last = task
        await task.value
    }
}
