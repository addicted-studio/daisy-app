// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LiveRecordingView.swift
//  Daisy
//
//  The recording that is running now, in the Library (Egor, 30.11.2026:
//  the menu-bar window goes; «начинай», 23.12).
//
//  A recording is a Library entry from its first second: a row at the top
//  of the list while it runs, and a page with the live transcript, the
//  live translation, the title, the calendar event and Stop. After Stop
//  the same selection shows the saved recording (`SessionDetailView`), so
//  the person never changes place.
//
//  Nothing here opens the main window or takes focus: the page is there
//  for whoever looks, and a call keeps the keyboard.
//
//  This is step one of the plan. The menu-bar window (`ContentView`)
//  still exists and shows the same session; it goes in a later release.
//

import EventKit
import SwiftUI

// MARK: - Which recording the Library shows as live

extension RecordingSession {
    /// The folder name of the recording the Library shows as running, nil
    /// when there is none. A dictation is not a Library entry (its folder
    /// is deleted at paste), so it never has one.
    var libraryLiveID: String? {
        LiveRecordingPlace.liveID(
            status: status,
            isDictation: currentMode == .dictation,
            directoryName: sessionDirectory?.lastPathComponent
        )
    }
}

/// The decisions behind the live row and page, kept free of views so the
/// tests can read them.
nonisolated enum LiveRecordingPlace {
    /// See `RecordingSession.libraryLiveID`.
    static func liveID(
        status: RecordingSession.Status,
        isDictation: Bool,
        directoryName: String?
    ) -> String? {
        guard !isDictation, let directoryName else { return nil }
        switch status {
        case .preparing, .recording, .paused, .stopping: return directoryName
        case .idle, .summarizing, .finished, .failed: return nil
        }
    }

    /// Whether the detail pane shows the live page for the selected row.
    ///
    /// While the recording runs: yes. Right after Stop there is a moment
    /// when the session is no longer live but the Library has not read the
    /// saved folder yet; the live page stays through it, so the pane never
    /// flashes «Select a recording» between the two.
    static func showsLivePage(
        selectedID: String,
        liveID: String?,
        sessionDirectoryName: String?,
        isDictation: Bool,
        storeHasRow: Bool
    ) -> Bool {
        if liveID == selectedID { return true }
        return !isDictation && sessionDirectoryName == selectedID && !storeHasRow
    }

    /// m:ss, or h:mm:ss from the first hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

// MARK: - Row in the list

/// The running recording's row, pinned above the list.
struct LiveRecordingRow: View {
    let title: String
    let status: RecordingSession.Status
    let elapsed: TimeInterval

    init(session: RecordingSession) {
        self.init(title: session.title, status: session.status, elapsed: session.elapsed)
    }

    init(title: String, status: RecordingSession.Status, elapsed: TimeInterval) {
        self.title = title
        self.status = status
        self.elapsed = elapsed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.isEmpty ? String(localized: "Untitled meeting") : title)
                .font(.callout.weight(.medium))
                .lineLimit(1)
            LiveRecordingStateLine(status: status, elapsed: elapsed)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// «● Recording · 12:04» — the dot, the state and the running time.
struct LiveRecordingStateLine: View {
    let status: RecordingSession.Status
    let elapsed: TimeInterval

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(status == .paused ? Color.daisyPaused : Color.daisyRecording)
                .frame(width: 7, height: 7)
            Text(label)
            if status == .recording || status == .paused {
                Text("·").foregroundStyle(.tertiary)
                Text(LiveRecordingPlace.clock(elapsed))
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var label: String {
        switch status {
        case .preparing: return String(localized: "Preparing…")
        case .paused: return String(localized: "Paused")
        case .recording: return String(localized: "Recording")
        default: return String(localized: "Saving…")
        }
    }
}

// MARK: - Page

/// The running recording's page in the Library's detail pane: the session
/// read into `LiveRecordingPage`, which draws it.
struct LiveRecordingView: View {
    @Bindable var session: RecordingSession

    private var settings: AppSettings { session.settings }

    private var showsLiveTranslation: Bool {
        LiveTranscriptTranslation.isSupported
            && session.liveTranslationIsLive
            && settings.liveTranscriptionTier != .off
    }

    var body: some View {
        let translates = showsLiveTranslation
        LiveRecordingPage(
            title: $session.title,
            status: session.status,
            elapsed: session.elapsed,
            isMeeting: session.currentMode == .meeting,
            eventTitle: session.boundMeeting?.title,
            segments: session.displaySegments,
            origin: session.startedAt ?? Date(),
            displayName: settings.userDisplayName,
            liveTranscriptOff: settings.liveTranscriptionTier == .off,
            translation: translates ? session.liveTranslation : nil,
            translationFor: { translates ? session.liveTranslation.translation(for: $0) : nil },
            resetKey: session.sessionDirectory,
            onPause: { Task { await session.pause() } },
            onResume: { Task { await session.resume() } },
            onStop: { Task { await session.stop() } },
            catchUp: { await session.catchUpRecap() },
            eventMenu: { eventMenu },
            warnings: { warnings }
        )
        .liveTranslationDownloads(session.liveTranslation)
    }

    /// What the menu-bar window showed: the model still loading, and
    /// whether the other side of the call is being heard.
    @ViewBuilder
    private var warnings: some View {
        if session.status == .preparing {
            ModelDownloadPill(settings: settings)
        }
        // The other side of the call: heard («Recording both sides») or
        // not, with a click that fixes it. Here since the sidebar went
        // (27.12.2026). Muted when the person opted out of
        // meeting-permission reminders (Settings → Privacy).
        if !settings.suppressMeetingPermissionReminders {
            SystemAudioStatusPill(session: session)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    // MARK: Calendar event

    /// Ties the running recording to a calendar event, or unties it. The
    /// menu-bar window only offered this before Record.
    private var eventMenu: some View {
        Menu {
            if CalendarService.shared.authorizationStatus != .fullAccess {
                Button {
                    AppNavigation.shared.openInSettings(.connections, row: .calendarApple)
                } label: {
                    Label("Connect Calendar in Settings…", systemImage: "gear")
                }
            } else if eventChoices.isEmpty, session.boundMeeting == nil {
                Text("No upcoming events")
            } else {
                if session.boundMeeting != nil {
                    Button {
                        session.bind(to: nil)
                    } label: {
                        Label("Clear selection", systemImage: "xmark.circle")
                    }
                    Divider()
                }
                ForEach(eventChoices) { meeting in
                    Button {
                        session.bind(to: meeting)
                    } label: {
                        if session.boundMeeting?.localID == meeting.localID {
                            Label(meeting.title, systemImage: "checkmark")
                        } else {
                            Text(meeting.title)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: session.boundMeeting == nil ? "calendar" : "calendar.badge.checkmark")
                .foregroundStyle(session.boundMeeting == nil ? Color.secondary : Color.daisyAccent)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Bind this recording to an upcoming calendar event")
        .disabled(session.status == .stopping)
    }

    /// Events around now: the ones running and the ones about to start,
    /// the same window the menu-bar picker uses.
    private var eventChoices: [DaisyMeeting] {
        let now = Date()
        let cutoff = now.addingTimeInterval(CalendarService.upcomingWindowSec)
        return CalendarService.shared.upcomingEvents
            .filter { $0.startDate <= cutoff && $0.endDate >= now }
    }
}

/// The page itself, drawn from values, so it can be looked at without a
/// recording (`LiveRecordingLookTests`).
struct LiveRecordingPage<EventMenu: View, Warnings: View>: View {
    @Binding var title: String
    let status: RecordingSession.Status
    let elapsed: TimeInterval
    let isMeeting: Bool
    let eventTitle: String?
    let segments: [TranscriptSegment]
    let origin: Date
    let displayName: String
    /// The person's choice, and always on a Mac with 8 GB (`LowMemoryMac`).
    let liveTranscriptOff: Bool
    /// nil when the live translation is not offered.
    let translation: LiveTranscriptTranslation?
    let translationFor: (TranscriptSegment) -> String?
    /// Changes with the recording: a recap belongs to the one it was asked in.
    let resetKey: URL?
    let onPause: () -> Void
    let onResume: () -> Void
    let onStop: () -> Void
    let catchUp: () async -> CatchUp.Outcome
    @ViewBuilder let eventMenu: () -> EventMenu
    @ViewBuilder let warnings: () -> Warnings

    @State private var isPinnedToBottom = true
    @State private var containerBottomY: CGFloat = 0
    @State private var catchUpResult: CatchUp.Outcome?
    @State private var catchUpRunning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        transcript(proxy: proxy)
                        Color.clear
                            .frame(height: 1)
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: LivePinnedKey.self,
                                        value: geo.frame(in: .global).maxY <= containerBottomY + 24
                                    )
                                }
                            )
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: LiveBottomKey.self, value: geo.frame(in: .global).maxY)
                    }
                )
                .onPreferenceChange(LiveBottomKey.self) { containerBottomY = $0 }
                .onPreferenceChange(LivePinnedKey.self) { isPinnedToBottom = $0 }
            }
            Divider()
            consentLine
        }
        .background(Color.daisyBgPrimary)
        .onChange(of: resetKey) { _, _ in catchUpResult = nil }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Meeting title", text: $title, prompt: Text("Untitled meeting"))
                    .textFieldStyle(.plain)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                if isMeeting {
                    eventMenu()
                }
            }
            HStack(spacing: 8) {
                LiveRecordingStateLine(status: status, elapsed: elapsed)
                if let eventTitle {
                    Text("·").font(.caption).foregroundStyle(.tertiary)
                    Label(eventTitle, systemImage: "calendar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            // The buttons wrap under each other in a narrow pane, next to
            // a call window.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { controls }
                VStack(alignment: .leading, spacing: 8) { controls }
            }
            warnings()
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch status {
        case .recording:
            Button {
                onPause()
            } label: { Label("Pause", systemImage: "pause.fill") }
        case .paused:
            Button {
                onResume()
            } label: { Label("Resume", systemImage: "play.fill") }
        default:
            EmptyView()
        }
        Button {
            onStop()
        } label: { Label("Stop & save", systemImage: "stop.fill") }
            .disabled(!(status == .recording || status == .paused))
            .help("Finish the recording: run the final transcribe, save markdown, and (if enabled) summarize.")
    }

    // MARK: Transcript

    private var liveWindowCount: Int { 200 }

    @ViewBuilder
    private func transcript(proxy: ScrollViewProxy) -> some View {
        let display = segments
        let windowed = display.count > liveWindowCount
            ? Array(display.suffix(liveWindowCount))
            : display
        let lastTranslation = display.last.flatMap(translationFor) ?? ""
        let autoscrollKey = "\(display.count)\u{1F}\(display.last?.text ?? "")\u{1F}\(lastTranslation)"

        HStack {
            Text("Transcript")
                .font(.subheadline.weight(.semibold))
            Spacer()
            catchUpButton(hasSegments: !display.isEmpty)
            if let translation {
                LiveTranslationMenu(translation: translation)
            }
        }
        if let translation {
            LiveTranslationNoteView(translation: translation)
        }
        catchUpCard

        if windowed.isEmpty {
            emptyState
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(windowed) { segment in
                    SegmentRow(
                        segment: segment,
                        origin: origin,
                        displayName: displayName,
                        translation: translationFor(segment)
                    )
                    .id(segment.id)
                }
            }
            .onChange(of: autoscrollKey) { _, _ in
                guard isPinnedToBottom, let last = display.last?.id else { return }
                proxy.scrollTo(last, anchor: .bottom)
            }
            .onAppear {
                guard let last = display.last?.id else { return }
                DispatchQueue.main.async { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }

    /// No lines yet, or none coming: with the live transcript off (the
    /// person's choice, and always on a Mac with 8 GB — `LowMemoryMac`)
    /// the page says when the text arrives instead of «Listening…».
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(emptyStateTitle)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(Summarizer.shared.providerIsEffectivelyLocal
                 ? String(localized: "Audio and transcription stay on your Mac. Nothing is sent to any server.")
                 : String(localized: "Audio and transcription stay on your Mac. Summaries use \(Summarizer.shared.providerKind.shortName) over HTTPS."))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyStateTitle: String {
        if liveTranscriptOff {
            return String(localized: "The transcript appears after the meeting.")
        }
        switch status {
        case .preparing: return String(localized: "Preparing…")
        case .recording, .paused: return String(localized: "Listening…")
        default: return String(localized: "Saving…")
        }
    }

    // MARK: Catch-up

    @ViewBuilder
    private func catchUpButton(hasSegments: Bool) -> some View {
        if isMeeting,
           status == .recording || status == .paused {
            Button {
                guard !catchUpRunning else { return }
                catchUpRunning = true
                Task {
                    catchUpResult = await catchUp()
                    catchUpRunning = false
                }
            } label: {
                if catchUpRunning {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                } else {
                    Label("What did I miss?", systemImage: "arrow.counterclockwise")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                }
            }
            .buttonStyle(.borderless)
            .disabled(catchUpRunning || !hasSegments)
            .help("Recap the last few minutes — shown here only, never saved to the recording")
        }
    }

    @ViewBuilder
    private var catchUpCard: some View {
        if let outcome = catchUpResult {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.counterclockwise")
                    .foregroundStyle(Color.daisyAccent)
                    .font(.caption)
                Group {
                    switch outcome {
                    case .recap(let text):
                        Text(text).textSelection(.enabled)
                    case .tooQuiet:
                        Text("Not much was said in the last few minutes.").foregroundStyle(.secondary)
                    case .unavailable:
                        Text("Couldn’t reach the summary provider just now.").foregroundStyle(.secondary)
                    case .wouldLeaveThisMac(let provider):
                        Text("A recap would send this meeting to \(provider), and it isn’t being summarized there. Turn on the summary for this meeting, or pick a local provider.")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button {
                    catchUpResult = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Dismiss recap")
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.daisyBgSidebar))
        }
    }

    // MARK: Consent

    private var consentLine: some View {
        HStack(spacing: 4) {
            Text("Always get consent when transcribing others.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                if let url = URL(string: "https://mydaisy.io/privacy") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Text("Learn more").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Open Daisy's privacy notes on mydaisy.io")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }
}

private struct LivePinnedKey: PreferenceKey {
    static let defaultValue = true
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() }
}

private struct LiveBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
