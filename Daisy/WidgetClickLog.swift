// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WidgetClickLog.swift
//  Daisy
//
//  A trail of what the floating widget did with a click (2026-12-28).
//  For a few hours the widget answered neither button, and the log had
//  nothing to say about it: clicks on the widget were never written
//  down. Now each press, what the left click led to, and whether the
//  right click's menu opened and closed are in the log.
//
//  Only the fact of a click and the session's state go in — never a
//  word of a recording, a dictation or a failure message.
//

import AppKit
import os

@MainActor
final class WidgetClickLog {
    static let shared = WidgetClickLog()

    /// What a left click on the widget leads to in a given state.
    enum LeftClick: Equatable {
        case start, pause, resume
        /// The widget is busy and the click is dropped on purpose.
        case ignored
    }

    static func leftClick(in status: RecordingSession.Status) -> LeftClick {
        switch status {
        case .recording: .pause
        case .paused: .resume
        case .preparing, .stopping, .summarizing: .ignored
        case .idle, .finished, .failed: .start
        }
    }

    /// The state's name alone: `.failed` carries a message that stays
    /// out of the log.
    static func name(of status: RecordingSession.Status) -> String {
        switch status {
        case .idle: "idle"
        case .preparing: "preparing"
        case .recording: "recording"
        case .paused: "paused"
        case .stopping: "stopping"
        case .summarizing: "summarizing"
        case .finished: "finished"
        case .failed: "failed"
        }
    }

    /// A menu that starts tracking this soon after a right click on the
    /// widget is the widget's own.
    static let menuWait: TimeInterval = 1.0

    static func isWidgetMenu(rightClickAt: Date?, menuBeganAt: Date) -> Bool {
        guard let rightClickAt else { return false }
        let gap = menuBeganAt.timeIntervalSince(rightClickAt)
        return gap >= 0 && gap <= menuWait
    }

    private let log = Logger(subsystem: "app.essazanov.Daisy", category: "WidgetClick")
    private var rightClickAt: Date?
    private var menuOpenedAt: Date?
    private var noMenuTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// A mouse button went down on the widget's panel.
    func buttonDown(_ event: NSEvent, panelFrame: NSRect, panelVisible: Bool) {
        let frame = NSStringFromRect(panelFrame)
        switch event.type {
        case .leftMouseDown:
            log.notice("left down, panel \(frame, privacy: .public) visible=\(panelVisible, privacy: .public)")
        case .rightMouseDown:
            log.notice("right down, panel \(frame, privacy: .public) visible=\(panelVisible, privacy: .public)")
            expectMenu()
        default:
            break
        }
    }

    /// SwiftUI's tap gesture fired.
    func tapped(in status: RecordingSession.Status) {
        let state = Self.name(of: status)
        switch Self.leftClick(in: status) {
        case .ignored:
            log.notice("tap ignored: the widget is busy (\(state, privacy: .public))")
        case .start:
            log.notice("tap: start (\(state, privacy: .public))")
        case .pause:
            log.notice("tap: pause (\(state, privacy: .public))")
        case .resume:
            log.notice("tap: resume (\(state, privacy: .public))")
        }
    }

    private func expectMenu() {
        observeMenus()
        rightClickAt = Date()
        noMenuTask?.cancel()
        noMenuTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.menuWait))
            guard !Task.isCancelled, let self else { return }
            self.rightClickAt = nil
            self.log.notice("right click: no menu opened within \(Self.menuWait, privacy: .public) s")
        }
    }

    private func observeMenus() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { [weak self] note in
            let items = (note.object as? NSMenu)?.numberOfItems ?? -1
            MainActor.assumeIsolated { self?.menuBegan(items: items) }
        })
        observers.append(center.addObserver(
            forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuEnded() }
        })
    }

    private func menuBegan(items: Int) {
        let now = Date()
        guard Self.isWidgetMenu(rightClickAt: rightClickAt, menuBeganAt: now) else { return }
        noMenuTask?.cancel()
        noMenuTask = nil
        rightClickAt = nil
        menuOpenedAt = now
        log.notice("menu opened, \(items, privacy: .public) items")
    }

    private func menuEnded() {
        guard let opened = menuOpenedAt else { return }
        menuOpenedAt = nil
        let ms = Int(Date().timeIntervalSince(opened) * 1000)
        log.notice("menu closed after \(ms, privacy: .public) ms")
    }
}
