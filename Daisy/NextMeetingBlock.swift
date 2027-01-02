// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NextMeetingBlock.swift
//  Daisy
//
//  The next meeting at the top of Home (Egor 01.12, built 02.12): what the
//  preparation window holds, out where people see it — the people, the
//  unfinished tasks from past meetings with them, the brief, and a place
//  for the plan — with «Record» for a meeting today. Which meeting and
//  which tasks: `NextMeeting`. The full preparation window still opens
//  from the title, «Full brief» and «Open».
//

import SwiftUI
import UniformTypeIdentifiers

/// The block as Home shows it: picks the meeting, feeds the card.
struct NextMeetingBlock: View {
    @Bindable var session: RecordingSession
    let settings: AppSettings
    let onOpenMeeting: (DaisyMeeting) -> Void

    @Bindable private var calendar = CalendarService.shared
    @Bindable private var sessions = SessionStore.shared
    @Bindable private var actionItems = ActionItemStore.shared
    @Bindable private var preparations = MeetingPreparationStore.shared
    @Bindable private var briefs = PreMeetingBriefStore.shared

    var body: some View {
        // Half a minute is fine enough for «In 25 min» and for a meeting
        // to hand over to the next one.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let choice = NextMeeting.pick(
                events: calendar.upcomingEvents,
                now: context.date,
                recording: recordingMeeting,
                recorded: wasRecorded
            ) {
                // The gap under the card is the card's own: with no
                // meeting the block is empty, and a stack's spacing around
                // an empty child pushed Home's left column 16 pt below the
                // right one (Egor 02.01.2027).
                content(choice, now: context.date)
                    .padding(.bottom, HomeView.columnGap)
            }
        }
    }

    /// The event the running recording is bound to, if any.
    private var recordingMeeting: DaisyMeeting? {
        switch session.status {
        case .recording, .paused: session.boundMeeting
        default: nil
        }
    }

    /// A session of the Library was recorded from this very event today
    /// (by the event's provider id, which a session keeps on disk).
    private func wasRecorded(_ meeting: DaisyMeeting) -> Bool {
        guard let id = meeting.externalID, !id.isEmpty else { return false }
        return sessions.sessions.contains {
            $0.linkedEventExternalID == id
                && Calendar.current.isDate($0.startedAt, inSameDayAs: meeting.startDate)
        }
    }

    private func content(_ choice: NextMeeting.Choice, now: Date) -> some View {
        let meeting = choice.meeting
        let history = briefs.history(for: meeting, now: now)
        let showsBrief: Bool = {
            guard !history.isEmpty else { return false }
            if case .noHistory = briefs.state(for: meeting) { return false }
            return true
        }()
        // Nothing is drawn while the brief is being written (Egor 23.12):
        // it appears when it is ready.
        let briefIsLoading: Bool = {
            guard settings.preMeetingBriefEnabled else { return false }
            switch briefs.state(for: meeting) {
            case .idle, .generating: return true
            default: return false
            }
        }()
        return NextMeetingCard(
            meeting: meeting,
            phase: choice.phase,
            now: now,
            tasks: NextMeeting.unfinishedTasks(
                for: meeting, items: actionItems.items, sessions: sessions.sessions, now: now
            ),
            recordDisabled: !NextMeeting.canRecord(status: session.status),
            recordHelp: session.status == .recording || session.status == .paused
                ? String(localized: "Another recording is on") : nil,
            onRecord: { record(meeting) },
            onOpen: { onOpenMeeting(meeting) },
            onToggleTask: { item in actionItems.setDone(item, done: !item.isDone) },
            showsBrief: showsBrief,
            briefIsLoading: briefIsLoading,
            noHistory: noHistory(for: choice, history: history, now: now),
            brief: {
                PreMeetingBriefSummary(
                    meeting: meeting,
                    settings: settings,
                    pastMeetings: history.count,
                    onOpenFull: { onOpenMeeting(meeting) }
                )
            },
            plan: {
                NextMeetingPlanEditor(meeting: meeting, settings: settings) { onOpenMeeting(meeting) }
            }
        )
        .id(PreMeetingBriefStore.key(for: meeting))
    }

    /// The quiet line for a meeting with no past recordings found — by
    /// the tasks' rule or the brief's — with «Link a recording» when a
    /// link would make those rules find one (Egor 02.12: the 30.11 call
    /// with the same person was recorded with no calendar event).
    /// Not while this meeting is being recorded: that recording is its
    /// history from now on.
    private func noHistory(for choice: NextMeeting.Choice, history: [StoredSession], now: Date) -> NextMeetingNoHistory? {
        let meeting = choice.meeting
        guard choice.phase != .recording, history.isEmpty,
              NextMeeting.sameMeetingSessionIDs(for: meeting, in: sessions.sessions, now: now).isEmpty
        else { return nil }
        let options = NextMeeting.canLink(meeting)
            ? NextMeeting.linkCandidates(
                for: meeting, in: sessions.sessions, now: now, excluding: sessions.busySessionIDs
            ).prefix(20).map(NextMeetingLinkOption.init(session:))
            : []
        return NextMeetingNoHistory(
            hasPeople: !NextMeetingCard<EmptyView, EmptyView>.people(of: meeting).isEmpty,
            options: Array(options),
            onLink: { link($0, to: meeting) }
        )
    }

    /// Writes the meeting's calendar identity into the chosen recording,
    /// with «Undo» for a slip of the hand.
    private func link(_ sessionID: String, to meeting: DaisyMeeting) {
        guard let session = sessions.sessions.first(where: { $0.id == sessionID }) else { return }
        Task {
            guard await sessions.linkEvent(meeting, to: session) else {
                ToastCenter.shared.show(String(localized: "Couldn’t link the recording"), style: .warning)
                return
            }
            ToastCenter.shared.showAction(
                String(localized: "Recording linked to “\(meeting.title)”"),
                actionLabel: String(localized: "Undo"),
                duration: .seconds(10)
            ) {
                guard let linked = SessionStore.shared.sessions.first(where: { $0.id == sessionID }) else { return }
                Task { await SessionStore.shared.unlinkEvent(from: linked) }
            }
        }
    }

    private func record(_ meeting: DaisyMeeting) {
        var draft = preparations.draft(for: meeting, settings: settings)
        draft = preparations.saveFromHome(draft, meeting: meeting)
        MeetingPreparationSheet.startRecording(meeting, preparation: draft, session: session)
    }
}

