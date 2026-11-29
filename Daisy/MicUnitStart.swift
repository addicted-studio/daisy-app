// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MicUnitStart.swift
//  Daisy
//
//  The microphone's `AudioOutputUnitStart`, off the main thread.
//
//  User log 29.11 (1.0.8.55, built-in microphone, AirPods going into call
//  mode): the call returned 42.6 s after it was made, on the main thread —
//  the app stood still, the widget said nothing, a calendar timer fired
//  22 s late, and the recording's clock ran from the moment the start was
//  asked for, so both tracks began with 42.6 s of silence. The call now
//  runs on a queue of its own and is awaited; the main thread goes on, and
//  what happens meanwhile — a stop, a dictation key let go, the input
//  route moving — is answered when the call returns (`MicStartGate`).
//

import AudioToolbox
import Foundation

nonisolated enum MicUnitStart {
    /// A start slower than this is a stall, logged as one: a healthy start
    /// is tens of milliseconds.
    static let slowAfter: TimeInterval = 2

    /// Concurrent: a start the HAL holds must not hold another recorder's
    /// start behind it. A dispatch queue, not the concurrency pool — a
    /// thread blocked for 42 s there is a thread every task is short of.
    private static let queue = DispatchQueue(
        label: "app.essazanov.Daisy.MicUnitStart",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private struct Unit: @unchecked Sendable { let unit: AudioUnit }

    static func run(_ unit: AudioUnit) async -> OSStatus {
        let box = Unit(unit: unit)
        return await run { AudioOutputUnitStart(box.unit) }
    }

    /// `body` on the start queue, awaited.
    static func run(_ body: @escaping @Sendable () -> OSStatus) async -> OSStatus {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body()) }
        }
    }
}

/// The window in which a recorder's unit start is in flight, and what
/// was asked of the recorder during it. One per recorder, on the main
/// actor with it.
final class MicStartGate {
    /// What the start came to.
    enum Outcome: Equatable {
        /// The start stands. `routeChange`: the input route moved while
        /// it was held — the first trigger, to be handled now it runs.
        case started(OSStatus, routeChange: String?)
        /// Stopped while it was held: the caller undoes the start
        /// (`status` says whether the unit is running) and throws
        /// `CancellationError`.
        case cancelled(OSStatus)
    }

    /// A second start while one is in flight.
    struct InFlight: Error {}

    private(set) var isStarting = false
    private var cancelRequested = false
    private var routeChange: String?

    /// Run `start`, the unit's start, and say what it came to.
    func run(_ start: () async -> OSStatus) async throws -> Outcome {
        guard !isStarting else { throw InFlight() }
        isStarting = true
        cancelRequested = false
        routeChange = nil
        let status = await start()
        isStarting = false
        defer {
            cancelRequested = false
            routeChange = nil
        }
        return cancelRequested ? .cancelled(status) : .started(status, routeChange: routeChange)
    }

    /// A stop while the start is in flight. False: there is none.
    @discardableResult
    func cancel() -> Bool {
        guard isStarting else { return false }
        cancelRequested = true
        return true
    }

    /// The input route moved. True: a start is in flight and the change is
    /// kept for when it returns; false: nothing to keep it for.
    @discardableResult
    func noteRouteChange(_ trigger: String) -> Bool {
        guard isStarting else { return false }
        if routeChange == nil { routeChange = trigger }
        return true
    }
}
