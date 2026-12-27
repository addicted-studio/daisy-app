// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NewYearCard.swift
//  Daisy
//
//  The New Year card (Egor 25–27.12.2026): a window that opens once
//  between 28 December and 10 January with a thank-you and the person's own
//  year in three figures: hours of recorded conversations, words dictated,
//  days with Daisy. The figures are added up on this Mac from `UsageStats`
//  and go nowhere: not to the server, not into `ImprovementStats`. Someone
//  with too little recorded gets the greeting alone, nothing in their place.
//
//  This file is what the card knows: the figures, when it opens, and its
//  words. The window and the pictures to share are in NewYearCardView.swift.
//

import Foundation

enum NewYearCard {
    /// The year the card is about. Next year's card is a new picture and a
    /// new number here.
    nonisolated static let year = 2026
    nonisolated static let seenKey = "daisy.newYearCard.seenYear"

    // MARK: - The figures

    struct Figures: Equatable, Sendable {
        /// Recorded conversations: everything timed, less the dictations.
        var conversationSeconds: Double
        var dictationWords: Int
        /// Days with at least one recording or dictation.
        var days: Int

        /// Whole hours, to the nearest.
        var hours: Int { Int((conversationSeconds / 3600).rounded()) }

        /// Under this the card thanks without figures: a number like
        /// «2 days» reads as a reproach, not as a year. Five days with
        /// Daisy, and an hour of conversations or a thousand words.
        var isEnough: Bool {
            days >= 5 && (conversationSeconds >= 3600 || dictationWords >= 1000)
        }

        enum Kind: Equatable, Sendable { case hours, words, days }

        struct Figure: Equatable, Sendable, Identifiable {
            let kind: Kind
            let value: Int
            var id: Int { [Kind.hours, .words, .days].firstIndex(of: kind) ?? 0 }
        }

        /// What is shown, in order. A figure that came to nothing is left
        /// out and the others stay.
        var shown: [Figure] {
            [Figure(kind: .hours, value: hours), Figure(kind: .words, value: dictationWords),
             Figure(kind: .days, value: days)].filter { $0.value > 0 }
        }
    }

    /// The year's figures from the per-day rows of `UsageStats` (keys are
    /// local days, `yyyy-MM-dd`).
    static func figures(days: [String: UsageStats.DayStat], year: Int = NewYearCard.year) -> Figures {
        let prefix = String(format: "%04d-", year)
        var figures = Figures(conversationSeconds: 0, dictationWords: 0, days: 0)
        for (key, day) in days where key.hasPrefix(prefix) {
            figures.conversationSeconds += max(0, day.seconds - day.dictationSeconds)
            figures.dictationWords += max(0, day.dictationWords)
            if day.count > 0 { figures.days += 1 }
        }
        return figures
    }

    // MARK: - When it opens

    /// 28 December of the card's year through 10 January, by the Mac's
    /// clock. Not from the 31st (Egor 27.12): by then many have stopped
    /// working and would meet the card in the middle of January.
    nonisolated static func isSeason(_ now: Date, calendar: Calendar = .current) -> Bool {
        within(now, from: (year, 12, 28), before: (year + 1, 1, 11), calendar: calendar)
    }

    /// Help keeps the card through January, for someone who wants it again.
    nonisolated static func isInHelpMenu(_ now: Date, calendar: Calendar = .current) -> Bool {
        within(now, from: (year, 12, 28), before: (year + 1, 2, 1), calendar: calendar)
    }

    nonisolated private static func within(_ now: Date, from: (Int, Int, Int), before: (Int, Int, Int),
                                           calendar: Calendar) -> Bool {
        func day(_ d: (Int, Int, Int)) -> Date? {
            calendar.date(from: DateComponents(year: d.0, month: d.1, day: d.2))
        }
        guard let start = day(from), let end = day(before) else { return false }
        return now >= start && now < end
    }

    /// Once, in season, and never before the tour: a fresh install gets the
    /// card at its next launch.
    nonisolated static func shouldOpen(hasShownFirstRun: Bool, now: Date = Date(),
                                       defaults: UserDefaults = .standard, calendar: Calendar = .current) -> Bool {
        hasShownFirstRun && isSeason(now, calendar: calendar) && defaults.integer(forKey: seenKey) != year
    }

    /// A rehearsal leaves no mark: whoever tried the card before the day
    /// still gets it on the day.
    nonisolated static func markSeen(rehearsal: Bool = NewYearCard.isRehearsal, defaults: UserDefaults = .standard) {
        guard !rehearsal else { return }
        defaults.set(year, forKey: seenKey)
    }

    // MARK: - A rehearsal

    /// The card has to be opened and looked at before its first day, so «today»
    /// can be given at launch:
    ///
    ///     Daisy.app/Contents/MacOS/Daisy -daisy.newYearCard.now 2026-12-28
    ///
    /// Both the window and the Help item read it. It is taken from the
    /// launch arguments only, never from saved preferences, so it can't
    /// stick. Such a launch opens the card whether or not it was seen and
    /// marks nothing; «What's New» still waits one launch, not for good.
    nonisolated static let nowArgument = "daisy.newYearCard.now"

