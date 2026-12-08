// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  ModelRewarm.swift
//  Daisy
//
//  Puts the speech models back in memory, quietly, after the two moments
//  that take them out or leave them cold: the Mac waking up, and memory
//  pressure easing after `MemoryPressureWatch` released them. Until now
//  they came back only on the next Record press or dictation, which then
//  showed «Подготовка модели» (user report 08.12). VoiceInk does the same
//  on wake.
//
//  This only decides WHEN. What is loaded, and the never-a-download rule,
//  live in `RecordingSession.rewarmModels`.
//

import AppKit
import Foundation

@MainActor
enum ModelRewarm {
    nonisolated enum Reason: String, Sendable {
        case wake
        case memoryPressureEased
    }

    /// Long enough for Wi-Fi, audio devices and the rest of the system to
    /// settle after a wake before a Core ML load competes with them.
    static let wakeDelay: Duration = .seconds(10)
    /// Pressure that just eased can come straight back; wait a minute.
    static let afterPressureDelay: Duration = .seconds(60)
    /// At most one rewarm after pressure per this many seconds, so a Mac
    /// that keeps running short doesn't load, release and load again.
    nonisolated static let pressureRewarmSpacing: TimeInterval = 30 * 60

    private static var action: (@MainActor (Reason) -> Void)?
    private static var wakeObserver: NSObjectProtocol?
    private static var pending: Task<Void, Never>?
    private static var lastPressureRewarm: Date?

    /// Called once by the main session. A second call only swaps the action.
    static func install(_ action: @escaping @MainActor (Reason) -> Void) {
        self.action = action
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { schedule(.wake) }
        }
    }

    /// `MemoryPressureWatch` saw pressure go back to normal after it had
    /// released the models.
    static func memoryPressureEased(now: Date = Date()) {
        guard allowsPressureRewarm(last: lastPressureRewarm, now: now) else { return }
        lastPressureRewarm = now
        schedule(.memoryPressureEased)
    }

    nonisolated static func allowsPressureRewarm(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= pressureRewarmSpacing
    }

    private static func schedule(_ reason: Reason) {
        pending?.cancel()
        let delay = reason == .wake ? wakeDelay : afterPressureDelay
        pending = Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            action?(reason)
        }
    }
}
