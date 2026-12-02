// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CalendarBinding.swift
//  Daisy
//
//  Two late ways for a recording to get its calendar event (Egor 02.12,
//  «Да, делай»), besides the binding at its start: at Stop, the event it
//  overlapped most; and by hand, from the next-meeting block, a past
//  recording linked to the meeting ahead. Both end in the same
//  `daisy_event_*` lines a calendar-bound recording carries
//  (`MarkdownExporter`, `MeetingBinding`), so the rules that find «the
//  same meeting» (`NextMeeting.sameMeetingSessionIDs`, the brief's
//  `matchingSessions`) need nothing of their own. Pure; the store and
//  the recording call in.
//

import DaisyCore
import Foundation

enum CalendarBinding {
    // MARK: - At Stop

    /// The least a recording and an event must share to be bound: ten
    /// minutes, or half the recording when it is shorter than twenty.
    static let minimumOverlap: TimeInterval = 10 * 60

    /// The event a recording that nothing bound at its start belongs to:
    /// the one it overlapped most (then the one whose start is nearest
    /// the recording's), or nil.
    ///
    /// Never an all-day event or one the person declined. A slot with
    /// nobody else in it and no call link («Lunch», «Focus», or «Call
    /// with Kostya» typed in by hand) only for a recording started from
    /// the «Start recording?» ask a call app's launch raised — the 30.11
    /// meeting was exactly that. Audio heard while some call app is open
    /// is not enough: Telegram and Discord are open all day.
    static func eventToBind(
        events: [DaisyMeeting],
        recordingStart: Date,
        recordingEnd: Date,
        startedFromCallApp: Bool
    ) -> DaisyMeeting? {
        let length = recordingEnd.timeIntervalSince(recordingStart)
        guard length > 0 else { return nil }
        let needed = min(minimumOverlap, length / 2)
        var best: (event: DaisyMeeting, overlap: TimeInterval, startGap: TimeInterval)?
        for event in events where !event.isAllDay && !event.isDeclined {
            guard NextMeeting.isMeeting(event) || startedFromCallApp else { continue }
            let overlap = min(recordingEnd, event.endDate).timeIntervalSince(max(recordingStart, event.startDate))
            guard overlap > 0, overlap >= needed else { continue }
            let startGap = abs(event.startDate.timeIntervalSince(recordingStart))
            if let current = best,
               current.overlap > overlap || (current.overlap == overlap && current.startGap <= startGap) {
                continue
            }
            best = (event, overlap, startGap)
        }
        return best?.event
    }

    /// Whether binding a recording to `event` at Stop also gives it the
    /// event's name in place of the placeholder one. Not for a slot with
    /// nobody and no call link: its name is often a note to self
    /// («Созвон»), and the summary names the recording better.
    static func takesEventTitle(_ event: DaisyMeeting) -> Bool {
        NextMeeting.isMeeting(event)
    }

    // MARK: - By hand

    /// Every `daisy_event_*` key a binding writes (`MeetingBinding`).
    nonisolated static let frontmatterKeys = [
        "daisy_event_external_id", "daisy_event_local_id", "daisy_event_title", "daisy_event_start",
        "daisy_event_platform", "daisy_event_attendees", "daisy_event_emails",
    ]

    /// The binding a past recording gets when the person links it to
    /// `meeting`: the event's series (not the coming date's id — the
    /// recording was another date), its title, platform and people as a
    /// calendar-bound recording keeps them, and the recording's own
    /// start, the only date known for it.
    static func linkedBinding(for meeting: DaisyMeeting, recordedAt: Date) -> MeetingBinding {
        MeetingBinding(
            externalID: meeting.seriesExternalID,
            localID: DaisyMeeting.seriesID(of: meeting.localID) ?? meeting.localID,
            title: meeting.title,
            startDate: recordedAt,
            platform: meeting.meetingPlatform,
            attendees: meeting.attendees,
            attendeeEmails: meeting.attendeeEmails
        )
    }

    /// `transcript.md` with the binding's lines in its frontmatter, or nil
    /// when the file has no frontmatter or already names an event — a
    /// binding is never rewritten.
    nonisolated static func linking(_ binding: MeetingBinding, in text: String) -> String? {
        guard let keys = frontmatterKeysPresent(in: text),
              !keys.contains(where: { $0.hasPrefix("daisy_event_") }) else { return nil }
        var out = text
        for line in binding.frontmatterLines() {
            guard let colon = line.range(of: ": ") else { continue }
            out = SessionStore.upsertFrontmatter(
                in: out, key: String(line[..<colon.lowerBound]), value: String(line[colon.upperBound...])
            )
        }
        return out
    }

    /// `transcript.md` without any `daisy_event_*` line — what «Undo»
    /// after a link writes back. Only the frontmatter is touched.
    nonisolated static func unlinking(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "---" })
        else { return text }
        let drop = (1..<end).filter { index in
            frontmatterKeys.contains { lines[index].hasPrefix("\($0):") }
        }
        for index in drop.reversed() { lines.remove(at: index) }
        return lines.joined(separator: "\n")
    }

    /// The keys of the frontmatter at the top of `text`, nil without one.
    nonisolated private static func frontmatterKeysPresent(in text: String) -> [String]? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "---" })
        else { return nil }
        return lines[1..<end].compactMap { line in
            line.firstIndex(of: ":").map { String(line[..<$0]).trimmingCharacters(in: .whitespaces) }
        }
    }
}

extension DaisyMeeting {
    /// The event a session's `daisy_event_*` lines name, as far as they
    /// tell: no end (the start stands in), no call link, no calendar
    /// colour. For a recording that takes a binding written to its file
    /// while it was finishing (`finalizePostStop`).
    nonisolated init(binding: MeetingBinding) {
        self.init(
            externalID: binding.externalID, localID: binding.localID, title: binding.title,
            startDate: binding.startDate, endDate: binding.startDate,
            location: nil, notes: nil, meetingURL: nil, meetingPlatform: binding.platform,
            calendarColorHex: nil, attendees: binding.attendees, attendeeEmails: binding.attendeeEmails
        )
    }
}
