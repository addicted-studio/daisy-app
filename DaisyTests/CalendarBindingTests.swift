// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CalendarBindingTests.swift
//  DaisyTests
//
//  Egor 02.12: Home's next meeting showed nothing for a person met on
//  30.11, recorded with no calendar event. The fixes: dates of a repeating
//  series compared as one meeting (`DaisyMeeting.seriesID(of:)`), a past
//  recording linked by hand from the block (`CalendarBinding.linking`,
//  `NextMeeting.linkCandidates`), and a recording bound at Stop to the
//  event it overlapped most (`CalendarBinding.eventToBind`). Made-up
//  meetings only.
//

import DaisyCore
import Foundation
import Testing
@testable import Daisy

@Suite("Calendar binding")
@MainActor
struct CalendarBindingTests {
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    /// Wednesday 2 Dec 2026, 10:05 in Berlin.
    private static let now: Date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10, minute: 5))!

    private static func at(_ hour: Int, _ minute: Int, day: Int = 0) -> Date {
        let d = calendar.date(byAdding: .day, value: day, to: now)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: d)!
    }

    private static func event(
        _ title: String,
        _ start: Date,
        minutes: Int = 60,
        people: [String] = ["Kai"],
        emails: [String] = ["kai@cult.test"],
        url: URL? = nil,
        externalID: String? = nil,
        localID: String? = nil,
        allDay: Bool = false,
        declined: Bool = false
    ) -> DaisyMeeting {
        DaisyMeeting(
            externalID: externalID ?? "ext-\(title)", localID: localID ?? "loc-\(title)", title: title,
            startDate: start, endDate: start.addingTimeInterval(TimeInterval(minutes * 60)),
            location: nil, notes: nil, meetingURL: url, meetingPlatform: url == nil ? nil : "zoom", calendarColorHex: nil,
            attendees: people, attendeeEmails: emails,
            isAllDay: allDay, isDeclined: declined, isRecurring: false
        )
    }

    private static func session(
        _ id: String,
        title: String = "Meeting 2026-11-30 23:00",
        startedAt: Date,
        emails: [String] = [],
        eventTitle: String? = nil,
        eventID: String? = nil,
        kind: Daisy.SessionKind = .recording,
        transcript: Bool = true
    ) -> StoredSession {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        return StoredSession(
            id: id, directoryURL: dir, title: title,
            startedAt: startedAt, durationSec: 3000, locale: "ru",
            transcriptPreview: "", transcriptText: "", hasMicAudio: true, hasSystemAudio: true,
            screenshotURLs: [], screenshotOffsets: [:], screenshotHighlights: [], summary: nil,
            transcriptURL: transcript ? dir.appendingPathComponent("transcript.md") : nil,
            folderSlug: "inbox", kind: kind, tag: "", meetingAttendees: [],
            meetingAttendeeEmails: emails, linkedEventTitle: eventTitle, linkedEventExternalID: eventID,
            meetingPreparation: nil, planAnalysis: nil, planAnalysisError: nil, speakerMap: [:],
            speakerCentroidIDs: [], systemAudioStatus: "captured", kindKnown: true)
    }

    // MARK: - Series

    @Test func anOccurrenceIDLosesItsDate() {
        #expect(DaisyMeeting.seriesID(of: "v20co6n2@google.com/RID=817916400") == "v20co6n2@google.com")
        #expect(DaisyMeeting.seriesID(of: "v20co6n2@google.com") == "v20co6n2@google.com")
        #expect(DaisyMeeting.seriesID(of: "CAL-1:abc@google.com/RID=20261202T150000Z") == "CAL-1:abc@google.com")
        #expect(DaisyMeeting.seriesID(of: "") == nil)
        #expect(DaisyMeeting.seriesID(of: nil) == nil)
        #expect(DaisyMeeting.seriesID(of: "/RID=1") == nil)
    }

    @Test func anotherDateOfTheSeriesIsTheSameMeeting() {
        // This week's date carries its RID; last week's recording was bound
        // to last week's date (or to the bare UID, from Google).
        let weekly = Self.event("Daisy sync", Self.at(15, 0), externalID: "uid-7@google.com/RID=817916400")
        let sessions = [
            Self.session("last week", startedAt: Self.at(15, 0, day: -7), emails: ["other@x.test"],
                         eventID: "uid-7@google.com/RID=817311600"),
            Self.session("from google", startedAt: Self.at(15, 0, day: -14), eventID: "uid-7@google.com"),
            Self.session("other series", startedAt: Self.at(15, 0, day: -3), eventID: "uid-8@google.com/RID=817916400"),
        ]
        #expect(NextMeeting.sameMeetingSessionIDs(for: weekly, in: sessions, now: Self.now) == ["last week", "from google"])
        // The brief finds them too — even on a cloud provider, where only
        // strong signals count.
        let brief = PreMeetingBriefStore.matchingSessions(
            for: weekly, in: sessions, now: Self.now, limit: 5, requireStrong: true)
        #expect(Set(brief.map { $0.id }) == ["last week", "from google"])
    }

    @Test func aQuestionCarriedToTheSeriesFindsTheDate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try #"{"summary":"s","actionItems":["Who signs?"],"clientFollowUp":"","actions":[{"id":"q1","text":"Who signs?","kind":"question","with":[],"confidence":1,"status":{"state":"scheduled","at":"2026-11-25T10:00:00Z","destination":"nextMeeting","identifier":"uid-7@google.com"}}]}"#
            .write(to: dir.appendingPathComponent("summary.json"), atomically: true, encoding: .utf8)
        let sessions = [(id: "S1", title: "Sync", date: Self.now.addingTimeInterval(-86_400), directory: dir)]
        let found = CarriedQuestions.find(eventIDs: ["uid-7@google.com/RID=817916400"], in: sessions, now: Self.now)
        #expect(found.map(\.text) == ["Who signs?"])
    }

    @Test func aDateOfASeriesTakesTheSeriesProjectAndTag() throws {
        let suite = ScratchDefaults.suite("test.calendar-binding-prep")
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { ScratchDefaults.remove(suite) }
        let store = MeetingPreparationStore(defaults: defaults, storageKey: "drafts")
        let lastWeek = Self.event("Daisy sync", Self.at(15, 0, day: -7), externalID: "uid-7@google.com/RID=817311600")
        var draft = store.preparation(for: lastWeek, defaultProjectSlug: "clients", suggestedTag: "Cult")
        draft.planText = "Last week's agenda"
        store.save(draft)

        let thisWeek = Self.event("Daisy sync", Self.at(15, 0), externalID: "uid-7@google.com/RID=817916400")
        let fresh = store.preparation(for: thisWeek, defaultProjectSlug: "inbox", suggestedTag: "")
        #expect(fresh.projectSlug == "clients")
        #expect(fresh.tag == "Cult")
        #expect(fresh.planText.isEmpty)
        #expect(!store.hasPreparation(for: thisWeek))
    }

    // MARK: - Linking a past recording by hand

    private let daisySync = Self.event("Дейзи синк", Self.at(15, 0), emails: ["k@cult.test"],
                                       externalID: "uid-7@google.com/RID=817916400",
                                       localID: "CAL-1:uid-7@google.com/RID=817916400")

    @Test func linkingWritesTheBindingAndTheRulesThenFindIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("link-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("2026-11-30T15-00-13Z", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let original = ["---", "title: \"Meeting 2026-11-30 23:00\"", "started: 2026-11-30T15:00:13Z",
                        "duration_sec: 3120", "daisy_folder: inbox", "daisy_kind: recording",
                        "daisy_speaker_map: {}", "---", "", "# Meeting", "", "text"].joined(separator: "\n")
        let url = dir.appendingPathComponent("transcript.md")
        try original.write(to: url, atomically: true, encoding: .utf8)
        let before = try #require(SessionStore.parseSession(at: dir))
        #expect(NextMeeting.sameMeetingSessionIDs(for: daisySync, in: [before], now: Self.now).isEmpty)

        let binding = CalendarBinding.linkedBinding(for: daisySync, recordedAt: before.startedAt)
        #expect(binding.externalID == "uid-7@google.com")
        #expect(binding.localID == "CAL-1:uid-7@google.com")
        let linked = try #require(CalendarBinding.linking(binding, in: original))
        try linked.write(to: url, atomically: true, encoding: .utf8)

        let after = try #require(SessionStore.parseSession(at: dir))
        #expect(after.linkedEventExternalID == "uid-7@google.com")
        #expect(after.linkedEventTitle == "Дейзи синк")
        #expect(after.meetingAttendeeEmails == ["k@cult.test"])
        #expect(after.title == "Meeting 2026-11-30 23:00")
        #expect(after.transcriptText.contains("text"))
        // The same key-for-key lines a calendar-bound recording carries.
        #expect(MeetingBinding.parse(SessionDocument.parseFrontmatter(in: linked)) == binding)
        // Tasks and the brief now find it.
        #expect(NextMeeting.sameMeetingSessionIDs(for: daisySync, in: [after], now: Self.now) == [after.id])
        #expect(PreMeetingBriefStore.matchingSessions(
            for: daisySync, in: [after], now: Self.now, limit: 3, requireStrong: true).map(\.id) == [after.id])

        // Never over a binding; «Undo» gives the file back as it was.
        #expect(CalendarBinding.linking(binding, in: linked) == nil)
        #expect(CalendarBinding.unlinking(linked) == original)
    }

    @Test func aRecordingWithAnEventIsNeverRebound() {
        let bound = ["---", "title: \"x\"", "daisy_event_title: \"Other\"", "---", ""].joined(separator: "\n")
        let binding = CalendarBinding.linkedBinding(for: daisySync, recordedAt: Self.now)
        #expect(CalendarBinding.linking(binding, in: bound) == nil)
        #expect(CalendarBinding.linking(binding, in: "no frontmatter") == nil)
    }

    @Test func theLikeliestRecordingsComeFirst() {
        // The meeting: Wednesday 15:00, «Дейзи синк».
        let sessions = [
            Self.session("monday night", startedAt: Self.at(23, 0, day: -2)),
            Self.session("wednesday same time", startedAt: Self.at(15, 10, day: -7)),
            Self.session("title words", title: "Дейзи: синк по релизу", startedAt: Self.at(9, 0, day: -4)),
            Self.session("bound", startedAt: Self.at(15, 0, day: -14), eventTitle: "Other", eventID: "x"),
            Self.session("today", startedAt: Self.at(9, 0)),
            Self.session("too old", startedAt: Self.at(15, 0, day: -35)),
            Self.session("note", startedAt: Self.at(15, 0, day: -1), kind: .note),
            Self.session("no transcript", startedAt: Self.at(15, 0, day: -1), transcript: false),
            Self.session("live", startedAt: Self.at(15, 0, day: -1)),
        ]
        let ids = NextMeeting.linkCandidates(for: daisySync, in: sessions, now: Self.now,
                                             excluding: ["live"], calendar: Self.calendar).map(\.id)
        #expect(ids == ["title words", "wednesday same time", "monday night"])
    }

    @Test func aMeetingWithNoSeriesAndNoPeopleOffersNoLink() {
        let bare = Self.event("Focus", Self.at(15, 0), people: [], emails: [], externalID: "")
        #expect(!NextMeeting.canLink(bare))
        #expect(NextMeeting.canLink(daisySync))
        #expect(NextMeeting.canLink(Self.event("Solo", Self.at(15, 0), people: [], emails: [])))
    }

    // MARK: - Binding at Stop

    private func bind(_ events: [DaisyMeeting], from start: Date, to end: Date, call: Bool = false) -> String? {
        CalendarBinding.eventToBind(events: events, recordingStart: start, recordingEnd: end, startedFromCallApp: call)?.title
    }

    @Test func theEventOverlappedMostWins() {
        let first = Self.event("First", Self.at(14, 0))
        let second = Self.event("Second", Self.at(15, 0))
        // 14:40–15:50: 20 minutes of First, 50 of Second.
        #expect(bind([first, second], from: Self.at(14, 40), to: Self.at(15, 50)) == "Second")
        // 14:10–15:20: 50 of First, 20 of Second.
        #expect(bind([first, second], from: Self.at(14, 10), to: Self.at(15, 20)) == "First")
    }

    @Test func aBrushIsNotAMeeting() {
        let first = Self.event("First", Self.at(14, 0))
        // Five minutes into an hour's recording.
        #expect(bind([first], from: Self.at(14, 55), to: Self.at(15, 55)) == nil)
        // A short recording inside the event: half of it is enough.
        #expect(bind([first], from: Self.at(14, 20), to: Self.at(14, 26)) == "First")
        #expect(bind([first], from: Self.at(16, 0), to: Self.at(17, 0)) == nil)
    }

    @Test func aSlotWithNobodyAndNoLinkOnlyForACall() {
        // «Созвон с Костяном», typed in by hand: nobody invited, no link.
        let slot = Self.event("Созвон с Костяном", Self.at(15, 0), people: [], emails: [])
        #expect(bind([slot], from: Self.at(15, 0), to: Self.at(15, 52)) == nil)
        #expect(bind([slot], from: Self.at(15, 0), to: Self.at(15, 52), call: true) == "Созвон с Костяном")
        // A call link alone makes it a meeting.
        let linked = Self.event("Zoom", Self.at(15, 0), people: [], emails: [], url: URL(string: "https://zoom.us/j/1"))
        #expect(bind([linked], from: Self.at(15, 0), to: Self.at(15, 52)) == "Zoom")
    }

    @Test func neverAllDayOrDeclinedEvenForACall() {
        let allDay = Self.event("Offsite", Self.at(0, 0), minutes: 24 * 60, allDay: true)
        let declined = Self.event("Declined", Self.at(15, 0), declined: true)
        let slot = Self.event("Focus", Self.at(15, 0), minutes: 30, people: [], emails: [])
        #expect(bind([allDay, declined], from: Self.at(15, 0), to: Self.at(15, 50), call: true) == nil)
        // Something else that qualifies still wins over them.
        #expect(bind([allDay, declined, slot], from: Self.at(15, 0), to: Self.at(15, 50), call: true) == "Focus")
    }

    @Test func onlyAMeetingNamesTheRecording() {
        // A slot with nobody and no link binds, but the summary names it.
        #expect(!CalendarBinding.takesEventTitle(Self.event("Созвон", Self.at(15, 0), people: [], emails: [])))
        #expect(CalendarBinding.takesEventTitle(Self.event("Daisy sync", Self.at(15, 0))))
        #expect(CalendarBinding.takesEventTitle(
            Self.event("Zoom", Self.at(15, 0), people: [], emails: [], url: URL(string: "https://zoom.us/j/1"))))
    }

    @Test func theStartSnapshotKeepsGoogleEventsMidRefresh() {
        // Mid-refresh the published list has EventKit's only; Google's last
        // answer fills in, and merging it again adds nothing twice.
        let apple = [Self.event("Apple", Self.at(9, 0))]
        let google = [
            Self.event("Google only", Self.at(15, 0), externalID: "g-1", localID: "google:1"),
            Self.event("Apple", Self.at(9, 0), externalID: "other", localID: "google:2"),
        ]
        let once = CalendarService.merged(google: google, into: apple)
        #expect(once.map(\.localID) == ["loc-Apple", "google:1"])
        #expect(CalendarService.merged(google: google, into: once).map(\.localID) == ["loc-Apple", "google:1"])
        #expect(CalendarService.merged(google: [], into: apple) == apple)
    }

    // MARK: - A link made while the recording is still finishing

    @Test func theFinalPassKeepsALinkWrittenMeanwhile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finishing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let recordedAt = Self.at(23, 0, day: -2)
        let binding = CalendarBinding.linkedBinding(for: daisySync, recordedAt: recordedAt)
        let original = ["---", "title: \"Meeting 2026-11-30 23:00\"", "daisy_kind: recording", "---", "", "# Meeting"]
            .joined(separator: "\n")
        let url = dir.appendingPathComponent("transcript.md")
        try #require(CalendarBinding.linking(binding, in: original)).write(to: url, atomically: true, encoding: .utf8)

        // What the final pass reads back before it renders the file again…
        let persisted = RecordingSession.persistedUserFields(at: url)
        #expect(persisted.event == binding)
        // …and adopts as the recording's event: the render writes the same
        // lines from it.
        let adopted = DaisyMeeting(binding: try #require(persisted.event))
        #expect(MeetingBinding(externalID: adopted.externalID, localID: adopted.localID, title: adopted.title,
                               startDate: adopted.startDate, platform: adopted.meetingPlatform,
                               attendees: adopted.attendees, attendeeEmails: adopted.attendeeEmails) == binding)
        // A file with no event reads none.
        try original.write(to: url, atomically: true, encoding: .utf8)
        #expect(RecordingSession.persistedUserFields(at: url).event == nil)
    }

    @Test func aRecordingStillFinishingCannotBeLinked() async throws {
        let store = SessionStore.shared
        let id = "test-finishing-\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let text = ["---", "title: \"Meeting\"", "started: 2026-11-30T15:00:13Z", "daisy_kind: recording", "---", ""]
            .joined(separator: "\n")
        try text.write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
        let session = try #require(SessionStore.parseSession(at: dir))

        store.beginProcessing(id, plan: ProcessingPlan(voices: true, namesAndTerms: true, screenText: false, summary: true))
        defer { store.endProcessing(id) }
        #expect(store.busySessionIDs.contains(id))
        #expect(await store.linkEvent(daisySync, to: session) == false)
        #expect(try String(contentsOf: dir.appendingPathComponent("transcript.md"), encoding: .utf8) == text)
        // Nor is it offered.
        #expect(NextMeeting.linkCandidates(for: daisySync, in: [Self.session(id, startedAt: Self.at(23, 0, day: -2))],
                                           now: Self.now, excluding: store.busySessionIDs, calendar: Self.calendar).isEmpty)
    }
}
