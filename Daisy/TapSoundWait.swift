// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  TapSoundWait.swift
//  Daisy
//
//  A process tap built while nothing plays (10.12).
//
//  User report 10.12 (macOS 15.3.1, built-in speakers): Zoom hung at «join
//  with computer audio» while Daisy recorded the meeting; paused, Daisy let
//  Zoom join, and resuming after that worked. The log: the global tap's
//  private aggregate, hosted on the built-in speakers, did not cycle once
//  for minutes while nothing played (every log shows the tap starting to
//  cycle only when some app makes a sound), and Daisy rebuilt it every 3 s
//  as a stalled tap — exactly while Zoom was bringing its audio up on the
//  same speakers.
//
//  So on a recording's process-tap backend the tap is not built until
//  something plays through the default output
//  (`kAudioDevicePropertyDeviceIsRunningSomewhere`), and then only after a
//  short settle, so the app that started playing — Zoom joining audio —
//  finishes its own setup first. A tap built a little late loses nothing:
//  until then there was nothing to record, and the archive pads the wait
//  from the recording's timeline.
//

import Foundation

nonisolated enum TapSoundWait {
    /// How long the output has to keep running before the tap is built.
    static let settle: TimeInterval = 2
    /// The fallback poll beside the property listener.
    static let pollInterval: TimeInterval = 2

    /// Whether a capture starting now waits for sound instead of building
    /// its tap. Only a recording's process tap: ScreenCaptureKit is
    /// unchanged, and the Settings meter is there to show the level now.
    /// Something already playing: the tap is built at once, as before.
    /// (The tap is the backend only after its System Audio Recording
    /// permission was asked on Daisy's own sheet — `usesProcessTapBackend`
    /// — so waiting never moves the system dialog into a call.)
    static func defersBuild(processTap: Bool, settingsMeter: Bool, outputRunning: Bool) -> Bool {
        processTap && !settingsMeter && !outputRunning
    }

    enum Step: Equatable {
        /// Nothing playing: keep waiting.
        case keepWaiting
        /// Sound has just started: build after `settle`.
        case settle
        /// A settle is already counting down: nothing to do.
        case alreadySettling
    }

    /// What a listener fire or a poll does while waiting.
    static func step(outputRunning: Bool, settling: Bool) -> Step {
        guard outputRunning else { return .keepWaiting }
        return settling ? .alreadySettling : .settle
    }

    /// At the end of the settle: build while the output still runs; a blip
    /// (a notification sound) that ended in the meantime goes back to
    /// waiting.
    static func buildsAfterSettle(outputRunning: Bool) -> Bool {
        outputRunning
    }

    /// Silence the archive writes in front of the first frame after a wait
    /// for sound: up to where that frame sits on the recording's timeline
    /// (`ArchiveOrigin.timelineSeconds`). The resume pad's 5 s cap is for a
    /// stop/start latency; a wait for sound can be minutes, and it is time
    /// that really passed.
    static func padAfterWaiting(timelineAtFirstFrame: TimeInterval, archivedSeconds: TimeInterval) -> TimeInterval {
        max(0, timelineAtFirstFrame - archivedSeconds)
    }
}
