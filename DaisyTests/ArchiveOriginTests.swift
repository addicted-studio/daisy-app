// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  ArchiveOriginTests.swift
//  DaisyTests
//
//  Each archive of a recording starts at its real place on one clock
//  (2026-10-09): the lead is the time from the recording's origin to the
//  track's first frame, and it is written once per recording.
//

import AVFoundation
import Foundation
import Testing
@testable import Daisy

// Serialized: the origin is one shared value, and parallel tests would
// overwrite each other's mark.
@Suite("Archive origin", .serialized)
struct ArchiveOriginTests {

    @Test func leadIsTimeAfterOrigin() {
        let origin: UInt64 = 1_000_000_000
        ArchiveOrigin.mark(now: origin)
        let later = origin &+ AVAudioTime.hostTime(forSeconds: 0.3)
        #expect(abs(ArchiveOrigin.leadSeconds(to: later) - 0.3) < 0.001)
    }

    @Test func noLeadBeforeOrigin() {
        let origin: UInt64 = 2_000_000_000
        ArchiveOrigin.mark(now: origin)
        #expect(ArchiveOrigin.leadSeconds(to: origin - 1) == 0)
        #expect(ArchiveOrigin.leadSeconds(to: origin) == 0)
    }

    @Test func leadTakenOncePerRecording() {
        let clock = ArchiveClockBox()
        clock.beginRecording()
        let origin = mach_absolute_time()
        ArchiveOrigin.mark(now: origin)
        let time = AVAudioTime(hostTime: origin &+ AVAudioTime.hostTime(forSeconds: 0.25))
        #expect(abs(clock.takeLead(to: time) - 0.25) < 0.001)
        #expect(clock.takeLead(to: time) == 0)
        clock.beginRecording()
        #expect(abs(clock.takeLead(to: time) - 0.25) < 0.001)
    }

    /// 29.11 (user log): the HAL held the microphone's start for 42.6 s.
    /// The origin was marked when the start was asked for, so both archives
    /// began with 42.6 s of silence — the person «silent» for a time in
    /// which nothing was recorded. The recording's first frame is the
    /// origin now.
    @Test func aStalledMicrophoneStartLeavesNoLeadingSilence() {
        let asked = mach_absolute_time()
        ArchiveOrigin.arm()
        let mic = ArchiveClockBox()
        mic.beginRecording()
        let micFirst = asked &+ AVAudioTime.hostTime(forSeconds: 42.6)
        #expect(mic.takeLead(to: AVAudioTime(hostTime: micFirst)) == 0)
        // The system audio starts after the microphone and pads only its
        // own start latency.
        let systemFirst = micFirst &+ AVAudioTime.hostTime(forSeconds: 0.07)
        #expect(abs(ArchiveOrigin.leadForFirstFrame(at: systemFirst) - 0.07) < 0.001)
        // The timeline counts from the first frame, not from the ask.
        let later = micFirst &+ AVAudioTime.hostTime(forSeconds: 10)
        #expect(abs((ArchiveOrigin.timelineSeconds(now: later) ?? -1) - 10) < 0.001)
    }

    @Test func armForgetsThePreviousRecordingsOrigin() {
        let old: UInt64 = 3_000_000_000
        ArchiveOrigin.mark(now: old)
        ArchiveOrigin.arm()
        #expect(ArchiveOrigin.timelineSeconds() == nil)
        let first = old &+ AVAudioTime.hostTime(forSeconds: 3_600)
        #expect(ArchiveOrigin.leadForFirstFrame(at: first) == 0)
        #expect(abs(ArchiveOrigin.leadForFirstFrame(at: first &+ AVAudioTime.hostTime(forSeconds: 0.3)) - 0.3) < 0.001)
    }

    @Test func aTrackStartingBeforeTheOriginGetsNoLead() {
        ArchiveOrigin.arm()
        let first: UInt64 = 9_000_000_000
        #expect(ArchiveOrigin.leadForFirstFrame(at: first) == 0)
        #expect(ArchiveOrigin.leadForFirstFrame(at: first - 1_000) == 0)
    }

    /// 29.11: a tap rebuilt 15 minutes in started 3 s late, and nothing
    /// filled the time, so every later second of the system track sat 3 s
    /// early against the microphone. The new engine's first frame pads it.
    @Test func aRebuildsGapIsPaddedWithinBounds() {
        let last: UInt64 = 7_000_000_000
        func after(_ seconds: Double) -> UInt64 { last &+ AVAudioTime.hostTime(forSeconds: seconds) }
        #expect(abs(ArchiveOrigin.gapAfterRebuild(lastFrameEnd: last, firstFrame: after(3.2)) - 3.2) < 0.001)
        // A buffer's jitter is not a gap.
        #expect(ArchiveOrigin.gapAfterRebuild(lastFrameEnd: last, firstFrame: after(0.1)) == 0)
        // An outage longer than the microphone's bound is left as a cut.
        #expect(ArchiveOrigin.gapAfterRebuild(lastFrameEnd: last, firstFrame: after(700)) == 0)
        // Nothing written yet, or a frame from before: nothing to fill.
        #expect(ArchiveOrigin.gapAfterRebuild(lastFrameEnd: 0, firstFrame: after(3)) == 0)
        #expect(ArchiveOrigin.gapAfterRebuild(lastFrameEnd: last, firstFrame: last - 10) == 0)
    }

