// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NewYearCardTests.swift
//  DaisyTests
//
//  The New Year card (Egor 25–27.12.2026): the year's figures from the
//  per-day rows, when figures are too few to show, which of them are left
//  out, and when the card opens: once, 31 December through 10 January.
//  Defaults of the tests' own.
//

import AppKit
import Foundation
import Testing
@testable import Daisy

@Suite("New Year card")
@MainActor
struct NewYearCardTests {
    private let scratch = ScratchDefaults("NewYearCard")

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Manila")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private typealias Day = UsageStats.DayStat

    // MARK: Figures

    @Test func onlyTheCardsYearIsCounted() {
        let figures = NewYearCard.figures(days: [
            "2025-12-31": Day(words: 900, seconds: 7200, count: 3, dictationWords: 900, dictationSeconds: 600),
            "2026-01-01": Day(words: 500, seconds: 3600, count: 1),
            "2026-12-31": Day(words: 700, seconds: 1800, count: 2, dictationWords: 200, dictationSeconds: 120),
            "2027-01-01": Day(words: 100, seconds: 9000, count: 1, dictationWords: 100, dictationSeconds: 60),
        ], year: 2026)
        #expect(figures.days == 2)
        #expect(figures.dictationWords == 200)
        #expect(figures.conversationSeconds == 3600 + 1800 - 120)
    }

    @Test func conversationsAreEverythingTimedLessDictation() {
        let figures = NewYearCard.figures(days: [
            "2026-03-02": Day(words: 4000, seconds: 5400, count: 4, dictationWords: 1000, dictationSeconds: 1800),
            // A row that never happens, but must not take hours away.
            "2026-03-03": Day(words: 10, seconds: 10, count: 1, dictationWords: 10, dictationSeconds: 60),
        ], year: 2026)
        #expect(figures.conversationSeconds == 3600)
        #expect(figures.hours == 1)
    }

    @Test func aDayCountsOnlyWithSomethingDone() {
        let figures = NewYearCard.figures(days: [
            "2026-05-01": Day(words: 10, seconds: 5, count: 1),
            // Fixes alone make a row without a recording or a dictation.
            "2026-05-02": Day(dictionaryFixes: 3),
        ], year: 2026)
        #expect(figures.days == 1)
    }

    @Test func hoursRoundToTheNearest() {
        #expect(NewYearCard.Figures(conversationSeconds: 1799, dictationWords: 0, days: 1).hours == 0)
        #expect(NewYearCard.Figures(conversationSeconds: 1800, dictationWords: 0, days: 1).hours == 1)
        #expect(NewYearCard.Figures(conversationSeconds: 312 * 3600 + 1000, dictationWords: 0, days: 1).hours == 312)
    }

    // MARK: Enough to show

    @Test(arguments: [
        (3600.0, 0, 5, true),
        (0.0, 1000, 5, true),
        (3599.0, 999, 300, false),
        (360_000.0, 50_000, 4, false),
        (0.0, 0, 0, false),
    ])
    func figuresShowFromFiveDaysAndAnHourOrAThousandWords(seconds: Double, words: Int, days: Int, enough: Bool) {
        #expect(NewYearCard.Figures(conversationSeconds: seconds, dictationWords: words, days: days).isEnough == enough)
    }

    @Test func aFigureOfNothingIsLeftOut() {
        let noDictation = NewYearCard.Figures(conversationSeconds: 40 * 3600, dictationWords: 0, days: 30)
        #expect(noDictation.shown.map(\.kind) == [.hours, .days])
        let noMeetings = NewYearCard.Figures(conversationSeconds: 600, dictationWords: 12_000, days: 30)
        #expect(noMeetings.shown.map(\.kind) == [.words, .days])
        let all = NewYearCard.Figures(conversationSeconds: 312 * 3600, dictationWords: 486_000, days: 214)
        #expect(all.shown.map(\.value) == [312, 486_000, 214])
    }

    @Test func withoutFiguresTheWindowIsCutToTheGreeting() {
        let few = NewYearCard.Figures(conversationSeconds: 1200, dictationWords: 300, days: 3)
        let plenty = NewYearCard.Figures(conversationSeconds: 312 * 3600, dictationWords: 486_000, days: 214)
        #expect(NewYearCardSheet.height(for: plenty) == 800)
        #expect(NewYearCardSheet.height(for: few) < 800)
        // Nothing stands in the figures' place.
        #expect(NewYearCopy(language: "ru").text("quiet") == "newYear.quiet")
    }

