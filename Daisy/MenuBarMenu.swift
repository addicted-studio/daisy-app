// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MenuBarMenu.swift
//  Daisy
//
//  The menu under Daisy's icon (Egor, 30.11.2026: the menu-bar window
//  goes, step 2 of the plan). What the window alone could do gets a place
//  here: Record and Stop, the upcoming meetings with «Record», the
//  recording language, and the states nobody saw without the window: the
//  speech model loading, the other side of the call not being heard, a
//  recording that failed.
//
//  Since 01.01.2027 this menu is what a click on the icon opens for
//  everyone: the window and the «Compact menu bar» setting are gone.
//

import EventKit
import SwiftUI

/// The decisions behind the menu, kept free of views so the tests can
/// read them.
enum MenuBarMenu {
    /// What the first item does. The same as the record hotkey, so the
    /// hotkey is shown next to it.
    enum Primary: Equatable {
        case record, pause, resume
        /// Nothing to press: the item names what Daisy is doing.
        case preparing, saving
    }

    static func primary(status: RecordingSession.Status) -> Primary {
        switch status {
        case .idle, .finished, .failed, .summarizing: return .record
        case .preparing: return .preparing
        case .recording: return .pause
        case .paused: return .resume
        case .stopping: return .saving
        }
    }

    /// Whether a new recording can start: also the condition for the
    /// meetings and the language to be offered.
    static func canStart(status: RecordingSession.Status) -> Bool {
        switch status {
        case .idle, .finished, .failed: return true
        case .preparing, .recording, .paused, .stopping, .summarizing: return false
        }
    }

    static func canStop(status: RecordingSession.Status) -> Bool {
        status == .recording || status == .paused
    }

    /// A line at the top of the menu.
    enum Notice: Equatable {
        case checkingModels
        case downloadingModel(percent: Int)
        case preparingModel(percent: Int?)
        /// Screen Recording is off: only the person's voice is recorded.
        case otherSideNeedsPermission
        case otherSideLost
        case failed(String)
    }

    static func notices(
        status: RecordingSession.Status,
        model: ModelLoadActivity?,
        systemAudio: RecordingSession.SystemAudioStatus,
        isMeeting: Bool
    ) -> [Notice] {
        var lines: [Notice] = []
        switch model {
        case .checking?: lines.append(.checkingModels)
        case .downloading(let progress, _)?: lines.append(.downloadingModel(percent: percent(progress)))
        case .loading(let estimate)?: lines.append(.preparingModel(percent: estimate.map(percent)))
        case nil: break
        }
        if isMeeting, status == .recording || status == .paused {
            switch systemAudio {
            case .denied: lines.append(.otherSideNeedsPermission)
            case .failed: lines.append(.otherSideLost)
            case .disabled, .pending, .capturing: break
            }
        }
        if case .failed(let message) = status, !message.isEmpty {
            lines.append(.failed(message))
        }
        return lines
    }

    private static func percent(_ fraction: Double) -> Int {
        Int((min(max(fraction, 0), 1) * 100).rounded())
    }

    /// The meetings offered for recording: running now or starting within
    /// `window`, soonest first, no more than `limit`.
    static func meetings<Meeting>(
        _ events: [Meeting],
        start: (Meeting) -> Date,
        end: (Meeting) -> Date,
        now: Date,
        window: TimeInterval,
        limit: Int = 3
    ) -> [Meeting] {
        let cutoff = now.addingTimeInterval(window)
        return Array(
            events
                .filter { start($0) <= cutoff && end($0) >= now }
                .sorted { start($0) < start($1) }
                .prefix(limit)
        )
    }

    /// «14:30», or «14:30 · now» once it has started.
    static func timeLabel(start: Date, now: Date) -> String {
        let time = start.formatted(date: .omitted, time: .shortened)
        return start <= now ? String(localized: "\(time) · now") : time
    }
}

// MARK: - Items