extension MeetingPreparationStore {
    /// Saves a draft changed or recorded from Home. The first save of a
    /// new preparation links its related tasks, as opening the preparation
    /// window first would have — so «Record» here starts the same
    /// recording as «Start recording» there. Returns what was saved.
    @discardableResult
    func saveFromHome(_ draft: MeetingPreparation, meeting: DaisyMeeting) -> MeetingPreparation {
        var value = draft
        if !hasPreparation(for: meeting) {
            value.linkedTaskIDs = MeetingPreparationSheet.relatedTasks(
                for: meeting,
                linked: value.linkedTaskIDs,
                sessions: SessionStore.shared.sessions,
                items: ActionItemStore.shared.items
            ).map(\.id)
        }
        save(value)
        return value
    }
}

// MARK: - The card

/// What the block draws, given everything it needs; the look tests draw it
/// in each state with made-up meetings.
struct NextMeetingCard<Brief: View, Plan: View>: View {
    let meeting: DaisyMeeting
    let phase: NextMeeting.Phase
    let now: Date
    let tasks: [TrackedActionItem]
    var recordDisabled = false
    /// Why «Record» is off, when it is for a reason the person can see.
    var recordHelp: String? = nil
    var onRecord: () -> Void = {}
    var onOpen: () -> Void = {}
    var onToggleTask: (TrackedActionItem) -> Void = { _ in }
    /// False when there is no history with these people: no brief section.
    var showsBrief = true
    /// The brief is being written: its view is kept, so it goes on being
    /// asked for, but takes no room and has no section yet.
    var briefIsLoading = false
    /// The line that says no past recordings were found, and lets the
    /// person link one; nil when there are some.
    var noHistory: NextMeetingNoHistory? = nil
    @ViewBuilder let brief: () -> Brief
    @ViewBuilder let plan: () -> Plan

    @State private var showsAllTasks = false

