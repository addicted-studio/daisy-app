// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NextMeeting.swift
//  Daisy
//
//  The choices behind the next-meeting block on Home (Egor 01.12): which
//  calendar event it is about, and which past meetings count as "the same
//  meeting" for its unfinished tasks. Pure (no stores, no clock), so both are
//  tested without a calendar or a library.
//

import Foundation

enum NextMeeting {
    enum Phase: Equatable, Sendable {
        /// Later today.
        case upcoming
        /// Started a little while ago, and nothing is recording it.
        case started
        /// Daisy is recording it now.
        case recording
        /// Nothing is left today; the first meeting of tomorrow.
        case tomorrow
    }

    struct Choice: Equatable, Sendable {
        let meeting: DaisyMeeting
        let phase: Phase
    }

    /// How long a started meeting stays in the block when nothing records
    /// it: long enough to start a late recording, short enough that a long
    /// block of time doesn't hide the meeting after it.
    static let startedGrace: TimeInterval = 15 * 60

    /// An event the block can be about: a meeting with someone, not a slot
    /// in the day. All-day events, invitations the person declined, and
    /// events with nobody else and no call link («Lunch», «Focus») don't
    /// count.
    static func isMeeting(_ event: DaisyMeeting) -> Bool {
        guard !event.isAllDay, !event.isDeclined else { return false }
        let hasPeople = event.attendees.contains { !$0.isEmpty }
            || event.attendeeEmails.contains { !$0.isEmpty }
        return hasPeople || event.meetingURL != nil
    }

    /// The meeting the block shows, or nil for no block.
    ///
    /// - A meeting being recorded wins while it records, even past its end.
    /// - Otherwise the first meeting today that hasn't started, or started
    ///   no more than `startedGrace` ago (across midnight too) and hasn't
    ///   been recorded yet.
    /// - With nothing left today, the first meeting tomorrow.
    /// - Parameters:
    ///   - recording: the event the running recording is bound to.
    ///   - recorded: whether a recording of this very meeting exists
    ///     already — a meeting just recorded doesn't come back with
    ///     «Record» for the rest of its grace.
    static func pick(
        events: [DaisyMeeting],
        now: Date,
        recording: DaisyMeeting?,
        recorded: (DaisyMeeting) -> Bool = { _ in false },
        calendar: Calendar = .current
    ) -> Choice? {
        if let recording {
            // The calendar's copy is fresher (a moved end, new people) —
            // but only the same occurrence: every date of a repeating
            // series has the same key, and once an overrunning meeting is
            // past its end the calendar may list only next week's.
            let key = PreMeetingBriefStore.key(for: recording)
            let current = events.first {
                PreMeetingBriefStore.key(for: $0) == key
                    && calendar.isDate($0.startDate, inSameDayAs: recording.startDate)
            } ?? recording
            return Choice(meeting: current, phase: .recording)
        }
        let meetings = events.filter(isMeeting).sorted { $0.startDate < $1.startDate }
        if let today = meetings.first(where: {
            ($0.startDate <= now || calendar.isDate($0.startDate, inSameDayAs: now))
                && $0.endDate > now
                && $0.startDate > now.addingTimeInterval(-startedGrace)
                && !recorded($0)
        }) {
            return Choice(meeting: today, phase: today.startDate > now ? .upcoming : .started)
        }
        // A meeting still running past its grace is behind the person, like
        // a finished one: the next thing ahead is tomorrow's.
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
              let first = meetings.first(where: { calendar.isDate($0.startDate, inSameDayAs: tomorrow) })
        else { return nil }
        return Choice(meeting: first, phase: .tomorrow)
    }

    // MARK: - Unfinished tasks

    /// Past sessions that are the same meeting as `meeting` — strictly.
    ///
    /// Stricter than the brief's match on purpose: on 23.07 the day card
    /// hung one meeting's tasks under another because the two series
    /// shared one attendee (eb8b2ff), and here the tasks sit right under
    /// the meeting's name. A past session counts when it was recorded
    /// from the same calendar event — any date of a repeating series:
    /// EventKit adds `/RID=<start>` to a date's id, so the ids are
    /// compared without it (`DaisyMeeting.seriesID(of:)`) — or with
    /// exactly the same people, or with someone in common
    /// AND the same title — compared whole, without dropping «sync», «call»
    /// or «meeting» as the brief does, so two clients' «Weekly sync» with
    /// one shared colleague stay apart. A title alone or one shared address
    /// alone never counts.
    static func sameMeetingSessionIDs(
        for meeting: DaisyMeeting,
        in sessions: [StoredSession],
        now: Date
    ) -> Set<String> {
        let emails = normalizedEmails(meeting.attendeeEmails)
        let title = exactTitle(meeting.title)
        let series = meeting.seriesExternalID
        var ids = Set<String>()
        for session in sessions where session.startedAt < now && !session.isDemo {
            if let series, DaisyMeeting.seriesID(of: session.linkedEventExternalID) == series {
                ids.insert(session.id)
                continue
            }
            let theirs = normalizedEmails(session.meetingAttendeeEmails)
            guard !emails.isEmpty, !theirs.isEmpty else { continue }
            if theirs == emails {
                ids.insert(session.id)
                continue
            }
            guard !title.isEmpty, !emails.isDisjoint(with: theirs) else { continue }
            let titles = [session.linkedEventTitle ?? "", session.title].map(exactTitle)
            if titles.contains(title) { ids.insert(session.id) }
        }
        return ids
    }

