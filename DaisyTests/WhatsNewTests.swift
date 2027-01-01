// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WhatsNewTests.swift
//  DaisyTests
//
//  «What's New in Daisy» (Egor 22.10): once per edition after an update,
//  never on a fresh install. The edition of 28.11 is a paywall for the
//  Daisy Subscription: it doesn't open by itself for a subscriber, its
//  figures come from the two prices, and its button never buys before the
//  person has signed in and said yes to sending text — both asked in the
//  window, then on to the payment (30.11). A stubbed server, defaults of
//  the tests' own, no page opened.
//

import AppKit
import Foundation
import SwiftUI
import Testing
import struct DaisyCore.DaisySubscriptionStatus
@testable import Daisy

/// Its own stub, answering by the session's token and the path: every test
/// signs its store in with a token of its own, so suites running side by
/// side never get each other's answers. A sign-in carries no token yet, so
/// it is answered by the email it sends, which each test makes its own.
final class WhatsNewServerStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: (status: Int, body: String)] = [:]
    nonisolated(unsafe) private static var asked: [(token: String, path: String, body: String)] = []

    /// The answer for `path` (its last component) asked with `token`; any
    /// other request gets a 500.
    static func answer(_ token: String, _ path: String, _ status: Int, _ body: String) {
        lock.withLock { answers["\(token)/\(path)"] = (status, body) }
    }

    /// The answer for `path` asked without a session by the sign-in of `email`.
    static func answerSignIn(email: String, _ path: String, _ status: Int, _ body: String) {
        lock.withLock { answers["email:\(email)/\(path)"] = (status, body) }
    }

    /// What was asked with `token`: the paths, and what was sent to them.
    static func requests(_ token: String) -> [(path: String, body: String)] {
        lock.withLock { asked.filter { $0.token == token }.map { ($0.path, $0.body) } }
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WhatsNewServerStub.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var sent = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                sent.append(buffer, count: read)
            }
            stream.close()
        }
        let token = String((request.value(forHTTPHeaderField: "authorization") ?? "").dropFirst("Bearer ".count))
        let path = request.url?.lastPathComponent ?? ""
        var key = "\(token)/\(path)"
        if token.isEmpty,
           let email = (try? JSONSerialization.jsonObject(with: sent) as? [String: Any])?["email"] as? String {
            key = "email:\(email)/\(path)"
        }
        let next = Self.lock.withLock {
            Self.asked.append((token, path, String(decoding: sent, as: UTF8.self)))
            return Self.answers[key]
        } ?? (status: 500, body: "no stub")
        let response = HTTPURLResponse(url: request.url!, statusCode: next.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(next.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// An account for the window's tests: scratch defaults, the stubbed server,
/// a browser that opens nothing.
@MainActor
struct WhatsNewAccount {
    static let free = #"{"active":false,"sources":[],"trialRemaining":2}"#
    static let active = #"{"active":true,"sources":[{"source":"web","renewsAt":"2026-12-27T12:00:00.000Z","willRenew":true,"manageUrl":"https://whop.com/billing/manage/mber_x/"}],"trialRemaining":0}"#

    let token = "s1.\(UUID().uuidString).sig"
    let opened = OpenedPages()
    let store: DaisyAccountStore

    /// `status`: what GET /v1/subscription says, read once here; nil leaves
    /// the status unknown (and the server answering 500).
    init(defaults: UserDefaults, signedIn: Bool, consented: Bool, status: String? = nil) async {
        let opened = opened
        store = DaisyAccountStore(
            session: WhatsNewServerStub.session(),
            defaults: defaults,
            readStored: false,
            restoring: signedIn
                ? (token: token, account: DaisyAccountInfo(id: "acct", email: "anna@example.com", providers: ["email"]))
                : nil,
            openInBrowser: { opened.urls.append($0) },
            // Asked every ten minutes: the only reads are the tests' own.
            pollInterval: .seconds(600))
        if consented { store.acknowledgeCloudDisclosure() }
        if let status {
            WhatsNewServerStub.answer(token, "subscription", 200, status)
            if signedIn { await store.refreshSubscription() }
        }
    }

    var requests: [(path: String, body: String)] { WhatsNewServerStub.requests(token) }
}

@MainActor
struct WhatsNewTests {
    private let scratch = ScratchDefaults("WhatsNew")

    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    // MARK: When it opens

    @Test func opensOnceAfterAnUpdate() {
        let d = scratch.make()
        #expect(WhatsNew.shouldOpen(hasShownFirstRun: true, defaults: d))
        WhatsNew.markSeen(defaults: d)
        #expect(!WhatsNew.shouldOpen(hasShownFirstRun: true, defaults: d))
        // A later edition opens again.
        d.set("an-older-edition", forKey: WhatsNew.seenKey)
        #expect(WhatsNew.shouldOpen(hasShownFirstRun: true, defaults: d))
    }

    @Test func notDuringOnboarding() {
        let d = scratch.make()
        #expect(!WhatsNew.shouldOpen(hasShownFirstRun: false, defaults: d))
        // Finishing onboarding marks it seen (OnboardingTourController.finish).
        WhatsNew.markSeen(defaults: d)
        #expect(!WhatsNew.shouldOpen(hasShownFirstRun: true, defaults: d))
    }

    @Test("the recording's edition opens for someone who saw the subscription's, a subscriber too")
    func theEditionIsNew() throws {
        let d = scratch.make()
        #expect(WhatsNew.edition == "light-model-2027-01-b")
        d.set("subscription-2026-11", forKey: WhatsNew.seenKey)
        #expect(WhatsNew.shouldOpen(hasShownFirstRun: true, defaults: d))
        // It sells nothing: whether it opens no longer asks the account.
        let source = try String(contentsOf: Self.repositoryRoot.appendingPathComponent("Daisy/WhatsNew.swift"), encoding: .utf8)
        let presenter = try #require(source.components(separatedBy: "struct WhatsNewPresenter").last?
            .components(separatedBy: "// MARK: - What «Subscribe» does").first)
        #expect(presenter.contains("WhatsNewRecordingSheet()"))
        #expect(!presenter.contains("subscription"), "the presenter reads the account again")
    }

    @Test("the recording's edition: every line in both languages, no full stop at the end, and no word that the window under the icon is gone")
    func theRecordingEditionsLines() throws {
        let url = Self.repositoryRoot.appendingPathComponent("Daisy/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: [String: Any]])
        let keys = WhatsNewRecordingCopy.Key.allCases.map(\.rawValue) + WhatsNewPagesCopy.Key.allCases.map(\.rawValue)
        for key in keys {
            let entry = try #require(strings[key], "\(key)")
            #expect(entry["extractionState"] as? String == "manual")
            let localizations = try #require(entry["localizations"] as? [String: [String: Any]])
            for language in ["en", "ru"] {
                let value = try #require((localizations[language]?["stringUnit"] as? [String: Any])?["value"] as? String,
                                         "\(key) in \(language)")
                #expect(!value.isEmpty && !value.hasSuffix(".") && !value.hasSuffix("!"), "\(value)")
                // Written while the window under the icon still shipped; the
                // pages tell what is new, not what went.
                for gone in ["no longer", "gone", "removed", "больше нет", "убрали", "исчез"] {
                    #expect(!value.localizedCaseInsensitiveContains(gone), "\(value)")
                }
            }
        }
        // A Mac in the light mode has no live transcript, and isn't promised one.
        #expect(WhatsNewRecordingCopy.title(lowMemory: true) == .titleLowMemory)
        #expect(WhatsNewRecordingCopy.line(lowMemory: true) == .lineLowMemory)
        #expect(WhatsNewRecordingCopy.title(lowMemory: false) == .title)
        let light = try #require(strings["whatsNew.recording.lowMemory.title"]?["localizations"] as? [String: [String: Any]])
        let lightTitle = try #require((light["en"]?["stringUnit"] as? [String: Any])?["value"] as? String)
        #expect(!lightTitle.localizedCaseInsensitiveContains("live"))
        // What it still stands on: the live page exists.
        for file in ["Daisy/LiveRecordingView.swift"] {
            #expect(FileManager.default.fileExists(atPath: Self.repositoryRoot.appendingPathComponent(file).path), "\(file)")
        }
    }

    @Test("a page is shown only to someone it is true for")
    func thePagesFollowThePerson() {
        // Someone who saw the edition before: the two moves and no more.
        #expect(WhatsNewAudience().pages == [.records, .dictionary])
        // Someone who updated past it: its pages follow, without the
        // menu's, whose bar the moves have shown.
        #expect(WhatsNewAudience(missedLast: true).pages == [.records, .dictionary, .transcript, .bloom, .cloud])
        // A build where nothing moved is the edition before, as it was.
        #expect(WhatsNewAudience(sections: false).pages == [.menu, .transcript, .bloom, .cloud])
        // Seen is this edition or the one before it; anything else missed it.
        let suite = "WhatsNewTests.missed.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(WhatsNew.missedPrevious(defaults: defaults))
        defaults.set("subscription-2026-11", forKey: WhatsNew.seenKey)
        #expect(WhatsNew.missedPrevious(defaults: defaults))
        defaults.set(WhatsNew.previousEdition, forKey: WhatsNew.seenKey)
        #expect(!WhatsNew.missedPrevious(defaults: defaults))
        defaults.set(WhatsNew.edition, forKey: WhatsNew.seenKey)
        #expect(!WhatsNew.missedPrevious(defaults: defaults))
        // Light is offered: its page alone for someone who saw the moves,
        // and first for someone who didn't.
        #expect(WhatsNewAudience(light: true).pages == [.light])
        #expect(WhatsNewAudience(light: true, missedSections: true).pages == [.light, .records, .dictionary])
        #expect(WhatsNewAudience(light: true, missedSections: true, missedLast: true).pages
            == [.light, .records, .dictionary, .transcript, .bloom, .cloud])
        // Nothing new for someone who saw the moves and isn't offered
        // Light: the window doesn't open by itself.
        #expect(!WhatsNewAudience().hasNews)
        #expect(WhatsNewAudience(light: true).hasNews)
        #expect(WhatsNewAudience(missedSections: true).hasNews)
        defaults.set(WhatsNew.sectionsEdition, forKey: WhatsNew.seenKey)
        #expect(!WhatsNew.missedSections(defaults: defaults) && !WhatsNew.missedPrevious(defaults: defaults))
        defaults.set(WhatsNew.previousEdition, forKey: WhatsNew.seenKey)
        #expect(WhatsNew.missedSections(defaults: defaults))
        // A release without the top bar: the page about it is out.
        #expect(WhatsNewAudience(sections: false, topMenu: false).pages == [.transcript, .bloom, .cloud])
        // A Mac where Bloom doesn't run.
        #expect(WhatsNewAudience(sections: false, bloom: false).pages == [.menu, .transcript, .cloud])
        // A subscriber the server offers no cloud: nothing to turn on.
        #expect(WhatsNewAudience(sections: false, cloudMeetings: false, cloudDictation: false).pages == [.menu, .transcript, .bloom])
        // Without the subscription the cloud is what the subscription has.
        let outside = WhatsNewAudience(sections: false, subscribed: false, cloudMeetings: false, cloudDictation: false)
        #expect(outside.pages.last == .cloud)
        #expect(WhatsNewPagesCopy.cloudLine(for: outside) == .cloudSubscriptionLine)
        // Dictation is in the words only for a subscriber who is offered it.
        let meetingsOnly = WhatsNewAudience(cloudDictation: false)
        #expect(!meetingsOnly.cloudNamesDictation)
        #expect(WhatsNewPagesCopy.cloudLine(for: meetingsOnly) == .cloudMeetingsLine)
        #expect(WhatsNewPagesCopy.cloudLine(for: WhatsNewAudience()) == .cloudLine)
        // The transcript's page keeps the light mode's words.
        #expect(WhatsNewPagesCopy.title(.transcript, for: WhatsNewAudience(lowMemory: true))
            == WhatsNewRecordingCopy.text(.titleLowMemory))
    }

    @Test("Light is offered only where it writes no worse, and never to someone who has it")
    func lightIsOfferedWhereItIsNoWorse() throws {
        for language in ["ru", "ru-RU", "uk", "uk-UA", "fr", "de-DE", "ko", "zh-Hans", "zh_TW"] {
            #expect(LightModelOffer.offers(engine: .parakeet, language: language), "\(language)")
            #expect(LightModelOffer.offers(engine: .whisper, language: language), "\(language)")
            #expect(!LightModelOffer.offers(engine: .tinyasr, language: language), "\(language)")
        }
        // Measured worse than what they have, or too close to call (31.12).
        for language in ["en", "en-US", "es", "it", "pt-BR", "pl", "ja", "", "auto"] {
            #expect(!LightModelOffer.offers(engine: .parakeet, language: language), "\(language)")
        }
        // The size on the page is the manifest's: the pack and its VAD.
        let catalog = try MacModelHosting.catalog()
        #expect(LightModelOffer.megabytes(for: "ru", catalog: catalog) == 35)
        #expect(LightModelOffer.megabytes(for: "zh", catalog: catalog) == 39)
        #expect(LightModelOffer.megabytes(for: "xx", catalog: catalog) == 35)
        // The title is the size of this person's download.
        let russianAudience = WhatsNewAudience(light: true, lightLanguage: "ru", lightMegabytes: 35)
        let frenchAudience = WhatsNewAudience(light: true, lightLanguage: "fr", lightMegabytes: 34)
        #expect(WhatsNewPagesCopy.title(.light, for: russianAudience).contains("35"))
        #expect(WhatsNewPagesCopy.title(.light, for: frenchAudience).contains("34"))
        // Russian is told how it writes; the others which language it writes.
        let russian = WhatsNewPagesCopy.line(.light, for: russianAudience)
        let french = WhatsNewPagesCopy.line(.light, for: frenchAudience)
        #expect(french != russian && !french.contains("%") && !russian.contains("%"))
        // Ukrainian is offered with the other languages' words.
        let ukrainian = WhatsNewPagesCopy.line(.light, for: WhatsNewAudience(light: true, lightLanguage: "uk", lightMegabytes: 35))
        #expect(ukrainian != russian && ukrainian != french)
        // The page says only what is good: no «but», nothing sent elsewhere.
        let strings = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Self.repositoryRoot.appendingPathComponent("Daisy/Localizable.xcstrings"))) as? [String: Any])
        let entries = try #require(strings["strings"] as? [String: [String: Any]])
        let line = try #require(entries["whatsNew.light.line.russian"]?["localizations"] as? [String: [String: Any]])
        let other = try #require(entries["whatsNew.light.line"]?["localizations"] as? [String: [String: Any]])
        for language in ["en", "ru"] {
            for entry in [line, other] {
                let value = try #require((entry[language]?["stringUnit"] as? [String: Any])?["value"] as? String)
                for bad in ["one language", "один язык", " but ", " но ", "Faster", "Быстрее", "keep", "оставь"] {
                    #expect(!value.contains(bad), "\(value)")
                }
                #expect(!value.hasSuffix("."), "\(value)")
            }
        }
    }

    @Test("Whoever saw the first Light page sees the redrawn one once, without the moves again")
    func theRedrawnLightPageOpensOnceMore() {
        let defaults = scratch.make()
        defaults.set(WhatsNew.firstLightEdition, forKey: WhatsNew.seenKey)
        #expect(WhatsNew.shouldOpen(hasShownFirstRun: true, defaults: defaults))
        #expect(!WhatsNew.missedSections(defaults: defaults))
        #expect(!WhatsNew.missedPrevious(defaults: defaults))
        WhatsNew.markSeen(defaults: defaults)
        #expect(!WhatsNew.shouldOpen(hasShownFirstRun: true, defaults: defaults))
    }

    @Test("the Daisy key's bubble waits while the window is on its way or up, and no longer")
    func theBubbleWaitsForTheWindow() {
        // Due and not decided yet this launch: it is about to open.
        #expect(WhatsNew.isAhead(due: true, settled: false, showing: false))
        #expect(WhatsNew.isAhead(due: true, settled: true, showing: true))
        #expect(WhatsNew.isAhead(due: false, settled: true, showing: true), "opened by hand")
        // Closed (seen), marked seen for a subscriber, or put off: the bubble's turn.
        #expect(!WhatsNew.isAhead(due: false, settled: true, showing: false))
        #expect(!WhatsNew.isAhead(due: true, settled: true, showing: false))
        // Nothing due at all: never waited for.
        #expect(!WhatsNew.isAhead(due: false, settled: false, showing: false))
        let key = try? String(contentsOf: Self.repositoryRoot.appendingPathComponent("Daisy/DaisyKey.swift"), encoding: .utf8)
        #expect(key?.contains("WhatsNew.isAhead(hasShownFirstRun: settings.hasShownFirstRun)") == true)
    }

    @Test func keycapsShowThePersonsKey() {
        #expect(WhatsNewKeycaps.caps(for: .ctrlOpt).map(\.glyph) == ["⌃", "⌥"])
        #expect(WhatsNewKeycaps.caps(for: .rightCommand).map(\.glyph) == ["⌘"])
        #expect(WhatsNewKeycaps.caps(for: .ctrlOptD).map(\.glyph) == ["⌃", "⌥", "D"])
        #expect(WhatsNewKeycaps.caps(for: .ctrlShiftD).map(\.glyph) == ["⌃", "⇧", "D"])
        #expect(WhatsNewKeycaps.caps(for: .ctrlOptCmdD).map(\.glyph) == ["⌃", "⌥", "⌘", "D"])
        #expect(WhatsNewKeycaps.caps(for: .fn).map(\.glyph) == ["fn"])
    }

    // MARK: The prices and what is worked out from them

    @Test("the two amounts are written once, and Settings shows them as it did")
    func thePricesHaveOneSource() throws {
        #expect(DaisyAccountStore.Plan.month.price == Decimal(string: "7.99"))
        #expect(DaisyAccountStore.Plan.year.price == Decimal(string: "59.99"))
        // The decimal mark is the language's, not the region's.
        #expect(DaisyAccountStore.Plan.priceText(DaisyAccountStore.Plan.month.price, language: "en") == "$7.99")
        #expect(DaisyAccountStore.Plan.priceText(DaisyAccountStore.Plan.month.price, language: "ru") == "$7,99")
        #expect(DaisyAccountStore.Plan.priceText(DaisyAccountStore.Plan.year.price, language: "ru") == "$59,99")
        #expect(DaisyAccountStore.Plan.priceText(5, language: "en") == "$5.00")
        // No screen writes an amount out: the row of Settings and the window read the plan's.
        for file in ["Daisy/DaisySubscriptionSettings.swift", "Daisy/WhatsNew.swift"] {
            let source = try String(contentsOf: Self.repositoryRoot.appendingPathComponent(file), encoding: .utf8)
            #expect(!source.contains("7.99") && !source.contains("59.99"), "\(file) writes a price out")
        }
        let catalog = try Self.catalog()
        #expect(catalog["$7.99 a month"] == nil && catalog["$59.99 a year"] == nil)
        #expect(catalog["%@ a month"] == "%@ в месяц")
        #expect(catalog["%@ a year"] == "%@ в год")
    }

    /// With `-testLanguage en`, as the suites run.
    @Test func thePlanRowReadsAsBefore() throws {
        try #require(Bundle.main.preferredLocalizations.first == "en")
        #expect(DaisyAccountStore.Plan.month.priceLine == "$7.99 a month")
        #expect(DaisyAccountStore.Plan.year.priceLine == "$59.99 a year")
    }

    /// Whatever language the suites run in: the Russian catalog's own
    /// lines, with the amounts as Russian writes them.
    @Test func thePriceLinesInRussian() throws {
        let ru = try #require(Bundle.main.path(forResource: "ru", ofType: "lproj").flatMap(Bundle.init(path:)))
        func line(_ key: String, _ amount: Decimal) -> String {
            String(format: ru.localizedString(forKey: key, value: nil, table: nil),
                   DaisyAccountStore.Plan.priceText(amount, language: "ru"))
        }
        #expect(line("%@ a month", DaisyAccountStore.Plan.month.price) == "$7,99 в месяц")
        #expect(line("%@ a year", DaisyAccountStore.Plan.year.price) == "$59,99 в год")
        #expect(line("%@ a month", DaisyPlanMath.perMonth(yearly: DaisyAccountStore.Plan.year.price)) == "$5,00 в месяц")
    }

    @Test("the saving is rounded down and the month's share is to the cent, as on the iPhone")
    func thePlanFigures() {
        let month = DaisyAccountStore.Plan.month.price, year = DaisyAccountStore.Plan.year.price
        // 12 × 7.99 = 95.88; 35.89 less is 37.43 %.
        #expect(DaisyPlanMath.savingsPercent(monthly: month, yearly: year) == 37)
        // 59.99 / 12 = 4.999…
        #expect(DaisyPlanMath.perMonth(yearly: year) == Decimal(string: "5.00"))
        // Down, never up: 16.67 % is 16, 49.99 % is 49.
        #expect(DaisyPlanMath.savingsPercent(monthly: 10, yearly: 100) == 16)
        #expect(DaisyPlanMath.savingsPercent(monthly: 10, yearly: Decimal(string: "60.01")!) == 49)
        // Nothing saved: no badge. Neither for under one percent, nor without a monthly price.
        #expect(DaisyPlanMath.savingsPercent(monthly: 10, yearly: 120) == nil)
        #expect(DaisyPlanMath.savingsPercent(monthly: 10, yearly: 130) == nil)
        #expect(DaisyPlanMath.savingsPercent(monthly: 10, yearly: Decimal(string: "119.50")!) == nil)
        #expect(DaisyPlanMath.savingsPercent(monthly: 0, yearly: 0) == nil)
        #expect(DaisyPlanMath.perMonth(yearly: 100) == Decimal(string: "8.33"))
        #expect(DaisyPlanMath.perMonth(yearly: 119) == Decimal(string: "9.92"))
    }

    // MARK: What «Subscribe» does

    @Test("the button buys only for someone signed in who said yes to sending text; what is missing is asked in the window")
    func theButtonsDecision() {
        typealias S = WhatsNewSubscribe
        #expect(S.action(signedIn: true, consented: true, active: false, awaitingPayment: false) == .checkout)
        // Buying is never the yes: it is asked first, before signing in, as Settings ask it.
        #expect(S.action(signedIn: false, consented: false, active: nil, awaitingPayment: false) == .askConsent)
        #expect(S.action(signedIn: true, consented: false, active: false, awaitingPayment: false) == .askConsent)
        #expect(S.action(signedIn: true, consented: false, active: nil, awaitingPayment: false) == .askConsent)
        // The yes given, no account: signing in, in the window.
        #expect(S.action(signedIn: false, consented: true, active: nil, awaitingPayment: false) == .signIn)
        // A status not known buys nothing: it is read first.
        #expect(S.action(signedIn: true, consented: true, active: nil, awaitingPayment: false) == .readStatus)
        // Never a second purchase, never a second page.
        for signedIn in [true, false] {
            for consented in [true, false] {
                #expect(S.action(signedIn: signedIn, consented: consented, active: true, awaitingPayment: false) == .subscribed)
                #expect(S.action(signedIn: signedIn, consented: consented, active: true, awaitingPayment: true) == .subscribed)
                #expect(S.action(signedIn: signedIn, consented: consented, active: false, awaitingPayment: true) == .awaitingPayment)
            }
        }
    }

    @Test("signed out: nothing is bought, no other screen opens, and the window asks for the yes, then the sign-in")
    func signedOutIsAskedInTheWindow() async {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: false, consented: false)
        #expect(account.store.chosenPlan == .month)
        var settingsOpened = 0
        #expect(await WhatsNewSubscribe.run(plan: .year, store: account.store) { settingsOpened += 1 } == .needsConsent)
        account.store.acknowledgeCloudDisclosure()
        #expect(await WhatsNewSubscribe.run(plan: .year, store: account.store) { settingsOpened += 1 } == .needsSignIn)
        #expect(settingsOpened == 0)
        // The plan picked is the one the row of Settings shows, should the person go there.
        #expect(account.store.chosenPlan == .year)
        #expect(account.opened.urls.isEmpty && !account.store.awaitingPayment)
    }

    @Test("signed in without the yes to sending text: asked in the window, no page, nothing asked of the server")
    func withoutConsentIsAskedInTheWindow() async {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: false, status: WhatsNewAccount.free)
        WhatsNewServerStub.answer(account.token, "checkout", 200, #"{"url":"https://whop.com/checkout/plan_x"}"#)
        var settingsOpened = 0
        let outcome = await WhatsNewSubscribe.run(plan: .month, store: account.store) { settingsOpened += 1 }
        #expect(outcome == .needsConsent && settingsOpened == 0)
        #expect(account.store.chosenPlan == .month)
        #expect(account.opened.urls.isEmpty && !account.store.awaitingPayment)
        #expect(!account.requests.contains { $0.path == "checkout" })
    }

    /// A signed-out account and what the server will say once it signs in
    /// with an email code: a session of its own, «not subscribed», a page.
    private func signingInAccount() async -> (account: WhatsNewAccount, session: String, email: String) {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: false, consented: false)
        let session = "s1.\(UUID().uuidString).sig"
        let email = "\(UUID().uuidString)@example.com"
        WhatsNewServerStub.answerSignIn(email: email, "verify", 200,
                                  #"{"sessionToken":"\#(session)","account":{"id":"acct","email":"\#(email)","providers":["email"]}}"#)
        WhatsNewServerStub.answer(session, "subscription", 200, WhatsNewAccount.free)
        WhatsNewServerStub.answer(session, "checkout", 200, #"{"url":"https://whop.com/checkout/plan_x"}"#)
        return (account, session, email)
    }

    @Test("from a signed-out click to the payment page: the yes, the sign-in, then the plan picked, through what the window's alert and sheet call")
    func signingInGoesOnToTheCheckout() async throws {
        let (account, session, email) = await signingInAccount()
        let purchase = WhatsNewPurchase()
        var settingsOpened = 0
        let open: @MainActor () -> Void = { settingsOpened += 1 }
        await purchase.subscribe(plan: .year, store: account.store, openSettings: open)?.value
        #expect(purchase.step == .consent && purchase.error == nil)
        // Only the question asked is answered: a sign-in that isn't asked yet does nothing.
        #expect(purchase.signedIn(plan: .year, store: account.store, openSettings: open) == nil)
        // «Continue» in the question.
        await purchase.consentGiven(plan: .year, store: account.store, openSettings: open)?.value
        #expect(account.store.hasAcknowledgedCloudDisclosure)
        #expect(purchase.step == .signIn && settingsOpened == 0)
        // The sheet signs in and calls its onDone.
        try await account.store.verifyEmail(email, code: "123456")
        #expect(account.store.isSignedIn && account.store.subscription?.active == false)
        await purchase.signedIn(plan: .year, store: account.store, openSettings: open)?.value
        #expect(purchase.step == nil && purchase.error == nil)
        let asked = WhatsNewServerStub.requests(session).filter { $0.path == "checkout" }
        #expect(asked.count == 1)
        let body = try JSONSerialization.jsonObject(with: Data(try #require(asked.first).body.utf8)) as? [String: String]
        #expect(body == ["plan": "year"])
        #expect(account.opened.urls == [URL(string: "https://whop.com/checkout/plan_x")!])
        // Then Settings, where the wait for the payment shows.
        #expect(settingsOpened == 1 && account.store.awaitingPayment)
        account.store.stopWaitingForPayment()
        account.store.signOut()
    }

    @Test("Cancel on the sign-in sheet has the last word: a sign-in finishing after it opens no payment page")
    func aCancelledSignInBuysNothing() async throws {
        let (account, session, email) = await signingInAccount()
        account.store.acknowledgeCloudDisclosure()
        let purchase = WhatsNewPurchase()
        var settingsOpened = 0
        let open: @MainActor () -> Void = { settingsOpened += 1 }
        await purchase.subscribe(plan: .month, store: account.store, openSettings: open)?.value
        #expect(purchase.step == .signIn)
        // Cancel closes the sheet while the sign-in is still on its way…
        purchase.dismissed(.signIn)
        #expect(purchase.step == nil)
        // …and the server's answer saves the session anyway.
        try await account.store.verifyEmail(email, code: "123456")
        #expect(account.store.isSignedIn)
        #expect(purchase.signedIn(plan: .month, store: account.store, openSettings: open) == nil)
        #expect(!WhatsNewServerStub.requests(session).contains { $0.path == "checkout" })
        #expect(account.opened.urls.isEmpty && settingsOpened == 0 && !account.store.awaitingPayment)
        // The question's Cancel, likewise: no yes, nothing asked.
        let other = await WhatsNewAccount(defaults: scratch.make(), signedIn: false, consented: false)
        await purchase.subscribe(plan: .month, store: other.store, openSettings: open)?.value
        #expect(purchase.step == .consent)
        purchase.dismissed(.consent)
        #expect(purchase.consentGiven(plan: .month, store: other.store, openSettings: open) == nil)
        #expect(!other.store.hasAcknowledgedCloudDisclosure)
        account.store.signOut()
    }

    @Test("the sheet's onDone never comes after Cancel, and the window's closures call the purchase's own steps")
    func theWiringIsThePurchases() throws {
        let rows = try String(contentsOf: Self.repositoryRoot.appendingPathComponent("Daisy/DaisySubscriptionSettings.swift"), encoding: .utf8)
        #expect(rows.contains("if try await job(), !Task.isCancelled { onDone() }"))
        let window = try String(contentsOf: Self.repositoryRoot.appendingPathComponent("Daisy/WhatsNew.swift"), encoding: .utf8)
        #expect(window.contains("purchase.consentGiven(plan: plan, store: store, openSettings: openSettings)"))
        #expect(window.contains("purchase.signedIn(plan: plan, store: store, openSettings: openSettings)"))
        #expect(window.contains("purchase.dismissed(.signIn)") && window.contains("purchase.dismissed(.consent)"))
    }

    @Test("signed in, a subscriber after all: nothing to buy, and the window shows it instead of another screen")
    func aSubscriberFoundOnSigningInBuysNothing() async {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: true, status: WhatsNewAccount.active)
        var settingsOpened = 0
        #expect(await WhatsNewSubscribe.run(plan: .year, store: account.store) { settingsOpened += 1 } == .done)
        #expect(settingsOpened == 0 && account.opened.urls.isEmpty)
        #expect(!account.requests.contains { $0.path == "checkout" })
        // Not the window's to change: the row keeps its own choice.
        #expect(account.store.chosenPlan == .month)
    }

    @Test("the plan chosen in the window is the plan the checkout is asked for", arguments: [DaisyAccountStore.Plan.year, .month])
    func buysTheChosenPlan(plan: DaisyAccountStore.Plan) async throws {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: true, status: WhatsNewAccount.free)
        WhatsNewServerStub.answer(account.token, "checkout", 200, #"{"url":"https://whop.com/checkout/plan_x"}"#)
        let outcome = await WhatsNewSubscribe.run(plan: plan, store: account.store) {}
        #expect(outcome == .done)
        let asked = account.requests.filter { $0.path == "checkout" }
        #expect(asked.count == 1)
        let sent = try #require(asked.first).body
        let body = try JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: String]
        #expect(body == ["plan": plan.rawValue], "\(sent)")
        #expect(account.store.chosenPlan == plan)
        #expect(account.opened.urls == [URL(string: "https://whop.com/checkout/plan_x")!])
        account.store.stopWaitingForPayment()
    }

    @Test("a status not known is read first: no answer buys nothing and says so in the window")
    func anUnknownStatusIsReadFirst() async {
        // Signed in with the yes, and the server not answering.
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: true)
        WhatsNewServerStub.answer(account.token, "checkout", 200, #"{"url":"https://whop.com/checkout/plan_x"}"#)
        #expect(account.store.subscription == nil)
        var settingsOpened = 0
        let outcome = await WhatsNewSubscribe.run(plan: .year, store: account.store) { settingsOpened += 1 }
        #expect(outcome == .failed(DaisyAccountFailure.server.localizedDescription))
        #expect(settingsOpened == 0)
        #expect(account.opened.urls.isEmpty && !account.store.awaitingPayment)
        #expect(!account.requests.contains { $0.path == "checkout" })
        #expect(account.requests.contains { $0.path == "subscription" })
        // The server back, saying «not subscribed»: the same click buys.
        WhatsNewServerStub.answer(account.token, "subscription", 200, WhatsNewAccount.free)
        #expect(await WhatsNewSubscribe.run(plan: .year, store: account.store) { settingsOpened += 1 } == .done)
        #expect(account.opened.urls.count == 1 && settingsOpened == 1)
        account.store.stopWaitingForPayment()
    }

    @Test("a double click, or Return held down, opens one payment page")
    func oneClickAtATime() async throws {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: true, status: WhatsNewAccount.free)
        WhatsNewServerStub.answer(account.token, "checkout", 200, #"{"url":"https://whop.com/checkout/plan_x"}"#)
        let purchase = WhatsNewPurchase()
        var settingsOpened = 0
        let first = try #require(purchase.subscribe(plan: .year, store: account.store, openSettings: { settingsOpened += 1 }))
        #expect(purchase.isWorking)
        // While the first is on its way, nothing more is started.
        #expect(purchase.subscribe(plan: .year, store: account.store, openSettings: { settingsOpened += 1 }) == nil)
        #expect(purchase.subscribe(plan: .month, store: account.store, openSettings: { settingsOpened += 1 }) == nil)
        await first.value
        #expect(!purchase.isWorking && purchase.error == nil)
        #expect(account.requests.filter { $0.path == "checkout" }.count == 1)
        #expect(account.opened.urls.count == 1 && settingsOpened == 1)
        #expect(account.store.chosenPlan == .year)
        account.store.stopWaitingForPayment()
    }

    @Test("a failed checkout shows its words on the button's own state, and the next click is taken")
    func aFailedClickCanBeRepeated() async throws {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: true, status: WhatsNewAccount.free)
        WhatsNewServerStub.answer(account.token, "checkout", 503, #"{"error":"unavailable"}"#)
        let purchase = WhatsNewPurchase()
        let failed = try #require(purchase.subscribe(plan: .year, store: account.store, openSettings: {}))
        await failed.value
        #expect(purchase.error == DaisyAccountFailure.checkoutUnavailable.localizedDescription)
        #expect(!purchase.isWorking)
        WhatsNewServerStub.answer(account.token, "checkout", 200, #"{"url":"https://whop.com/checkout/plan_x"}"#)
        let again = try #require(purchase.subscribe(plan: .year, store: account.store, openSettings: {}))
        await again.value
        #expect(purchase.error == nil && account.opened.urls.count == 1)
        account.store.stopWaitingForPayment()
    }

    @Test("signed in with the yes: the page opens, then Settings with the wait showing, and the payment turns the switch")
    func aPaymentSeenWhileTheWaitShowsTurnsTheSwitch() async throws {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: true, status: WhatsNewAccount.free)
        WhatsNewServerStub.answer(account.token, "checkout", 200, #"{"url":"https://whop.com/checkout/plan_x"}"#)
        var paid = 0
        account.store.onPaid = { paid += 1 }
        var settingsOpened = 0
        var pageWasOpenBySettings = false
        let outcome = await WhatsNewSubscribe.run(plan: .year, store: account.store) {
            settingsOpened += 1
            // Settings come up with the wait already showing.
            pageWasOpenBySettings = account.store.awaitingPayment && !account.opened.urls.isEmpty
        }
        #expect(outcome == .done && settingsOpened == 1 && pageWasOpenBySettings)
        #expect(account.opened.urls == [URL(string: "https://whop.com/checkout/plan_x")!])
        // A click while that page is waited for opens no second one: Settings, with the wait.
        #expect(await WhatsNewSubscribe.run(plan: .month, store: account.store) { settingsOpened += 1 } == .done)
        #expect(settingsOpened == 2 && account.opened.urls.count == 1)
        #expect(account.requests.filter { $0.path == "checkout" }.count == 1)
        // Paid while the wait shows: `onPaid`, which turns the subscription's switch on.
        WhatsNewServerStub.answer(account.token, "subscription", 200, WhatsNewAccount.active)
        await account.store.refreshSubscription()
        #expect(paid == 1 && !account.store.awaitingPayment)
    }

    @Test("a checkout that fails says so in the window: Settings don't open, nothing is waited for")
    func aFailedCheckoutIsSaid() async {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: true, status: WhatsNewAccount.free)
        WhatsNewServerStub.answer(account.token, "checkout", 503, #"{"error":"unavailable"}"#)
        var settingsOpened = 0
        let outcome = await WhatsNewSubscribe.run(plan: .year, store: account.store) { settingsOpened += 1 }
        #expect(outcome == .failed(DaisyAccountFailure.checkoutUnavailable.localizedDescription))
        #expect(settingsOpened == 0)
        #expect(account.opened.urls.isEmpty && !account.store.awaitingPayment)
    }

    @Test("the «Plan» row of Settings picks the store's plan, so the window's choice is the one shown there")
    func theRowReadsTheStoresPlan() throws {
        let rows = try String(contentsOf: Self.repositoryRoot.appendingPathComponent("Daisy/DaisySubscriptionSettings.swift"),
                              encoding: .utf8)
        #expect(rows.contains("selection: $store.chosenPlan"))
        #expect(rows.contains("let picked = store.chosenPlan"))
        #expect(!rows.contains("@State private var plan"))
    }

    // MARK: What it shows

    /// Out of the window for now (Egor 30.11), kept in the app for when it comes back.
    @Test("the field photograph ships in the app, and the notices name it as not under the license")
    func thePhotographIsInTheApp() throws {
        // The app itself, not the test bundle.
        let app = Bundle(for: SparkleProgress.self)
        let photo = try #require(app.image(forResource: "WhatsNewField"), "WhatsNewField is not in Daisy.app")
        #expect(photo.size.width > photo.size.height * 2)
        for file in ["NOTICE.md", "TRADEMARKS.md"] {
            let text = try String(contentsOf: Self.repositoryRoot.appendingPathComponent(file), encoding: .utf8)
            #expect(text.contains("`Daisy/Assets.xcassets/WhatsNewField.imageset/`"), "\(file)")
        }
    }

    @Test("every line of the window is in Russian too, without a full stop at the end")
    func theWindowsStringsAreInTheCatalog() throws {
        let catalog = try Self.catalog()
        let source = try String(contentsOf: Self.repositoryRoot.appendingPathComponent("Daisy/WhatsNew.swift"), encoding: .utf8)
        let plain = [
            "Processing by Daisy",
            "Text travels encrypted through Daisy's server to Anthropic. The server keeps none of it, and audio never leaves your Mac",
            "Summaries",
            "Summaries of meetings and voice notes, follow-ups and pre-meeting briefs, with no API key of your own",
            "Fix dictation by context",
            "Daisy fixes the words the recognizer misheard, and the punctuation, by the context. The meaning and the wording stay yours",
            "Daisy key",
            "Hold the Daisy key and say what to do — for example, change the selected text: “in English”, “shorter”",
            "One subscription: Mac, iPhone and Windows",
            "It belongs to your Daisy account and works on any Mac you sign in on. Daisy for iPhone and Windows will use the same subscription when they come out",
            "Close",
            "The payment page opens in your browser",
            "Not now",
            "Your subscription is active",
            "Open Settings",
            "Done",
            "Privacy",
        ]
        let keyed = ["daisySubscription.subscribe", "whatsNew.plan.year", "whatsNew.plan.month",
                     "whatsNew.plan.perYear", "whatsNew.plan.perMonth", "whatsNew.link.terms", "whatsNew.link.refunds"]
        for key in plain + keyed {
            #expect(source.contains("\"\(key)\""), "the window no longer shows «\(key)»")
        }
        let formats = ["Save %lld%%", "%@ a month", "Renews %@", "Until %@, won't renew", "Bought on iPhone, managed in the App Store"]
        // The sign-in sheet's heading when «Subscribe» needs an account.
        let signIn = ["Sign in first", "The subscription belongs to your Daisy account. Once you're signed in, the payment page opens"]
        for key in plain + keyed + formats + signIn {
            let russian = try #require(catalog[key], "no Russian for «\(key)»")
            #expect(!russian.hasSuffix("."), "\(russian)")
            #expect(!key.hasSuffix("."), "\(key)")
        }
        // The setting's own name, as Settings → Dictation says it.
        #expect(catalog["Fix dictation by context"] == "Исправлять диктовку по контексту")
        #expect(catalog["Processing by Daisy"] == "Обработка с Daisy")
        // Lines other screens still say stay: the tour's counter, a quote, the row's count.
        #expect(catalog["%lld of %lld"] == "%1$lld из %2$lld")
        #expect(catalog["“%@”"] == "«%@»")
        #expect(catalog["Free summaries left: %lld of 3"] != nil)
        // Gone with the badge, the photograph, the rows' details and the small print (30.11),
        // and the Daisy key's scenes with their edition.
        for gone in ["Summaries without an API key", "Not only summaries", "Three summaries are free",
                     "Only text is sent, never audio", "One subscription for Mac and iPhone",
                     "The subscription renews automatically. Cancel any time: %@ → “%@”",
                     "Hold and say what to do", "whatsNew.settings", "tip.whatsNew.tour", "Week in review"] {
            #expect(catalog[gone] == nil, "\(gone)")
        }
        #expect(!source.contains("Image(\"WhatsNewField\")"), "the photograph is out of the window for now")
        #expect(!source.contains("WhatsNewStage") && !source.contains("WhatsNewScript") && !source.contains("WhatsNewFlower"))
    }

    // MARK: How tall it is

    /// A 13-inch MacBook Air at its default scaling: 1470 × 956 points,
    /// 37 of them the menu bar beside the notch.
    private static let airVisible: CGFloat = 956 - 37
    /// The Dock at its default size along the bottom.
    private static let dock: CGFloat = 70

    @Test("the window is never taller than the display leaves under the title bar")
    func theHeightLimit() {
        #expect(WhatsNewSheet.heightLimit(displayHeight: Self.airVisible, titleBar: 52) == Self.airVisible - 52 - PanelSize.margin)
        // «Larger Text» with the Dock: 800 − 25 − 70.
        #expect(WhatsNewSheet.heightLimit(displayHeight: 705, titleBar: 52) == 705 - 52 - PanelSize.margin)
        // Never less than the headline, the button and a strip to scroll.
        #expect(WhatsNewSheet.heightLimit(displayHeight: 300, titleBar: 52) == WhatsNewSheet.minimumHeight)
        #expect(WhatsNewSheet.heightLimit(displayHeight: 0, titleBar: 0) == WhatsNewSheet.minimumHeight)
        #expect(WhatsNewSheet.heightLimit(under: nil) == .infinity)
    }

    @Test("a 13-inch MacBook Air fits the whole window with room to spare; shorter, only the feature rows scroll")
    func theSheetFitsTheLimit() async throws {
        let account = await WhatsNewAccount(defaults: scratch.make(), signedIn: false, consented: false)
        let subscriber = await WhatsNewAccount(defaults: scratch.make(), signedIn: true, consented: true, status: WhatsNewAccount.active)
        func height(_ limit: CGFloat) -> CGFloat {
            NSHostingView(rootView: WhatsNewSheet(store: account.store, maxHeight: limit, openSettings: {})).fittingSize.height
        }
        let whole = height(.infinity)
        // Egor 30.11: too tall for a 13-inch MacBook. Now whole with the Dock
        // shown, and a fifth of the limit left over.
        let air = WhatsNewSheet.heightLimit(displayHeight: Self.airVisible - Self.dock, titleBar: 52)
        #expect(whole > 400 && whole <= air * 0.8, "\(whole) of \(air)")
        #expect(whole > WhatsNewSheet.minimumHeight, "the shortest limit must still scroll something")
        // Room to spare changes nothing.
        #expect(height(air) == whole)
        #expect(height(whole) == whole)
        // Short of it, the limit is the height.
        #expect(height(whole - 40) == whole - 40)
        #expect(height(WhatsNewSheet.minimumHeight) == WhatsNewSheet.minimumHeight)
        // What never scrolls — the headline, the plans (or the
        // subscription's state), the button, the links — fits whole with a
        // strip of feature rows at the shortest limit there is.
        for store in [account.store, subscriber.store] {
            let header = NSHostingView(rootView: WhatsNewSheet(store: store, openSettings: {}).headerForInspection).fittingSize.height
            let fixed = NSHostingView(rootView: WhatsNewSheet(store: store, openSettings: {}).fixedPartForInspection).fittingSize.height
            #expect(header > 60 && fixed > 100, "\(header) + \(fixed)")
            #expect(header + WhatsNewSheet.featuresMinimum + fixed <= WhatsNewSheet.minimumHeight, "\(header) + \(fixed)")
        }
        // Only the feature rows are inside the scroll view.
        let source = try String(contentsOf: Self.repositoryRoot.appendingPathComponent("Daisy/WhatsNew.swift"), encoding: .utf8)
        let scrolls = source.components(separatedBy: "ScrollView {")
        #expect(scrolls.count == 2)
        let scrolled = try #require(scrolls.last?.components(separatedBy: ".scrollIndicators").first)
        #expect(scrolled.contains("features") && !scrolled.contains("plan") && !scrolled.contains("offer")
            && !scrolled.contains("activeCard") && !scrolled.contains("header"), "\(scrolled)")
    }

    @Test func theLinksAreTheSitesOwn() {
        #expect(WhatsNewSheet.terms.absoluteString == "https://mydaisy.io/terms")
        #expect(WhatsNewSheet.privacy.absoluteString == "https://mydaisy.io/privacy")
        #expect(WhatsNewSheet.refunds.absoluteString == "https://mydaisy.io/refunds")
    }

    /// key → the Russian value.
    private static func catalog() throws -> [String: String] {
        let url = repositoryRoot.appendingPathComponent("Daisy/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: [String: Any]])
        return strings.compactMapValues { entry in
            let localizations = entry["localizations"] as? [String: Any]
            return ((localizations?["ru"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        }
    }
}