    @Test func onASmallDisplayTheWholeCardIsDrawnSmaller() {
        #expect(NewYearCardSheet.scale(height: 800, maxHeight: .infinity) == 1)
        #expect(NewYearCardSheet.scale(height: 800, maxHeight: 900) == 1)
        // A 13-inch MacBook Air with the Dock shown.
        #expect(NewYearCardSheet.scale(height: 800, maxHeight: 704) == 0.88)
        #expect(NewYearCardSheet.scale(height: 680, maxHeight: 704) == 1)
    }

    // MARK: When it opens

    @Test func theSeasonIsFromTheTwentyEighthThroughTheTenthOfJanuary() {
        #expect(!NewYearCard.isSeason(date(2026, 12, 27, 23, 59), calendar: calendar))
        #expect(NewYearCard.isSeason(date(2026, 12, 28, 0, 0), calendar: calendar))
        #expect(NewYearCard.isSeason(date(2026, 12, 31), calendar: calendar))
        #expect(NewYearCard.isSeason(date(2027, 1, 1, 0, 0), calendar: calendar))
        #expect(NewYearCard.isSeason(date(2027, 1, 10, 23, 59), calendar: calendar))
        #expect(!NewYearCard.isSeason(date(2027, 1, 11, 0, 0), calendar: calendar))
        #expect(!NewYearCard.isSeason(date(2027, 12, 31), calendar: calendar))
    }

    @Test func helpKeepsItThroughJanuary() {
        #expect(!NewYearCard.isInHelpMenu(date(2026, 12, 27, 23, 59), calendar: calendar))
        #expect(NewYearCard.isInHelpMenu(date(2026, 12, 28, 0, 0), calendar: calendar))
        #expect(NewYearCard.isInHelpMenu(date(2027, 1, 31, 23, 59), calendar: calendar))
        #expect(!NewYearCard.isInHelpMenu(date(2027, 2, 1, 0, 0), calendar: calendar))
    }

    @Test func itOpensOnce() {
        let defaults = scratch.make()
        let now = date(2027, 1, 2)
        #expect(NewYearCard.shouldOpen(hasShownFirstRun: true, now: now, defaults: defaults, calendar: calendar))
        NewYearCard.markSeen(rehearsal: false, defaults: defaults)
        #expect(!NewYearCard.shouldOpen(hasShownFirstRun: true, now: now, defaults: defaults, calendar: calendar))
    }