    /// The tracker's items from those sessions that are open or were ticked
    /// off today (struck through, as on the day card), in the tracker's own
    /// order — newest meeting first — so a tick never moves a row out from
    /// under the pointer.
    static func unfinishedTasks(
        for meeting: DaisyMeeting,
        items: [TrackedActionItem],
        sessions: [StoredSession],
        now: Date,
        calendar: Calendar = .current
    ) -> [TrackedActionItem] {
        let ids = sameMeetingSessionIDs(for: meeting, in: sessions, now: now)
        guard !ids.isEmpty else { return [] }
        return items.filter { item in
            guard ids.contains(item.sessionID) else { return false }
            guard let doneAt = item.doneAt else { return true }
            return calendar.isDate(doneAt, inSameDayAs: now)
        }
    }

    // MARK: - Linking a past recording by hand

    /// How far back the block offers recordings to link.
    static let linkWindow: TimeInterval = 30 * 86_400

    /// Whether linking a recording to `meeting` would make the rules above
    /// find it: the link writes the event's series and people into the
    /// session, so the meeting needs one of the two.
    static func canLink(_ meeting: DaisyMeeting) -> Bool {
        meeting.seriesExternalID != nil || !normalizedEmails(meeting.attendeeEmails).isEmpty
    }

    /// Recordings the person may link to `meeting` as a past date of it,
    /// most likely first: meetings of the last 30 days with no calendar
    /// event of their own (a bound one is never rewritten), not today's
    /// (a recording of the meeting's own day would read as «already
    /// recorded»), with a transcript to write the link into, and not one
    /// Daisy is still recording or finishing (`live`: the store's
    /// `busySessionIDs` — its file is rewritten whole). Likely means
    /// the same weekday and a start near the meeting's time, then words
    /// of the title in common; then newest first.
    static func linkCandidates(
        for meeting: DaisyMeeting,
        in sessions: [StoredSession],
        now: Date,
        excluding live: Set<String> = [],
        calendar: Calendar = .current
    ) -> [StoredSession] {
        let since = now.addingTimeInterval(-linkWindow)
        let titleWords = Set(PreMeetingBriefStore.normalizeTitle(meeting.title).split(separator: " "))
        let weekday = calendar.component(.weekday, from: meeting.startDate)
        let minuteOfDay = { (date: Date) -> Int in
            let c = calendar.dateComponents([.hour, .minute], from: date)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        let meetingMinute = minuteOfDay(meeting.startDate)
        func score(_ session: StoredSession) -> Int {
            var score = 0
            if calendar.component(.weekday, from: session.startedAt) == weekday { score += 2 }
            let apart = abs(minuteOfDay(session.startedAt) - meetingMinute)
            if min(apart, 24 * 60 - apart) <= 90 { score += 2 }
            let words = Set(PreMeetingBriefStore.normalizeTitle(session.title).split(separator: " "))
            score += 3 * min(2, words.intersection(titleWords).count)
            return score
        }
        return sessions
            .filter { session in
                session.startedAt < now && session.startedAt >= since
                    && !calendar.isDate(session.startedAt, inSameDayAs: meeting.startDate)
                    && session.kind == .recording && !session.isVoiceNote && !session.isDemo
                    && session.transcriptURL != nil && !session.cloudEvicted
                    && session.linkedEventExternalID == nil && session.linkedEventTitle == nil
                    && !live.contains(session.id)
            }
            .map { (session: $0, score: score($0)) }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.session.startedAt > b.session.startedAt
            }
            .map(\.session)
    }

    /// Whether «Record» can start this meeting now: not while another
    /// recording runs or is paused — on Home one click must not end a
    /// voice note or a manual recording (the preparation window's «Start
    /// recording» still may, on purpose) — and not mid start or stop.
    static func canRecord(status: RecordingSession.Status) -> Bool {
        switch status {
        case .recording, .paused, .preparing, .stopping: false
        default: true
        }
    }

    /// Lowercased words, punctuation as spaces: «Weekly sync · North» and
    /// «weekly sync – north» are one title, «Weekly call» is another.
    private static func exactTitle(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func normalizedEmails(_ raw: [String]) -> Set<String> {
        Set(raw.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { $0.contains("@") })
    }
}
