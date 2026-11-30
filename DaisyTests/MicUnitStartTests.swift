// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MicUnitStartTests.swift
//  DaisyTests
//
//  29.11 (user log): `AudioOutputUnitStart` on the built-in microphone
//  returned 42.6 s after it was called while AirPods went into call mode,
//  and it was called on the main thread — the app stood still, the widget
//  said nothing, a calendar timer fired 22 s late. The start runs on a
//  thread of its own now and is awaited. No audio device is touched here:
//  the start is a closure that waits.
//

import AudioToolbox
import Foundation
import os
import Testing
@testable import Daisy

/// Opened once from any thread; awaited without polling. The held start
/// opens it the moment it runs, and the test goes on from there — no
/// sleep loop that a loaded main actor can stretch.
private nonisolated final class Latch: Sendable {
    private let state = OSAllocatedUnfairLock<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>(
        initialState: (false, []))

    func open() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.open = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let openAlready = state.withLock { state -> Bool in
                if state.open { return true }
                state.waiters.append(continuation)
                return false
            }
            if openAlready { continuation.resume() }
        }
    }
}

/// A start the system holds until the test releases it. It waits on a
/// semaphore, not a spin with a deadline: a full suite in parallel took
/// 42 s for these tests (30.11), past the 30 s the spin gave the release,
/// so a correct gate returned «-1» and the test failed. The guard below is
/// only for a release that never comes — a hang, reported as one.
private nonisolated enum HeldStart {
    /// The status a held start returns when nobody released it.
    static let neverReleased: OSStatus = -999_999
    static let hangGuard: DispatchTimeInterval = .seconds(600)

    static func body(started: Latch, release: DispatchSemaphore) -> @Sendable () -> OSStatus {
        {
            started.open()
            return release.wait(timeout: .now() + hangGuard) == .success ? noErr : neverReleased
        }
    }
}

/// A start that is never released fails here within two minutes, not
/// after `HeldStart.hangGuard`.
@Suite(.timeLimit(.minutes(2)))
struct MicUnitStartTests {

    @MainActor
    @Test func theStartRunsOffTheMainThread() async {
        let status = await MicUnitStart.run { Thread.isMainThread ? -1 : noErr }
        #expect(status == noErr)
    }

    @MainActor
    @Test func theMainActorKeepsRunningWhileTheStartIsHeld() async {
        // The start holds until main-actor work runs, with no timing to
        // guess under load: if the start blocked the main actor, the release
        // could never come and the start reports a hang.
        let started = Latch()
        let release = DispatchSemaphore(value: 0)
        let start = Task { @MainActor in
            await MicUnitStart.run(HeldStart.body(started: started, release: release))
        }
        await started.wait()
        release.signal()                // main-actor work during the start
        let status = await start.value
        #expect(status != HeldStart.neverReleased, "the held start was never released")
        #expect(status == noErr)
    }

    @Test func theStatusComesBack() async {
        #expect(await MicUnitStart.run { -10_851 } == -10_851)
    }

    // MARK: - What is asked of the recorder while the start is held

    /// A start the system holds until `release` is signalled, through
    /// `gate`; `started` opens once it is held.
    @MainActor
    private func heldStart(_ gate: MicStartGate, started: Latch, release: DispatchSemaphore) -> Task<MicStartGate.Outcome, Error> {
        Task { @MainActor in
            try await gate.run {
                await MicUnitStart.run(HeldStart.body(started: started, release: release))
            }
        }
    }

    @MainActor
    @Test func aStopWhileTheStartIsHeldCancelsIt() async throws {
        // 29.11: a stop during the 42 s used to be a no-op, and the unit
        // started afterwards for nobody.
        let gate = MicStartGate()
        let started = Latch()
        let release = DispatchSemaphore(value: 0)
        let start = heldStart(gate, started: started, release: release)
        await started.wait()
        #expect(gate.isStarting)
        #expect(gate.cancel())
        release.signal()
        #expect(try await start.value == .cancelled(noErr))
        #expect(!gate.isStarting)
        // Nothing carries over to the next start.
        #expect(try await gate.run { noErr } == .started(noErr, routeChange: nil))
    }

    @MainActor
    @Test func aSecondStartWhileOneIsHeldThrows() async throws {
        let gate = MicStartGate()
        let started = Latch()
        let release = DispatchSemaphore(value: 0)
        let start = heldStart(gate, started: started, release: release)
        await started.wait()
        await #expect(throws: MicStartGate.InFlight.self) {
            _ = try await gate.run { noErr }
        }
        release.signal()
        #expect(try await start.value == .started(noErr, routeChange: nil))
    }

    @MainActor
    @Test func aRouteChangeWhileTheStartIsHeldIsKeptForAfter() async throws {
        // 29.11: the AirPods going into call mode is exactly the moment
        // the start is held; the change used to be dropped as «stopped».
        let gate = MicStartGate()
        let started = Latch()
        let release = DispatchSemaphore(value: 0)
        let start = heldStart(gate, started: started, release: release)
        await started.wait()
        #expect(gate.noteRouteChange("default-input"))
        #expect(gate.noteRouteChange("device-format"))
        release.signal()
        #expect(try await start.value == .started(noErr, routeChange: "default-input"))
    }

    @MainActor
    @Test func anIdleGateKeepsNothing() async throws {
        let gate = MicStartGate()
        #expect(!gate.cancel())
        #expect(!gate.noteRouteChange("default-input"))
        #expect(try await gate.run { noErr } == .started(noErr, routeChange: nil))
    }

    // MARK: - What the recording does when the start returns

    @MainActor
    @Test func aDictationLetGoDuringTheStartIsDropped() {
        // Released → the start was cancelled by the key-up.
        #expect(RecordingSession.afterMicrophoneStart(cancelled: true, isDictation: true,
                                                      pasteDictationReleased: true) == .abandonDictation)
        // Released just as the start returned, before anything cancelled it.
        #expect(RecordingSession.afterMicrophoneStart(cancelled: false, isDictation: true,
                                                      pasteDictationReleased: true) == .abandonDictation)
        #expect(RecordingSession.afterMicrophoneStart(cancelled: false, isDictation: true,
                                                      pasteDictationReleased: false) == .proceed)
    }

    @MainActor
    @Test func aMeetingStoppedDuringTheStartIsDropped() {
        #expect(RecordingSession.afterMicrophoneStart(cancelled: true, isDictation: false,
                                                      pasteDictationReleased: false) == .abandonRecording)
        #expect(RecordingSession.afterMicrophoneStart(cancelled: false, isDictation: false,
                                                      pasteDictationReleased: false) == .proceed)
    }
}
