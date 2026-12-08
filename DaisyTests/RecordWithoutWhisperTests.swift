// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
import Foundation
import Testing
@testable import Daisy

/// User report 08.12: Record after a launch or an update showed «Подготовка
/// модели» and waited for Whisper — a cold Neural Engine compile is minutes.
/// A meeting or a voice note now opens the microphone at once and Whisper
/// loads beside it; the final pass waits for the model instead.
@Suite("Recording while Whisper loads")
struct RecordWithoutWhisperTests {
    typealias Session = RecordingSession

    @Test("A meeting and a voice note don't wait for a model on its way")
    func meetingsDontWait() {
        for mode in [Session.RecordingMode.meeting, .voiceNote] {
            #expect(Session.recordsWhileWhisperLoads(mode: mode, whisper: .notLoaded))
            #expect(Session.recordsWhileWhisperLoads(mode: mode, whisper: .loading(status: "")))
            #expect(Session.recordsWhileWhisperLoads(mode: mode, whisper: .downloading(progress: 0.4)))
        }
    }

    @Test("A failed model keeps the refusal that points at the repair screen")
    func failedModelStillRefuses() {
        #expect(!Session.recordsWhileWhisperLoads(mode: .meeting, whisper: .failed("broken")))
        #expect(!Session.recordsWhileWhisperLoads(mode: .voiceNote, whisper: .failed("broken")))
    }

    @Test("A dictation still waits: its text is pasted when the key comes up")
    func dictationWaits() {
        #expect(!Session.recordsWhileWhisperLoads(mode: .dictation, whisper: .loading(status: "")))
        #expect(!Session.recordsWhileWhisperLoads(mode: .dictation, whisper: .notLoaded))
    }

    @Test("A ready model needs no special path")
    func readyIsPlain() {
        #expect(!Session.recordsWhileWhisperLoads(mode: .meeting, whisper: .ready))
    }
}

/// After memory pressure eases the models come back on their own
/// (`ModelRewarm`), but not over and over on a Mac that keeps running short.
@Suite("Model rewarm after memory pressure")
struct ModelRewarmSpacingTests {
    @Test("The first rewarm after pressure goes ahead")
    func firstGoes() {
        #expect(ModelRewarm.allowsPressureRewarm(last: nil, now: Date()))
    }

    @Test("Another within half an hour waits; after it, goes")
    func spaced() {
        let now = Date()
        #expect(!ModelRewarm.allowsPressureRewarm(last: now.addingTimeInterval(-10 * 60), now: now))
        #expect(ModelRewarm.allowsPressureRewarm(last: now.addingTimeInterval(-31 * 60), now: now))
    }
}