    /// Noon of `yyyy-MM-dd`; nil for anything else, which is then ignored.
    nonisolated static func rehearsalDate(_ text: String?, calendar: Calendar = .current) -> Date? {
        guard let text else { return nil }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let asked = DateComponents(year: year, month: month, day: day, hour: 12)
        guard let date = calendar.date(from: asked) else { return nil }
        // «2026-02-31» rolls over into March: not a date, not taken.
        let made = calendar.dateComponents([.year, .month, .day], from: date)
        return made.year == year && made.month == month && made.day == day ? date : nil
    }

    nonisolated static let rehearsal: Date? = rehearsalDate(
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[nowArgument] as? String)

    nonisolated static var isRehearsal: Bool { rehearsal != nil }
    /// The Mac's clock, or the day a rehearsal asked for.
    nonisolated static var now: Date { rehearsal ?? Date() }

    /// `shouldOpen` as the app asks it: by `now`, and in a rehearsal
    /// whatever the mark says.
    nonisolated static func opens(hasShownFirstRun: Bool, now: Date = NewYearCard.now,
                                  rehearsal: Bool = NewYearCard.isRehearsal,
                                  defaults: UserDefaults = .standard, calendar: Calendar = .current) -> Bool {
        if rehearsal { return hasShownFirstRun && isSeason(now, calendar: calendar) }
        return shouldOpen(hasShownFirstRun: hasShownFirstRun, now: now, defaults: defaults, calendar: calendar)
    }

    // MARK: - One window a launch

    /// Whether this launch is the card's, decided once, the first time it is
    /// asked: «What's New» must get the same answer after the card has been
    /// marked seen, and waits for the next launch (`WhatsNewPresenter`).
    private static var launchIsTheCards: Bool?
    /// The card asked for its window this launch, or found it had no need to.
    static var settledThisLaunch = false

    static func claimsLaunch(hasShownFirstRun: Bool) -> Bool {
        if let launchIsTheCards { return launchIsTheCards }
        let claims = !TestHost.isActive && opens(hasShownFirstRun: hasShownFirstRun)
        launchIsTheCards = claims
        return claims
    }

    // MARK: - Coming back to a Daisy that never quit

    /// Daisy sits in the menu bar for days: someone who updated on the 27th
    /// and never quit would miss the season. So the card is also looked at
    /// when Daisy comes to the front with its main window, once a run by
    /// itself, never over a recording, a dictation or another sheet.
    static var openedThisRun = false

    nonisolated static func opensOnActivation(due: Bool, openedThisRun: Bool, busy: Bool, sheetUp: Bool) -> Bool {
        due && !openedThisRun && !busy && !sheetUp
    }

    /// On its way or on screen: what else comes up by itself waits.
    static func isAhead(hasShownFirstRun: Bool) -> Bool {
        AppNavigation.shared.showsNewYearCard
            || (claimsLaunch(hasShownFirstRun: hasShownFirstRun) && !settledThisLaunch)
    }

    /// «What's new in December» on the card without figures opens «What's
    /// New». While that window is still the subscription's paywall the link
    /// would promise news and show prices, so it isn't drawn.
    nonisolated static var linksToWhatsNew: Bool { WhatsNew.edition != "subscription-2026-11" }
}

// MARK: - Words

/// The card's words in one language. The app's own by default; a look test
/// asks for a language by name to draw both in one run.
struct NewYearCopy {
    let language: String
    private let bundle: Bundle

    init(language: String? = nil) {
        let code = language ?? Bundle.main.preferredLocalizations.first ?? "en"
        self.language = code
        bundle = language.flatMap { Bundle.main.path(forResource: $0, ofType: "lproj") }
            .flatMap(Bundle.init(path:)) ?? .main
    }

    var locale: Locale { Locale(identifier: language) }

    func text(_ key: String) -> String {
        bundle.localizedString(forKey: "newYear.\(key)", value: nil, table: "NewYear")
    }

    func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    enum Place { case window, picture }

    /// The figure as it is written: «312 ч» in the Russian window, where the
    /// caption goes on «разговоров записано»; the bare number elsewhere.
    func value(_ kind: NewYearCard.Figures.Kind, _ value: Int, in place: Place) -> String {
        guard kind == .hours, place == .window else { return number(value) }
        return String(format: text("hoursValue"), number(value))
    }

    func caption(_ kind: NewYearCard.Figures.Kind, _ value: Int, in place: Place) -> String {
        let form = Self.pluralForm(value, language: language)
        switch (kind, place) {
        case (.hours, .window): return text("window.hours.\(form)")
        case (.hours, .picture): return text("share.hours.\(form)")
        case (.words, .window): return text("window.words.\(form)")
        case (.words, .picture): return text("share.words.\(form)")
        case (.days, _): return text("days.\(form)")
        }
    }

    /// «1 день, 2 дня, 5 дней». The number and its caption are two labels of
    /// different sizes, so the form is picked here and not by a format string.
    nonisolated static func pluralForm(_ value: Int, language: String) -> String {
        guard language.hasPrefix("ru") else { return value == 1 ? "one" : "many" }
        let tens = value % 100, ones = value % 10
        if ones == 1, tens != 11 { return "one" }
        if (2...4).contains(ones), !(12...14).contains(tens) { return "few" }
        return "many"
    }
}