    /// Same glyph column as the day card's rows.
    static var glyphColumn: CGFloat { 20 }
    private static var shownTasks: Int { 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !people.isEmpty { participants }
            if let noHistory {
                divider
                noHistory
            }
            if !tasks.isEmpty {
                divider
                taskList
            }
            if showsBrief, briefIsLoading {
                brief()
                    .frame(height: 0)
                    .padding(.top, -12)
                    .accessibilityHidden(true)
            } else if showsBrief {
                divider
                VStack(alignment: .leading, spacing: 8) {
                    NextMeetingSectionLabel(title: "Brief")
                    brief()
                }
            }
            divider
            plan()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.daisyBgElevated, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if let eyebrow {
                    Text(eyebrow)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                }
                Button(action: onOpen) {
                    Text(meeting.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.daisyTextPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .help("Open the meeting’s preparation")
                Text(timeLine)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            switch phase {
            case .upcoming, .started:
                Button("Record", action: onRecord)
                    .buttonStyle(NextMeetingRecordButtonStyle(prominent: recordIsProminent))
                    .disabled(recordDisabled)
                    .help(recordHelp ?? "")
            case .recording:
                HStack(spacing: 6) {
                    Circle().fill(Color.daisyRecording).frame(width: 7, height: 7)
                    Text("Recording now")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Color.daisyTextPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule(style: .continuous).fill(Color.daisySelectionBackground))
            case .tomorrow:
                EmptyView()
            }
        }
    }

    /// Quiet until it is nearly time (Egor 23.12): filled from five minutes
    /// before the start, and while the meeting is on.
    private var recordIsProminent: Bool {
        Self.recordIsProminent(phase: phase, start: meeting.startDate, now: now)
    }

    static func recordIsProminent(phase: NextMeeting.Phase, start: Date, now: Date) -> Bool {
        switch phase {
        case .started: true
        case .upcoming: start.timeIntervalSince(now) <= 5 * 60
        case .recording, .tomorrow: false
        }
    }

    /// Only a meeting that is on says so; the next one needs no caption
    /// over its title (Egor 23.12).
    private var eyebrow: LocalizedStringKey? {
        switch phase {
        case .upcoming, .tomorrow: nil
        case .started, .recording: "Happening now"
        }
    }

    private var timeLine: String {
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        let start = meeting.startDate.formatted(time)
        let span = "\(start)–\(meeting.endDate.formatted(time))"
        switch phase {
        case .upcoming:
            return String(localized: "In \(Self.duration(from: now, to: meeting.startDate)) · \(span)")
        case .tomorrow:
            return String(localized: "Tomorrow, \(start)")
        case .started, .recording:
            guard meeting.endDate > now else { return span }
            return String(localized: "\(span) · \(Self.duration(from: now, to: meeting.endDate)) left")
        }
    }

    /// «25 min», «2 hr 10 min» — rounded up to the minute, at least one.
    static func duration(from start: Date, to end: Date) -> String {
        let minutes = max(1, Int((end.timeIntervalSince(start) / 60).rounded(.up)))
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.allowedUnits = minutes >= 60 ? [.hour, .minute] : [.minute]
        return formatter.string(from: TimeInterval(minutes * 60)) ?? "\(minutes)"
    }

    private var people: [String] { Self.people(of: meeting) }

    /// Names, or the addresses when the invitation has no names.
    static func people(of meeting: DaisyMeeting) -> [String] {
        let names = meeting.attendees.filter { !$0.isEmpty }
        return names.isEmpty ? meeting.attendeeEmails.filter { !$0.isEmpty } : names
    }

    private var participants: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "person.2")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: Self.glyphColumn)
            Text(peopleLine)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private var peopleLine: String {
        let shown = people.prefix(3).joined(separator: ", ")
        let rest = people.count - 3
        guard rest > 0 else { return shown }
        return String(localized: "\(shown) and \(rest) more")
    }

    // MARK: Tasks

    private var divider: some View {
        Rectangle()
            .fill(Color.daisyDivider.opacity(0.5))
            .frame(height: 1)
            .padding(.horizontal, -16)
    }

    private var taskList: some View {
        VStack(alignment: .leading, spacing: 8) {
            NextMeetingSectionLabel(title: "Still open from past meetings")
            VStack(alignment: .leading, spacing: 6) {
                ForEach(showsAllTasks ? tasks : Array(tasks.prefix(Self.shownTasks))) { item in
                    taskRow(item)
                }
                if !showsAllTasks, tasks.count > Self.shownTasks {
                    Button {
                        showsAllTasks = true
                    } label: {
                        Text("\(tasks.count - Self.shownTasks) more")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, Self.glyphColumn + 8)
                }
            }
        }
    }

    private func taskRow(_ item: TrackedActionItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                onToggleTask(item)
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isDone ? Color.daisyHomeAccent : Color.secondary)
                    .frame(width: Self.glyphColumn)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.text)
                    .font(.callout.weight(.medium))
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(item.sessionTitle) · \(item.sessionDate.formatted(.dateTime.day().month(.abbreviated)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - No past recordings

/// A recording the person may link to the meeting, as the list shows it.
struct NextMeetingLinkOption: Identifiable, Equatable {
    let id: String
    let title: String
    let startedAt: Date
    let durationSec: Int

    init(id: String, title: String, startedAt: Date, durationSec: Int) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.durationSec = durationSec
    }

    init(session: StoredSession) {
        self.init(id: session.id, title: session.title, startedAt: session.startedAt, durationSec: session.durationSec)
    }
}

/// «No recordings with them yet» and, when there are recordings to
/// choose from, «Link a recording»: a list of the last 30 days' meetings
/// recorded with no calendar event, most likely first
/// (`NextMeeting.linkCandidates`).
struct NextMeetingNoHistory: View {
    let hasPeople: Bool
    let options: [NextMeetingLinkOption]
    var onLink: (String) -> Void = { _ in }

    @State private var choosing = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: NextMeetingCard<EmptyView, EmptyView>.glyphColumn)
            Text(hasPeople ? LocalizedStringKey("No recordings with them yet") : "No recordings of this meeting yet")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 8)
            if !options.isEmpty {
                NextMeetingLinkButton(title: "Link a recording") { choosing = true }
                    .help("Choose a past recording of this meeting")
                    .popover(isPresented: $choosing, arrowEdge: .bottom) {
                        NextMeetingLinkList(options: options) { id in
                            choosing = false
                            onLink(id)
                        }
                    }
            }
        }
    }
}