    @Test func theDisplayReturnFillsAnOutageOfAnyLength() {
        let last: UInt64 = 7_000_000_000
        let later = last &+ AVAudioTime.hostTime(forSeconds: 900)
        #expect(ArchiveOrigin.gapAfterRebuild(lastFrameEnd: last, firstFrame: later) == 0)
        #expect(abs(ArchiveOrigin.gapAfterRebuild(lastFrameEnd: last, firstFrame: later, limit: .infinity) - 900) < 0.001)
    }

    // MARK: - The system archive across rebuilds, pauses and resumes

    private static let rate = 48_000.0
    private static let frames: AVAudioFrameCount = 480

    private func buffer() throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.rate,
                                                channels: 1, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.frames))
        buffer.frameLength = Self.frames
        let samples = try #require(buffer.floatChannelData)[0]
        for i in 0..<Int(Self.frames) { samples[i] = 0.1 * sin(Float(i) * 0.1) }
        return buffer
    }

    private func host(_ base: UInt64, _ seconds: Double) -> UInt64 {
        base &+ AVAudioTime.hostTime(forSeconds: seconds)
    }

    private func archiveURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("archive-gap-\(UUID().uuidString).caf")
    }

    private static let bufferSeconds = Double(frames) / rate

    @MainActor
    @Test func aRebuildsGapIsFilledOnceAtTheNewEnginesFirstFrame() throws {
        let url = archiveURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let t0 = mach_absolute_time()
        let written = SystemAudioCapture().archiveForTesting(steps: [
            .buffer(try buffer(), hostTime: t0),
            .rebuild(gapLimit: ArchiveClockBox.maximumGap),
            .buffer(try buffer(), hostTime: host(t0, Self.bufferSeconds + 3)),
            .buffer(try buffer(), hostTime: host(t0, 2 * Self.bufferSeconds + 3)),
        ], into: url)
        let expected = 3 * Double(Self.frames) + 3 * Self.rate
        #expect(abs(Double(written) - expected) <= 2)
    }

    @MainActor
    @Test func anOutageLongerThanTheLimitIsLeftAsACut() throws {
        let url = archiveURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let t0 = mach_absolute_time()
        let written = SystemAudioCapture().archiveForTesting(steps: [
            .buffer(try buffer(), hostTime: t0),
            .rebuild(gapLimit: ArchiveClockBox.maximumGap),
            .buffer(try buffer(), hostTime: host(t0, Self.bufferSeconds + 700)),
        ], into: url)
        #expect(written == 2 * UInt64(Self.frames))
    }

    @MainActor
    @Test func aPauseDuringARebuildOwesNoGap() throws {
        // The rebuild's fill would count the whole pause in.
        let url = archiveURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let t0 = mach_absolute_time()
        let written = SystemAudioCapture().archiveForTesting(steps: [
            .buffer(try buffer(), hostTime: t0),
            .rebuild(gapLimit: ArchiveClockBox.maximumGap),
            .pause,
            .buffer(try buffer(), hostTime: host(t0, Self.bufferSeconds + 20)),
        ], into: url)
        #expect(written == 2 * UInt64(Self.frames))
    }

    @MainActor
    @Test func aResumeAfterARebuildPadsOnlyThePauseMarks() throws {
        let url = archiveURL()
        defer {
            try? FileManager.default.removeItem(at: url)
            ArchiveOrigin.arm()
        }
        let t0 = mach_absolute_time()
        ArchiveOrigin.mark(now: t0)
        let lastEnd = host(t0, Self.bufferSeconds)
        // Paused 1 s after the last frame, resumed 10 s later, first frame
        // 1 s after that: the resume pad is 2 s, the rebuild's gap 12.
        ArchiveOrigin.markPause(now: host(lastEnd, 1))
        ArchiveOrigin.markResume(now: host(lastEnd, 11))
        let written = SystemAudioCapture().archiveForTesting(steps: [
            .buffer(try buffer(), hostTime: t0),
            .rebuild(gapLimit: ArchiveClockBox.maximumGap),
            .resume,
            .buffer(try buffer(), hostTime: host(lastEnd, 12)),
        ], into: url)
        let expected = 2 * Double(Self.frames) + 2 * Self.rate
        #expect(abs(Double(written) - expected) <= 2)
    }

    /// 10.12: a resume whose tap waited for sound — a minute here — places
    /// its first frame on the recording's timeline, not 5 s after the
    /// resume (the pad's cap for a stop/start latency).
    @MainActor
    @Test func aResumeThatWaitedForSoundPadsTheWholeWait() throws {
        let url = archiveURL()
        defer {
            try? FileManager.default.removeItem(at: url)
            ArchiveOrigin.arm()
        }
        let t0 = mach_absolute_time()
        ArchiveOrigin.mark(now: t0)
        let lastEnd = host(t0, Self.bufferSeconds)
        // Paused right after the last frame, resumed 10 s later, sound 60 s
        // after the resume: 60 s of silence before the next frame.
        ArchiveOrigin.markPause(now: lastEnd)
        ArchiveOrigin.markResume(now: host(lastEnd, 10))
        let written = SystemAudioCapture().archiveForTesting(steps: [
            .buffer(try buffer(), hostTime: t0),
            .resumeWaitingForSound,
            .buffer(try buffer(), hostTime: host(lastEnd, 70)),
        ], into: url)
        let expected = 2 * Double(Self.frames) + 60 * Self.rate
        #expect(abs(Double(written) - expected) <= 2)
    }

    @MainActor
    @Test func anOrdinaryResumeStillCapsItsPad() throws {
        let url = archiveURL()
        defer {
            try? FileManager.default.removeItem(at: url)
            ArchiveOrigin.arm()
        }
        let t0 = mach_absolute_time()
        ArchiveOrigin.mark(now: t0)
        let lastEnd = host(t0, Self.bufferSeconds)
        ArchiveOrigin.markPause(now: lastEnd)
        ArchiveOrigin.markResume(now: host(lastEnd, 10))
        let written = SystemAudioCapture().archiveForTesting(steps: [
            .buffer(try buffer(), hostTime: t0),
            .resume,
            .buffer(try buffer(), hostTime: host(lastEnd, 70)),
        ], into: url)
        let expected = 2 * Double(Self.frames) + 5 * Self.rate
        #expect(abs(Double(written) - expected) <= 2)
    }

    @Test func resumePadEqualisesThePauseCut() {
        let base: UInt64 = 5_000_000_000
        func host(_ seconds: Double) -> UInt64 { base &+ AVAudioTime.hostTime(forSeconds: seconds) }
        ArchiveOrigin.mark(now: base)
        // Track stopped 0.08 s before the shared pause moment, and its
        // first frame after resume came 0.03 s after the resume moment.
        ArchiveOrigin.markPause(now: host(10))
        ArchiveOrigin.markResume(now: host(20))
        let pad = ArchiveOrigin.resumePad(lastFrameEnd: host(9.92), firstFrame: host(20.03))
        #expect(abs(pad - 0.11) < 0.001)
        // Nothing written before the pause: no "before" part.
        #expect(abs(ArchiveOrigin.resumePad(lastFrameEnd: 0, firstFrame: host(20.03)) - 0.03) < 0.001)
        // A new recording clears the marks.
        ArchiveOrigin.mark(now: host(30))
        #expect(ArchiveOrigin.resumePad(lastFrameEnd: host(29), firstFrame: host(31)) == 0)
    }

    /// The archives' timeline (31.10, dictation during a recording): time
    /// since the origin less each stretch between the shared pause and
    /// resume moments — where the pads put a frame in every track.
    @Test func timelineLeavesOutThePausedStretches() {
        let base: UInt64 = 7_000_000_000
        func host(_ seconds: Double) -> UInt64 { base &+ AVAudioTime.hostTime(forSeconds: seconds) }
        func timeline(_ seconds: Double) -> Double { ArchiveOrigin.timelineSeconds(now: host(seconds)) ?? -1 }
        ArchiveOrigin.mark(now: base)
        #expect(abs(timeline(12.5) - 12.5) < 0.001)
        // Paused at 20: frozen there however long the pause lasts.
        ArchiveOrigin.markPause(now: host(20))
        #expect(abs(timeline(45) - 20) < 0.001)
        // Resumed at 50: the 30 s between the marks are not on it.
        ArchiveOrigin.markResume(now: host(50))
        #expect(abs(timeline(55) - 25) < 0.001)
        // A resume whose track failed to restart, marked again at 51: the
        // archives leave out 20…51 (the pads read the latest mark), and
        // so does the timeline.
        ArchiveOrigin.markResume(now: host(51))
        #expect(abs(timeline(55) - 24) < 0.001)
        // A second pause adds up.
        ArchiveOrigin.markPause(now: host(60))
        ArchiveOrigin.markResume(now: host(70))
        #expect(abs(timeline(80) - 39) < 0.001)
        // A new recording starts the timeline over.
        ArchiveOrigin.mark(now: host(100))
        #expect(abs(timeline(103) - 3) < 0.001)
        #expect(timeline(99) == 0)
    }
}
