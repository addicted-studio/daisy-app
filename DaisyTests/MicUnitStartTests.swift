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

private nonisolated final class Switch: Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)
    var isOn: Bool { lock.withLock { $0 } }
    func turnOn() { lock.withLock { $0 = true } }
}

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
        // could never come and the start gives up after 30 s.
        let started = Switch()
        let released = Switch()
        let start = Task { @MainActor in
            await MicUnitStart.run {
                started.turnOn()
                let deadline = Date().addingTimeInterval(30)
                while !released.isOn, Date() < deadline { usleep(1_000) }
                return released.isOn ? noErr : -1
            }
        }
        while !started.isOn { try? await Task.sleep(for: .milliseconds(5)) }
        released.turnOn()               // main-actor work during the start
        #expect(await start.value == noErr)
    }

    @Test func theStatusComesBack() async {
        #expect(await MicUnitStart.run { -10_851 } == -10_851)
    }

    // MARK: - What is asked of the recorder while the start is held

    /// A start the system holds until `released`, through `gate`.
    @MainActor
    private func heldStart(_ gate: MicStartGate, started: Switch, released: Switch) -> Task<MicStartGate.Outcome, Error> {
        Task { @MainActor in
            try await gate.run {
                await MicUnitStart.run {
                    started.turnOn()
                    let deadline = Date().addingTimeInterval(30)
                    while !released.isOn, Date() < deadline { usleep(1_000) }
                    return released.isOn ? noErr : -1
                }
            }
        }
    }

    @MainActor
    @Test func aStopWhileTheStartIsHeldCancelsIt() async throws {
        // 29.11: a stop during the 42 s used to be a no-op, and the unit
        // started afterwards for nobody.
        let gate = MicStartGate()
        let started = Switch()
        let released = Switch()
        let start = heldStart(gate, started: started, released: released)
        while !started.isOn { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(gate.isStarting)
        #expect(gate.cancel())
        released.turnOn()
        #expect(try await start.value == .cancelled(noErr))
        #expect(!gate.isStarting)
        // Nothing carries over to the next start.
        #expect(try await gate.run { noErr } == .started(noErr, routeChange: nil))
    }

    @MainActor
    @Test func aSecondStartWhileOneIsHeldThrows() async throws {
        let gate = MicStartGate()
        let started = Switch()
        let released = Switch()
        let start = heldStart(gate, started: started, released: released)
        while !started.isOn { try? await Task.sleep(for: .milliseconds(5)) }
        await #expect(throws: MicStartGate.InFlight.self) {
            _ = try await gate.run { noErr }
        }
        released.turnOn()
        #expect(try await start.value == .started(noErr, routeChange: nil))
    }

    @MainActor
    @Test func aRouteChangeWhileTheStartIsHeldIsKeptForAfter() async throws {
        // 29.11: the AirPods going into call mode is exactly the moment
        // the start is held; the change used to be dropped as «stopped».
        let gate = MicStartGate()
        let started = Switch()
        let released = Switch()
        let start = heldStart(gate, started: started, released: released)
        while !started.isOn { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(gate.noteRouteChange("default-input"))
        #expect(gate.noteRouteChange("device-format"))
        released.turnOn()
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
