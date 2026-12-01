// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DecodeSlotTests.swift
//  DaisyTests
//
//  A dictation behind a meeting's final pass decodes between the pass's
//  spans, not after the whole pass.
//

import Foundation
import Testing
@testable import Daisy

@MainActor
@Suite("Decoder line: dictation goes first")
struct DecodeSlotTests {
    @Test func aDictationGetsInBetweenTheSpansOfALongPass() async {
        let slot = DecodeSlot()
        var log: [String] = []

        _ = await slot.acquire()                  // the meeting's final pass
        let other = Task { @MainActor in           // a live window, ordinary line
            if await slot.acquire() { log.append("live"); slot.release() }
        }
        let dictation = Task { @MainActor in
            if await slot.acquire(priority: true) { log.append("dictation"); slot.release() }
        }
        while !slot.hasPriorityWaiter { await Task.yield() }

        log.append("span 1")
        await slot.yieldToPriority()
        log.append("span 2")
        slot.release()
        await dictation.value
        await other.value

        #expect(log == ["span 1", "dictation", "span 2", "live"])
        #expect(!slot.isBusy)
    }

    @Test func yieldingWithNobodyWaitingIsFree() async {
        let slot = DecodeSlot()
        _ = await slot.acquire()
        await slot.yieldToPriority()
        #expect(slot.isBusy)
        slot.release()
        #expect(!slot.isBusy)
    }

    /// 01.12: a pass steps aside for a whole dictation — its live windows
    /// (ordinary line) and its final decode (priority) both run while the
    /// pass waits outside, and the pass then goes on before anyone queued
    /// behind it, not from the start.
    @Test func aPassStepsAsideForAWholeDictationAndKeepsItsPlace() async {
        let slot = DecodeSlot()
        var log: [String] = []
        var dictating = true

        _ = await slot.acquire()                  // the stored-audio pass
        log.append("span 1")
        let window = Task { @MainActor in         // the dictation's live window
            if await slot.acquire() { log.append("window"); slot.release() }
        }
        while slot.waitingCount == 0 { await Task.yield() }
        let pass = Task { @MainActor in
            await slot.stepAside(while: { dictating }, poll: .milliseconds(5))
            log.append("span 2")
            slot.release()
        }
        await window.value
        let final = Task { @MainActor in
            if await slot.acquire(priority: true) { log.append("dictation final"); slot.release() }
        }
        await final.value
        #expect(!slot.isBusy)                     // the pass is still outside
        dictating = false
        await pass.value

        #expect(log == ["span 1", "window", "dictation final", "span 2"])
        #expect(!slot.isBusy)
    }

    /// The pass comes back before a job that queued while it waited.
    @Test func aPassThatSteppedAsideGoesBeforeWhoeverQueuedMeanwhile() async {
        let slot = DecodeSlot()
        var log: [String] = []
        var dictating = true

        _ = await slot.acquire()                  // the stored-audio pass
        let pass = Task { @MainActor in
            await slot.stepAside(while: { dictating }, poll: .milliseconds(5))
            log.append("pass")
            slot.release()
        }
        while slot.isBusy { await Task.yield() }  // it has let go
        _ = await slot.acquire(priority: true)    // the dictation's final decode
        let job = Task { @MainActor in            // another background job
            if await slot.acquire() { log.append("job"); slot.release() }
        }
        while slot.waitingCount < 1 { await Task.yield() }
        dictating = false                         // pasted
        while slot.waitingCount < 2 { await Task.yield() }
        slot.release()
        await pass.value
        await job.value

        #expect(log == ["pass", "job"])
        #expect(!slot.isBusy)
    }

    @Test func steppingAsideReturnsHoldingTheSlotEvenWhenCancelled() async {
        let slot = DecodeSlot()
        _ = await slot.acquire()
        let pass = Task { @MainActor in
            await slot.stepAside(while: { true }, poll: .milliseconds(5))
            return slot.isBusy
        }
        try? await Task.sleep(for: .milliseconds(20))
        pass.cancel()
        #expect(await pass.value)
        slot.release()
        #expect(!slot.isBusy)
    }

    @Test func steppingAsideWithNoDictationIsFree() async {
        let slot = DecodeSlot()
        _ = await slot.acquire()
        await slot.stepAside(while: { false })
        #expect(slot.isBusy)
        slot.release()
    }

    @Test func aCancelledWaiterLeavesTheLineAtOnce() async {
        // Stopping a dictation cancels its live window and waits for it;
        // behind a meeting's pass that wait used to last the whole pass.
        let slot = DecodeSlot()
        _ = await slot.acquire()                  // the meeting's pass, still going
        let window = Task { @MainActor in await slot.acquire() }
        while slot.waitingCount == 0 { await Task.yield() }
        window.cancel()
        #expect(await window.value == false)
        #expect(slot.waitingCount == 0)
        #expect(slot.isBusy)                      // the pass still holds it
        slot.release()
        #expect(!slot.isBusy)
    }
}