    @Test func seenInDecemberItStaysSeenInJanuary() {
        let defaults = scratch.make()
        #expect(NewYearCard.opens(hasShownFirstRun: true, now: date(2026, 12, 28), rehearsal: false,
                                  defaults: defaults, calendar: calendar))
        NewYearCard.markSeen(rehearsal: false, defaults: defaults)
        for day in [date(2026, 12, 29), date(2026, 12, 31), date(2027, 1, 1), date(2027, 1, 10)] {
            #expect(!NewYearCard.opens(hasShownFirstRun: true, now: day, rehearsal: false,
                                       defaults: defaults, calendar: calendar))
        }
        // Not seen in December: January still brings it.
        let fresh = scratch.make()
        #expect(NewYearCard.opens(hasShownFirstRun: true, now: date(2027, 1, 3), rehearsal: false,
                                  defaults: fresh, calendar: calendar))
    }

    @Test func inJanuaryTheCardIsStillAboutTheYearThatEnded() {
        // The year is the card's, not the clock's: nothing here reads today.
        #expect(NewYearCard.year == 2026)
        let rows: [String: Day] = [
            "2026-12-28": Day(words: 5000, seconds: 7200, count: 2, dictationWords: 1200, dictationSeconds: 600),
            "2027-01-02": Day(words: 9000, seconds: 9000, count: 5, dictationWords: 9000, dictationSeconds: 900),
        ]
        let figures = NewYearCard.figures(days: rows)
        #expect(figures.days == 1)
        #expect(figures.dictationWords == 1200)
        #expect(figures.conversationSeconds == 6600)
        #expect(NewYearCopy(language: "ru").text("myYear") == "Мой 2026 год")
        #expect(NewYearCopy(language: "en").text("myYear") == "My 2026")
    }

    @Test func neverBeforeTheTourOrOutOfSeason() {
        let defaults = scratch.make()
        #expect(!NewYearCard.shouldOpen(hasShownFirstRun: false, now: date(2027, 1, 2), defaults: defaults, calendar: calendar))
        #expect(!NewYearCard.shouldOpen(hasShownFirstRun: true, now: date(2026, 12, 27), defaults: defaults, calendar: calendar))
        #expect(!NewYearCard.shouldOpen(hasShownFirstRun: true, now: date(2027, 1, 11), defaults: defaults, calendar: calendar))
    }

    @Test func aTestRunNeverTakesTheLaunch() {
        // DaisyTests run inside the app: nothing opens by itself there.
        #expect(!NewYearCard.claimsLaunch(hasShownFirstRun: true))
    }

    // MARK: A Daisy that never quit

    @Test func comingToTheFrontOpensItOnceAndNeverOverWork() {
        #expect(NewYearCard.opensOnActivation(due: true, openedThisRun: false, busy: false, sheetUp: false))
        // Out of season, or seen already.
        #expect(!NewYearCard.opensOnActivation(due: false, openedThisRun: false, busy: false, sheetUp: false))
        // Once a run by itself: a rehearsal is always due.
        #expect(!NewYearCard.opensOnActivation(due: true, openedThisRun: true, busy: false, sheetUp: false))
        // A recording or a dictation under way.
        #expect(!NewYearCard.opensOnActivation(due: true, openedThisRun: false, busy: true, sheetUp: false))
        // Settings, «What's New» or any other sheet is up.
        #expect(!NewYearCard.opensOnActivation(due: true, openedThisRun: false, busy: false, sheetUp: true))
    }

    @Test func aDaisyRunningSinceTheTwentySeventhGetsItOnTheTwentyEighth() {
        let defaults = scratch.make()
        func due(_ day: Date) -> Bool {
            NewYearCard.opens(hasShownFirstRun: true, now: day, rehearsal: false, defaults: defaults, calendar: calendar)
        }
        #expect(!NewYearCard.opensOnActivation(due: due(date(2026, 12, 27, 23)), openedThisRun: false, busy: false, sheetUp: false))
        #expect(NewYearCard.opensOnActivation(due: due(date(2026, 12, 28, 9)), openedThisRun: false, busy: false, sheetUp: false))
        NewYearCard.markSeen(rehearsal: false, defaults: defaults)
        #expect(!NewYearCard.opensOnActivation(due: due(date(2026, 12, 29, 9)), openedThisRun: false, busy: false, sheetUp: false))
    }

    // MARK: A rehearsal

    @Test func theLaunchArgumentIsADay() throws {
        let day = try #require(NewYearCard.rehearsalDate("2026-12-31", calendar: calendar))
        #expect(day == date(2026, 12, 31, 12))
        #expect(NewYearCard.isSeason(day, calendar: calendar))
        #expect(NewYearCard.isInHelpMenu(day, calendar: calendar))
    }

    @Test(arguments: ["", "tomorrow", "2026-13-01", "2026-02-31", "31.12.2026", "2026-12", "2026-12-31T10:00",
                      "26-12-31", "2026-1-5", "YES"])
    func anythingElseIsIgnored(text: String) {
        #expect(NewYearCard.rehearsalDate(text, calendar: calendar) == nil)
    }

    @Test func noArgumentNoRehearsal() {
        #expect(NewYearCard.rehearsalDate(nil, calendar: calendar) == nil)
        // The tests are launched without it: the Mac's clock is what counts.
        #expect(!NewYearCard.isRehearsal)
    }

    @Test func aRehearsalLeavesNoMark() {
        let defaults = scratch.make()
        NewYearCard.markSeen(rehearsal: true, defaults: defaults)
        #expect(defaults.object(forKey: NewYearCard.seenKey) == nil)
        let day = date(2026, 12, 31)
        // So the card still opens on the day itself.
        #expect(NewYearCard.opens(hasShownFirstRun: true, now: day, rehearsal: false, defaults: defaults, calendar: calendar))
        NewYearCard.markSeen(rehearsal: false, defaults: defaults)
        #expect(defaults.integer(forKey: NewYearCard.seenKey) == NewYearCard.year)
    }

    @Test func aRehearsalOpensWhateverTheMark() {
        let defaults = scratch.make()
        NewYearCard.markSeen(rehearsal: false, defaults: defaults)
        let day = date(2026, 12, 31)
        #expect(!NewYearCard.opens(hasShownFirstRun: true, now: day, rehearsal: false, defaults: defaults, calendar: calendar))
        #expect(NewYearCard.opens(hasShownFirstRun: true, now: day, rehearsal: true, defaults: defaults, calendar: calendar))
        // Still in season only, and never before the tour.
        #expect(!NewYearCard.opens(hasShownFirstRun: true, now: date(2026, 12, 27), rehearsal: true, defaults: defaults, calendar: calendar))
        #expect(!NewYearCard.opens(hasShownFirstRun: false, now: day, rehearsal: true, defaults: defaults, calendar: calendar))
    }

    // MARK: Words

    @Test(arguments: [(1, "one"), (2, "few"), (4, "few"), (5, "many"), (11, "many"), (12, "many"), (21, "one"),
                      (22, "few"), (111, "many"), (214, "many"), (203, "few"), (312, "many"), (486_000, "many"), (486_001, "one")])
    func russianCountsInThreeForms(value: Int, form: String) {
        #expect(NewYearCopy.pluralForm(value, language: "ru") == form)
    }

    @Test func englishCountsInTwo() {
        #expect(NewYearCopy.pluralForm(1, language: "en") == "one")
        #expect(NewYearCopy.pluralForm(2, language: "en") == "many")
        #expect(NewYearCopy.pluralForm(21, language: "en") == "many")
    }

    @Test func everyLineIsWrittenInBothLanguages() {
        let keys = ["title", "thanks", "hoursValue", "note", "signature", "share", "continue", "whatsNew",
                    "myYear", "square", "story", "menu", "file.square", "file.story"]
            + ["window.hours", "window.words", "days", "share.hours", "share.words"].flatMap { key in
                ["one", "few", "many"].map { "\(key).\($0)" }
            }
        for language in ["en", "ru"] {
            let copy = NewYearCopy(language: language)
            for key in keys {
                let text = copy.text(key)
                #expect(!text.hasPrefix("newYear."), "\(language): \(key)")
                // Daisy's lines carry no dash and no exclamation mark, and a
                // caption ends without a full stop.
                #expect(!text.contains("—") && !text.contains("!") && !text.hasSuffix("."), "\(language): \(text)")
            }
        }
        #expect(NewYearCopy(language: "ru").text("title") == "С Новым годом")
        #expect(NewYearCopy(language: "en").text("title") == "Happy New Year")
    }

    @Test func theRussianWindowWritesHoursWithTheirUnit() {
        let ru = NewYearCopy(language: "ru"), en = NewYearCopy(language: "en")
        #expect(ru.value(.hours, 312, in: .window) == "312 ч")
        #expect(ru.caption(.hours, 312, in: .window) == "разговоров записано")
        #expect(en.value(.hours, 312, in: .window) == "312")
        #expect(en.caption(.hours, 312, in: .window) == "hours of conversations recorded")
        #expect(ru.value(.hours, 312, in: .picture) == "312")
        #expect(ru.caption(.hours, 312, in: .picture) == "часов встреч")
        #expect(ru.caption(.days, 214, in: .picture) == "дней с Daisy")
        #expect(ru.caption(.days, 203, in: .window) == "дня с Daisy")
        #expect(en.value(.words, 486_000, in: .picture) == "486,000")
    }

    // MARK: Pictures

    @Test(arguments: NewYearSharePicture.Format.allCases)
    func thePictureIsSavedAtItsOwnSize(format: NewYearSharePicture.Format) throws {
        let figures = NewYearCard.Figures(conversationSeconds: 312 * 3600, dictationWords: 486_000, days: 214)
        let data = try #require(NewYearShare.png(format, figures: figures, copy: NewYearCopy(language: "ru")))
        let picture = try #require(NSBitmapImageRep(data: data))
        #expect(picture.pixelsWide == Int(format.size.width))
        #expect(picture.pixelsHigh == Int(format.size.height))
    }
}