/// The list «Link a recording» opens — the preparation window's project
/// list, with the date and length under each title.
struct NextMeetingLinkList: View {
    let options: [NextMeetingLinkOption]
    var onPick: (String) -> Void = { _ in }

    private static let rowHeight: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NextMeetingSectionLabel(title: "Last 30 days")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(options) { option in
                        Button {
                            onPick(option.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                    .font(.callout)
                                    .foregroundStyle(Color.daisyTextPrimary)
                                    .lineLimit(1)
                                Text(Self.caption(option))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: min(CGFloat(options.count), 6) * Self.rowHeight)
        }
        .frame(width: 300)
        .padding(12)
    }

    /// «Mon, 30 Nov, 23:00 · 52 min».
    static func caption(_ option: NextMeetingLinkOption) -> String {
        let when = option.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        guard option.durationSec > 0 else { return when }
        let length = NextMeetingCard<EmptyView, EmptyView>.duration(
            from: option.startedAt, to: option.startedAt.addingTimeInterval(TimeInterval(option.durationSec))
        )
        return "\(when) · \(length)"
    }
}

/// The small uppercase label every section of the block opens with — the
/// day card's.
struct NextMeetingSectionLabel: View {
    let title: LocalizedStringKey
    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
    }
}

/// «Full brief ›», «Open ›», «Settings ›».
struct NextMeetingLinkButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(Color.daisyTextPrimary)
        }
        .buttonStyle(.plain)
    }
}

/// «Record» in the block: a small quiet capsule, filled when it is time
/// (Egor 23.12).
private struct NextMeetingRecordButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .foregroundStyle(prominent ? Color.white : Color.daisyTextPrimary)
            .background(Capsule(style: .continuous).fill(prominent ? Color.daisyRecordIdle : Color.daisySelectionBackground))
            .contentShape(Capsule(style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.5)
            .animation(.easeInOut(duration: 0.2), value: prominent)
    }
}

// MARK: - The plan

/// The plan in the block: its first line with «Open» when there is one;
/// otherwise a field to paste or type it and a place to drop or attach a
/// file — the same import and the same saved draft as the
/// preparation window.
struct NextMeetingPlanEditor: View {
    let meeting: DaisyMeeting
    let settings: AppSettings
    let onOpen: () -> Void

    @Bindable private var preparations = MeetingPreparationStore.shared
    @State private var isChoosingFile = false
    @State private var importing = false
    @State private var pendingImport: ExtractedMeetingPlanFile?
    @State private var importError: String?
    @State private var isDropTargeted = false
    @FocusState private var focused: Bool

