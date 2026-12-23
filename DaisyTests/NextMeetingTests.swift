// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NextMeetingTests.swift
//  DaisyTests
//
//  The next-meeting block's two choices (NextMeeting): which meeting it is
//  about, and which past meetings' tasks belong under it. Plus the plan of
//  a repeating meeting, which belongs to one date (MeetingPreparationStore),
//  and the session's event id read from disk. Made-up meetings only.
//

import Foundation
import SwiftUI
import Testing
@testable import Daisy

@Suite("Next meeting")
@MainActor
struct NextMeetingTests {
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    /// 2 Dec 2026, 10:05 in Berlin.
    private static let now: Date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10, minute: 5))!

    private static func at(_ hour: Int, _ minute: Int, day: Int = 0) -> Date {
        let d = calendar.date(byAdding: .day, value: day, to: now)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: d)!
    }

    private static func event(
        _ title: String,
        _ start: Date,
        minutes: Int = 30,
        people: [String] = ["Ana"],
        emails: [String] = ["ana@north.test"],
        url: URL? = nil,
        externalID: String? = nil,
        allDay: Bool = false,
        declined: Bool = false,
        recurring: Bool = false
    ) -> DaisyMeeting {
        DaisyMeeting(
            externalID: externalID ?? "ext-\(title)", localID: "loc-\(title)", title: title,
            startDate: start, endDate: start.addingTimeInterval(TimeInterval(minutes * 60)),
            location: nil, notes: nil, meetingURL: url, meetingPlatform: nil, calendarColorHex: nil,
            attendees: people, attendeeEmails: emails,
            isAllDay: allDay, isDeclined: declined, isRecurring: recurring
        )
    }

    private func pick(_ events: [DaisyMeeting], recording: DaisyMeeting? = nil) -> NextMeeting.Choice? {
        NextMeeting.pick(events: events, now: Self.now, recording: recording, calendar: Self.calendar)
    }

    // MARK: - Which meeting

    @Test func theNextMeetingTodayIsUpcoming() {
        let choice = pick([Self.event("Later", Self.at(15, 0)), Self.event("Soon", Self.at(10, 30))])
        #expect(choice == NextMeeting.Choice(meeting: Self.event("Soon", Self.at(10, 30)), phase: .upcoming))
    }

    @Test func aMeetingThatJustStartedIsStillShown() {
        // Started 5 minutes ago, nothing records it: «Happening now» + Record.
        let choice = pick([Self.event("Standup", Self.at(10, 0)), Self.event("Later", Self.at(15, 0))])
        #expect(choice?.meeting.title == "Standup")
        #expect(choice?.phase == .started)
    }

    @Test func aMeetingStartedLongAgoGivesWayToTheNextOne() {
        let long = Self.event("Workshop", Self.at(9, 0), minutes: 180)
        #expect(pick([long, Self.event("Later", Self.at(15, 0))])?.meeting.title == "Later")
        // With nothing else today, the next thing ahead is tomorrow's.
        let tomorrow = Self.event("Tomorrow", Self.at(9, 30, day: 1))
        #expect(pick([long, tomorrow]) == NextMeeting.Choice(meeting: tomorrow, phase: .tomorrow))
        #expect(pick([long]) == nil)
    }

    @Test func tomorrowsFirstMeetingWhenTodayIsDone() {
        let first = Self.event("First", Self.at(9, 0, day: 1))
        let choice = pick([
            Self.event("Over", Self.at(8, 0)),                  // ended at 8:30
            Self.event("Second", Self.at(11, 0, day: 1)),
            first,
            Self.event("Day after", Self.at(8, 0, day: 2)),
        ])
        #expect(choice == NextMeeting.Choice(meeting: first, phase: .tomorrow))
    }

    @Test func todayWinsOverTomorrow() {
        let choice = pick([Self.event("Tomorrow", Self.at(8, 0, day: 1)), Self.event("Today", Self.at(18, 0))])
        #expect(choice?.meeting.title == "Today")
    }

    @Test func noMeetingTodayOrTomorrowMeansNoBlock() {
        #expect(pick([]) == nil)
        #expect(pick([Self.event("Day after", Self.at(10, 0, day: 2))]) == nil)
    }

    @Test func allDayDeclinedAndSoloEventsAreNotMeetings() {
        let skipped = [
            Self.event("Holiday", Self.at(0, 0), minutes: 24 * 60, allDay: true),
            Self.event("Declined", Self.at(10, 30), declined: true),
            Self.event("Focus", Self.at(11, 0), people: [], emails: []),
        ]
        #expect(pick(skipped) == nil)
        // Nobody else, but a call link: someone joins it.
        let call = Self.event("Call", Self.at(12, 0), people: [], emails: [], url: URL(string: "https://meet.example/x"))
        #expect(pick(skipped + [call])?.meeting.title == "Call")
        // Emails without names are people too.
        let emailsOnly = Self.event("Emails", Self.at(11, 30), people: [], emails: ["ana@north.test"])
        #expect(pick(skipped + [emailsOnly])?.meeting.title == "Emails")
    }

    @Test func theMeetingBeingRecordedWinsEvenPastItsEnd() {
        let recorded = Self.event("Overrun", Self.at(9, 0))       // ended 9:30
        let choice = pick([recorded, Self.event("Soon", Self.at(10, 30))], recording: recorded)
        #expect(choice == NextMeeting.Choice(meeting: recorded, phase: .recording))
        // The calendar's copy is fresher than the one bound at the start.
        let moved = Self.event("Overrun", Self.at(9, 0), minutes: 90)
        #expect(pick([moved], recording: recorded)?.meeting.endDate == moved.endDate)
        // Not in the calendar any more: still the one being recorded.
        #expect(pick([], recording: recorded)?.phase == .recording)
    }

    // MARK: - Which tasks

    private static func session(
        _ id: String,
        title: String = "Some call",
        daysAgo: Int = 3,
        emails: [String] = [],
        eventTitle: String? = nil,
        eventID: String? = nil,
        demo: Bool = false
    ) -> StoredSession {
        StoredSession(
            id: id, directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(id), title: title,
            startedAt: now.addingTimeInterval(TimeInterval(-daysAgo * 86_400)), durationSec: 600, locale: "en",
            transcriptPreview: "", transcriptText: "", hasMicAudio: true, hasSystemAudio: false,
            screenshotURLs: [], screenshotOffsets: [:], screenshotHighlights: [], summary: nil,
            transcriptURL: nil, folderSlug: "inbox", kind: .recording, tag: "", meetingAttendees: [],
            meetingAttendeeEmails: emails, linkedEventTitle: eventTitle, linkedEventExternalID: eventID,
            meetingPreparation: nil, planAnalysis: nil, planAnalysisError: nil, speakerMap: [:],
            speakerCentroidIDs: [], systemAudioStatus: "ok", isDemo: demo, kindKnown: true)
    }

    private let pilot = Self.event("Northwind pilot · weekly", Self.at(10, 30),
                              emails: ["ana@north.test", "mark@north.test"], externalID: "series-1", recurring: true)

    @Test func theSameSeriesCountsWhoeverCame() {
        let ids = NextMeeting.sameMeetingSessionIDs(
            for: pilot, in: [Self.session("s", emails: ["someone@else.test"], eventID: "series-1")], now: Self.now)
        #expect(ids == ["s"])
    }

    @Test func exactlyTheSamePeopleCount() {
        let ids = NextMeeting.sameMeetingSessionIDs(
            for: pilot, in: [Self.session("same", emails: ["MARK@north.test", "ana@north.test"])], now: Self.now)
        #expect(ids == ["same"])
    }

    @Test func someoneInCommonCountsOnlyWithTheSameTitle() {
        let sessions = [
            // Ana alone, same meeting name (the event's title, or the session's).
            Self.session("titled", emails: ["ana@north.test"], eventTitle: "Northwind pilot – weekly"),
            Self.session("renamed", title: "Northwind pilot weekly", emails: ["ana@north.test"]),
            // Ana in another series (the 23.07 mix-up): not this meeting.
            Self.session("other series", emails: ["ana@north.test", "bo@else.test"], eventTitle: "All hands"),
        ]
        #expect(NextMeeting.sameMeetingSessionIDs(for: pilot, in: sessions, now: Self.now) == ["titled", "renamed"])
    }

    @Test func aTitleAloneNeverCounts() {
        let sessions = [
            Self.session("no people", title: "Northwind pilot · weekly"),
            Self.session("strangers", emails: ["x@y.test"], eventTitle: "Northwind pilot · weekly"),
        ]
        #expect(NextMeeting.sameMeetingSessionIDs(for: pilot, in: sessions, now: Self.now).isEmpty)
    }

    @Test func demoAndFutureSessionsNeverCount() {
        let sessions = [
            Self.session("demo", eventID: "series-1", demo: true),
            Self.session("future", daysAgo: -1, eventID: "series-1"),
        ]
        #expect(NextMeeting.sameMeetingSessionIDs(for: pilot, in: sessions, now: Self.now).isEmpty)
    }

    @Test func aMeetingWithNoIdAndNoPeopleMatchesNothing() {
        let bare = Self.event("Northwind pilot · weekly", Self.at(11, 0), people: [], emails: [], externalID: "")
        let sessions = [Self.session("a", title: "Northwind pilot · weekly"), Self.session("b", eventID: "")]
        #expect(NextMeeting.sameMeetingSessionIDs(for: bare, in: sessions, now: Self.now).isEmpty)
    }

    @Test func unfinishedTasksOpenFirstThenTodaysTicks() {
        let sessions = [Self.session("new", daysAgo: 1, eventID: "series-1"),
                        Self.session("old", daysAgo: 8, eventID: "series-1"),
                        Self.session("unrelated", daysAgo: 1, emails: ["z@z.test"])]
        func item(_ id: String, _ sessionID: String, daysAgo: Int, doneAt: Date? = nil) -> TrackedActionItem {
            TrackedActionItem(id: id, text: id, sessionID: sessionID, sessionTitle: sessionID,
                              sessionDate: Self.now.addingTimeInterval(TimeInterval(-daysAgo * 86_400)),
                              doneAt: doneAt, kindKnown: true)
        }
        // In the tracker's order (newest meeting first), which the block
        // keeps: a tick strikes a row through where it is.
        let items = [
            item("new open", "new", daysAgo: 1),
            item("ticked today", "new", daysAgo: 1, doneAt: Self.at(9, 0)),
            item("someone else's", "unrelated", daysAgo: 1),
            item("old open", "old", daysAgo: 8),
            item("ticked last week", "old", daysAgo: 8, doneAt: Self.at(9, 0, day: -6)),
        ]
        let tasks = NextMeeting.unfinishedTasks(for: pilot, items: items, sessions: sessions,
                                                now: Self.now, calendar: Self.calendar)
        #expect(tasks.map(\.id) == ["new open", "ticked today", "old open"])
    }

    @Test func aCommonWordInTheTitleIsNotTheSameTitle() {
        // Two clients' weekly calls with one shared colleague: «sync» and
        // «call» are not dropped, so they stay apart.
        let weekly = Self.event("Weekly sync", Self.at(11, 0), emails: ["kim@agency.test", "ana@north.test"])
        let sessions = [Self.session("other client", title: "Weekly call", emails: ["kim@agency.test", "lu@south.test"]),
                        Self.session("same", title: "Weekly  Sync", emails: ["kim@agency.test", "lu@south.test"])]
        #expect(NextMeeting.sameMeetingSessionIDs(for: weekly, in: sessions, now: Self.now) == ["same"])
    }

    // MARK: - Record, recordings and edges

    @Test func recordWaitsForNoOtherRecording() {
        #expect(NextMeeting.canRecord(status: .idle))
        for status: RecordingSession.Status in [.recording, .paused, .preparing, .stopping] {
            #expect(!NextMeeting.canRecord(status: status))
        }
    }

    @Test func aRepeatingMeetingRecordedPastItsEndKeepsItsOwnDate() {
        // Today's occurrence ran over; the calendar lists only next week's.
        let today = Self.event("Weekly", Self.at(9, 0), externalID: "series-3", recurring: true)
        let nextWeek = Self.event("Weekly", Self.at(9, 0, day: 7), externalID: "series-3", recurring: true)
        let choice = pick([nextWeek], recording: today)
        #expect(choice?.meeting.startDate == today.startDate)
        #expect(choice?.phase == .recording)
    }

    @Test func aMeetingAlreadyRecordedDoesNotComeBack() {
        let standup = Self.event("Standup", Self.at(10, 0))
        let later = Self.event("Later", Self.at(15, 0))
        let choice = NextMeeting.pick(events: [standup, later], now: Self.now, recording: nil,
                                      recorded: { $0.title == "Standup" }, calendar: Self.calendar)
        #expect(choice?.meeting.title == "Later")
    }

    @Test func aMeetingStartedBeforeMidnightIsStillShownAfterIt() {
        let midnight = Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 0, minute: 5))!
        let late = Self.event("Late call", midnight.addingTimeInterval(-10 * 60))   // 23:55
        let choice = NextMeeting.pick(events: [late], now: midnight, recording: nil, calendar: Self.calendar)
        #expect(choice?.phase == .started)
    }

    // MARK: - The plan of a repeating meeting

    @MainActor
    @Test func aRepeatingMeetingsPlanBelongsToItsDate() throws {
        let suite = ScratchDefaults.suite("test.next-meeting-plan")
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { ScratchDefaults.remove(suite) }
        let store = MeetingPreparationStore(defaults: defaults, storageKey: "drafts")

        let lastWeek = Self.event("Weekly", Self.at(10, 30, day: -7), externalID: "series-9", recurring: true)
        var draft = store.preparation(for: lastWeek, defaultProjectSlug: "clients", suggestedTag: "north")
        draft.planText = "Last week's agenda"
        draft.linkedTaskIDs = ["t1"]
        store.save(draft)
        #expect(store.hasPreparation(for: lastWeek))

        // This week's occurrence: same key, another date — no plan, no
        // chosen tasks; project and tag stay with the series.
        let thisWeek = Self.event("Weekly", Self.at(10, 30), externalID: "series-9", recurring: true)
        #expect(!store.hasPreparation(for: thisWeek))
        let fresh = store.preparation(for: thisWeek, defaultProjectSlug: "inbox")
        #expect(fresh.planText.isEmpty)
        #expect(fresh.planSource == nil)
        #expect(fresh.linkedTaskIDs.isEmpty)
        #expect(fresh.projectSlug == "clients")
        #expect(fresh.tag == "north")

        // A single meeting moved to another day keeps its plan.
        let moved = Self.event("Weekly", Self.at(10, 30), externalID: "series-9", recurring: false)
        #expect(store.hasPreparation(for: moved))
        #expect(store.preparation(for: moved, defaultProjectSlug: "inbox").planText == "Last week's agenda")
    }

    // MARK: - The event id on disk

    @Test func theSessionKeepsItsEventsID() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("next-meeting-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func parse(_ extra: String, id: String) throws -> StoredSession {
            let dir = root.appendingPathComponent(id, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let markdown = ["---", "title: \"Weekly\"", "started: 2026-11-25T10:00:00Z", "duration_sec: 600",
                            "daisy_folder: inbox", "daisy_kind: recording", extra, "---", "", "# Weekly", ""]
                .joined(separator: "\n")
            try markdown.write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
            return try #require(SessionStore.parseSession(at: dir))
        }
        #expect(try parse("daisy_event_external_id: \"series-9@google.com\"", id: "2026-11-25T10-00-00Z")
            .linkedEventExternalID == "series-9@google.com")
        #expect(try parse("daisy_event_title: \"Weekly\"", id: "2026-11-25T11-00-00Z").linkedEventExternalID == nil)
    }

    // MARK: - «Record» in the block (Egor 23.12)

    @Test func recordFillsInFiveMinutesBeforeTheStart() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func prominent(_ phase: NextMeeting.Phase, minutesBefore: Double) -> Bool {
            NextMeetingCard<EmptyView, EmptyView>.recordIsProminent(
                phase: phase, start: start, now: start.addingTimeInterval(-minutesBefore * 60))
        }
        #expect(!prominent(.upcoming, minutesBefore: 25))
        #expect(!prominent(.upcoming, minutesBefore: 5.5))
        #expect(prominent(.upcoming, minutesBefore: 5))
        #expect(prominent(.upcoming, minutesBefore: 1))
        #expect(prominent(.started, minutesBefore: -3))
        #expect(!prominent(.tomorrow, minutesBefore: 1))
    }
}