struct MenuBarMenuItems: View {
    @Bindable var session: RecordingSession
    @Bindable var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        notices
        primaryItem
        if MenuBarMenu.canStop(status: session.status) {
            Button {
                Task { await session.stop() }
            } label: { Label("Stop & save", systemImage: "stop.fill") }
        }
        // The running recording's page in the Library: the live
        // transcript this menu has no room for.
        if let liveID = session.libraryLiveID {
            Button {
                AppNavigation.shared.openInLibrary(liveID)
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            } label: { Label("Open recording", systemImage: "waveform") }
        }

        if MenuBarMenu.canStart(status: session.status) {
            let meetings = upcoming
            if !meetings.isEmpty {
                Divider()
                ForEach(meetings) { meeting in
                    Button {
                        Task { await session.startFromMeeting(meeting, userInitiated: true) }
                    } label: {
                        Text("Record “\(meeting.title)”")
                        Text(MenuBarMenu.timeLabel(start: meeting.startDate, now: Date()))
                    }
                }
            }
        }

        Divider()

        Picker(selection: languageBinding) {
            ForEach(Transcriber.availableLocales, id: \.id) { item in
                Text(item.label).tag(item.id)
            }
        } label: { Label("Recording language", systemImage: "globe") }
            .pickerStyle(.menu)
            .disabled(!MenuBarMenu.canStart(status: session.status))
    }

    @ViewBuilder
    private var notices: some View {
        let lines = MenuBarMenu.notices(
            status: session.status,
            model: ModelLoadActivity.current(settings: settings),
            systemAudio: session.systemAudioStatus,
            isMeeting: session.currentMode == .meeting
        )
        if !lines.isEmpty {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(text(for: line))
            }
            Divider()
        }
    }

    private func text(for notice: MenuBarMenu.Notice) -> String {
        switch notice {
        case .checkingModels: return String(localized: "Checking models…")
        case .downloadingModel(let percent): return String(localized: "Downloading model… \(percent)%")
        case .preparingModel(let percent?): return String(localized: "Preparing model… about \(percent)%")
        case .preparingModel(nil): return String(localized: "Preparing…")
        case .otherSideNeedsPermission: return String(localized: "Can’t hear the other side, turn on Screen Recording")
        case .otherSideLost: return String(localized: "Can’t hear the other side, recording only your voice")
        case .failed(let message): return message
        }
    }

    /// Record, Pause or Resume: what the record hotkey does now, with the
    /// hotkey under it.
    @ViewBuilder
    private var primaryItem: some View {
        switch MenuBarMenu.primary(status: session.status) {
        case .record:
            pressable("Record", icon: "record.circle") { await session.start() }
        case .pause:
            pressable("Pause", icon: "pause.fill") { await session.pause() }
        case .resume:
            pressable("Resume", icon: "play.fill") { await session.resume() }
        case .preparing:
            Text("Preparing…")
        case .saving:
            Text("Saving…")
        }
    }

    private func pressable(_ title: LocalizedStringKey, icon: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: icon)
            if let hotkey = hotkeyLabel {
                Text(hotkey)
            }
        }
    }

    private var hotkeyLabel: String? {
        let choice = settings.recordHotkey
        return choice.keyCode == nil ? nil : choice.label
    }

    private var upcoming: [DaisyMeeting] {
        guard CalendarService.shared.authorizationStatus == .fullAccess else { return [] }
        return MenuBarMenu.meetings(
            CalendarService.shared.upcomingEvents,
            start: \.startDate,
            end: \.endDate,
            now: Date(),
            window: CalendarService.upcomingWindowSec
        )
    }

    /// The language the next meeting is recorded in: the same value as
    /// Settings → Transcription, which `start()` reads.
    private var languageBinding: Binding<String> {
        Binding(
            get: { settings.defaultTranscriptionLocale.isEmpty ? "auto" : settings.defaultTranscriptionLocale },
            set: { newValue in
                guard MenuBarMenu.canStart(status: session.status) else { return }
                if settings.defaultTranscriptionLocale != newValue {
                    settings.defaultTranscriptionLocale = newValue
                }
                if session.currentMode == .meeting, session.localeIdentifier != newValue {
                    session.localeIdentifier = newValue
                }
            }
        )
    }
}