    var body: some View {
        let draft = preparations.draft(for: meeting, settings: settings)
        NextMeetingPlanSection(
            planText: Binding(
                get: { draft.planText },
                set: { text in
                    var changed = preparations.draft(for: meeting, settings: settings)
                    changed.planText = text
                    preparations.saveFromHome(changed, meeting: meeting)
                }
            ),
            fileName: draft.planSource?.fileName,
            importing: importing,
            isDropTargeted: isDropTargeted,
            focused: $focused,
            onChooseFile: { isChoosingFile = true },
            onOpen: onOpen
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            importFile(from: url)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .fileImporter(
            isPresented: $isChoosingFile,
            allowedContentTypes: MeetingPlanFileExtractor.supportedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { importFile(from: url) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    importError = error.localizedDescription
                }
            }
        }
        .alert("Replace current plan?", isPresented: Binding(
            get: { pendingImport != nil },
            set: { if !$0 { pendingImport = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingImport = nil }
            Button("Replace", role: .destructive) {
                if let pendingImport { apply(pendingImport) }
                pendingImport = nil
            }
        } message: {
            Text("Importing this file will replace the plan text you entered manually.")
        }
        .alert("Couldn’t import file", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }

    private func importFile(from url: URL) {
        guard !importing else { return }
        importing = true
        Task {
            defer { importing = false }
            do {
                let imported = try await MeetingPlanImport.extract(from: url)
                let current = preparations.draft(for: meeting, settings: settings)
                // Text typed by hand is asked about, as in the window; a
                // plan that came from a file is simply replaced.
                let typed = current.planSource == nil
                    && !current.planText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if typed { pendingImport = imported } else { apply(imported) }
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private func apply(_ imported: ExtractedMeetingPlanFile) {
        var changed = preparations.draft(for: meeting, settings: settings)
        changed.planText = imported.text
        changed.planSource = imported.source
        preparations.saveFromHome(changed, meeting: meeting)
        focused = false
    }
}

/// What the plan part draws; separate from the editor so the look tests
/// can draw it without a store.
struct NextMeetingPlanSection: View {
    @Binding var planText: String
    let fileName: String?
    var importing = false
    var isDropTargeted = false
    var focused: FocusState<Bool>.Binding
    var onChooseFile: () -> Void = {}
    var onOpen: () -> Void = {}

    /// The empty field is a text field only once it is clicked, so the
    /// window never opens with the cursor in it (Egor 23.12).
    @State private var isEditing = false

    private var lines: [String] {
        planText.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The empty field says what it is for; only a plan that is
            // there needs the label (Egor 23.12).
            if !importing, !lines.isEmpty, !focused.wrappedValue {
                NextMeetingSectionLabel(title: "Meeting plan")
            }
            if importing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Importing file…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            } else if !lines.isEmpty, !focused.wrappedValue {
                summary
            } else {
                field
            }
        }
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: fileName == nil ? "list.bullet" : "doc.text")
                .font(.callout)
                .foregroundStyle(Color.daisyHomeAccent)
                .frame(width: NextMeetingCard<EmptyView, EmptyView>.glyphColumn)
            VStack(alignment: .leading, spacing: 2) {
                Text(lines[0])
                    .font(.callout)
                    .lineLimit(1)
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            NextMeetingLinkButton(title: "Open", action: onOpen)
        }
    }

    private var caption: String? {
        let more = lines.count - 1
        let rest: String? = more > 0 ? String(localized: "\(more) more lines") : nil
        switch (fileName, rest) {
        case let (file?, rest?): return "\(file) · \(rest)"
        case let (file?, nil): return file
        case let (nil, rest?): return rest.prefix(1).uppercased() + rest.dropFirst()
        case (nil, nil): return nil
        }
    }

    private var field: some View {
        let empty = planText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: empty ? .center : .top, spacing: 10) {
            if empty, !isEditing {
                Text("Paste a meeting plan or attach a file")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { isEditing = true }
                    .accessibilityAddTraits(.isButton)
            } else {
                TextField("Paste a meeting plan or attach a file", text: $planText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .lineLimit(1...10)
                    .focused(focused)
                    .onAppear {
                        guard isEditing else { return }
                        DispatchQueue.main.async { focused.wrappedValue = true }
                    }
            }
            if empty {
                Button(action: onChooseFile) {
                    Image(systemName: "paperclip")
                        .font(.body)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Attach a file: TXT, Markdown, PDF or DOCX")
                .accessibilityLabel("Attach a file")
            }
        }
        .onChange(of: focused.wrappedValue) { _, isFocused in
            if !isFocused { isEditing = false }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, empty ? 0 : 12)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(
            isDropTargeted || !empty ? Color.daisySelectionBackground.opacity(empty ? 1 : 0.45) : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    focused.wrappedValue || isDropTargeted ? Color.daisyTextSecondary : Color.daisyDivider,
                    style: StrokeStyle(lineWidth: focused.wrappedValue ? 1.25 : 1, dash: empty && !focused.wrappedValue ? [5, 4] : [])
                )
        )
    }
}
