// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  TapHolesTests.swift
//  DaisyTests
//
//  29.11 (user log, 1.0.8.55, AirPods Pro in a call): the process tap
//  handed over every buffer on time with the other side in pieces — holes
//  of exact zeros inside the buffers, in a 160 ms cycle — for the last hour
//  of a meeting. The buffers are sorted by what they hold and the holed
//  share of those with sound is watched; two bad windows rebuild the tap
//  fresh, first on the default output, then on the preferred host, then
//  it is left alone. No audio device is touched: the watch is fed counts
//  and a clock.
//

import AVFoundation
import Foundation
import Testing
@testable import Daisy

struct TapHolesTests {

    // MARK: - One buffer

    private func tone(_ count: Int, level: Float = 0.2) -> [Float] {
        (0..<count).map { level * sin(Float($0) * 0.13) + level * 0.01 }
    }

    @Test func digitalSilenceIsSilent() {
        #expect(TapBufferShape.of([Float](repeating: 0, count: 512)) == .silent)
    }

    @Test func soundIsWhole() {
        #expect(TapBufferShape.of(tone(512)) == .whole)
    }

    @Test func soundWithARunOfZerosIsHoled() {
        // The measured shape: sound for the first 3 ms of the buffer, exact
        // zeros after it.
        let buffer = tone(144) + [Float](repeating: 0, count: 368)
        #expect(TapBufferShape.of(buffer) == .holed)
    }

    @Test func aFewZerosInsideSoundAreNotAHole() {
        var buffer = tone(512)
        for i in 200..<210 { buffer[i] = 0 }
        #expect(TapBufferShape.of(buffer) == .whole)
    }

    @Test func aBlipInSilenceIsSilent() {
        var buffer = [Float](repeating: 0, count: 512)
        for i in 100..<110 { buffer[i] = 0.3 }
        #expect(TapBufferShape.of(buffer) == .silent)
    }

    /// The tap's format is usually interleaved stereo: one run of
    /// `frames × channels` samples. Reading `frameLength` of them read
    /// half the buffer and mixed the channels.
    @Test func anInterleavedBufferIsSortedWhole() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                channels: 2, interleaved: true))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        buffer.frameLength = 512
        let samples = try #require(buffer.floatChannelData)[0]
        // Sound in the first half of the frames, both channels; zeros in
        // the second half — which reading 512 samples never reached.
        let sound = tone(256 * 2)
        for i in 0..<(512 * 2) { samples[i] = i < sound.count ? sound[i] : 0 }
        #expect(TapBufferShape.of(buffer) == .holed)
        for i in 0..<(512 * 2) { samples[i] = 0.2 * sin(Float(i) * 0.07) + 0.002 }
        #expect(TapBufferShape.of(buffer) == .whole)
        for i in 0..<(512 * 2) { samples[i] = 0 }
        #expect(TapBufferShape.of(buffer) == .silent)
    }

    @Test func aNonInterleavedBufferIsSortedByChannel() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                channels: 2, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        buffer.frameLength = 512
        let channels = try #require(buffer.floatChannelData)
        let whole = tone(512)
        let holed = tone(200) + [Float](repeating: 0, count: 312)
        for i in 0..<512 { channels[0][i] = whole[i]; channels[1][i] = holed[i] }
        #expect(TapBufferShape.of(buffer) == .holed)
        for i in 0..<512 { channels[1][i] = 0 }
        #expect(TapBufferShape.of(buffer) == .whole)
        for i in 0..<512 { channels[0][i] = 0 }
        #expect(TapBufferShape.of(buffer) == .silent)
    }

    // MARK: - The watch

    /// Counts going up by `whole` and `holed` buffers with sound and
    /// `silent` without, every `step` seconds.
    private struct Feed {
        var watch = TapHoleWatch()
        var counts = TapShapeCounts()
        var now: TimeInterval = 1_000

        mutating func window(whole: UInt64, holed: UInt64, silent: UInt64 = 0, step: TimeInterval = TapHoleWatch.window) -> TapHoleWatch.Event? {
            now += step
            counts.whole += whole
            counts.holed += holed
            counts.silent += silent
            return watch.note(now: now, counts: counts)
        }

        mutating func start() { _ = watch.note(now: now, counts: counts) }
    }

    /// 5 s of a tap at full health: 94 buffers a second, all of them whole.
    private static let fullWhole: UInt64 = 470

    @Test func aTapAtFullHealthIsLeftAlone() {
        var feed = Feed()
        feed.start()
        for _ in 0..<60 {
            #expect(feed.window(whole: Self.fullWhole, holed: 0) == nil)
        }
        #expect(feed.watch.rebuilds == 0)
        #expect(!feed.watch.suspect(at: feed.now))
    }

    @Test func speechStartingAfterSilenceIsNotAFault() {
        // Speech gated by digital silence: a holed buffer at each start and
        // end, four times a second — under 10 % of the buffers with sound.
        var feed = Feed()
        feed.start()
        for _ in 0..<30 {
            #expect(feed.window(whole: 260, holed: 40, silent: 170) == nil)
        }
    }

    @Test func theMeasuredPatternRebuildsOnTheDefaultOutputWithinTenSeconds() {
        // The clips: 15 buffers of 512 frames per 160 ms cycle, eight with
        // shrinking sound and a tail of zeros, seven of zeros — built
        // buffer by buffer and sorted as the tap sorts them.
        var cycle = TapShapeCounts()
        for index in 0..<15 {
            let soundFrames = index < 8 ? 288 - index * 36 : 0
            let buffer = tone(max(soundFrames, 0)) + [Float](repeating: 0, count: 512 - max(soundFrames, 0))
            cycle.add(TapBufferShape.of(buffer))
        }
        #expect(cycle.holed >= 7)
        #expect(cycle.whole == 0)
        let cyclesPerWindow = UInt64(TapHoleWatch.window / 0.16)

        var feed = Feed()
        feed.start()
        #expect(feed.window(whole: cycle.whole * cyclesPerWindow, holed: cycle.holed * cyclesPerWindow, silent: cycle.silent * cyclesPerWindow) == nil)
        #expect(feed.watch.suspect(at: feed.now))
        let event = feed.window(whole: cycle.whole * cyclesPerWindow, holed: cycle.holed * cyclesPerWindow, silent: cycle.silent * cyclesPerWindow)
        guard case .rebuild(let host, let share, let seconds, let attempt) = event else {
            Issue.record("expected a rebuild, got \(String(describing: event))")
            return
        }
        #expect(host == .defaultOutput)
        #expect(share > 0.9)
        #expect(seconds == 2 * TapHoleWatch.window)
        #expect(attempt == 1)
    }

    @Test func aShortDipIsLeftAlone() {
        // One bad window (a route flip settling), then whole again.
        var feed = Feed()
        feed.start()
        #expect(feed.window(whole: 30, holed: 300) == nil)
        #expect(feed.window(whole: Self.fullWhole, holed: 0) == nil)
        #expect(feed.window(whole: 30, holed: 300) == nil)
        #expect(feed.window(whole: Self.fullWhole, holed: 0) == nil)
        #expect(feed.watch.rebuilds == 0)
    }

    @Test func aPauseInTheConversationDoesNotBreakTheRun() {
        var feed = Feed()
        feed.start()
        #expect(feed.window(whole: 0, holed: 300, silent: 200) == nil)
        // Nobody speaks: no sound, no verdict either way.
        #expect(feed.window(whole: 0, holed: 0, silent: 470) == nil)
        #expect(feed.window(whole: 0, holed: 300, silent: 200) != nil)
    }

    @Test func aQuietRoomSaysNothing() {
        var feed = Feed()
        feed.start()
        for _ in 0..<20 {
            #expect(feed.window(whole: 0, holed: 2, silent: 470) == nil)
        }
        #expect(!feed.watch.suspect(at: feed.now))
    }

    @Test func aLateTickStartsTheWindowOver() {
        // A sleep: the next tick a minute later says nothing about the gap.
        var feed = Feed()
        feed.start()
        #expect(feed.window(whole: 0, holed: 300) == nil)
        #expect(feed.window(whole: 0, holed: 3_000, step: 60) == nil)
        #expect(!feed.watch.suspect(at: feed.now))
    }

    @Test func theBudgetStopsRebuilds() {
        var feed = Feed()
        feed.start()
        var events: [TapHoleWatch.Event] = []
        for _ in 0..<12 {
            if let event = feed.window(whole: 10, holed: 300) {
                events.append(event)
                // A rebuild hands over a new tap.
                if case .rebuild = event { feed.watch.tapReplaced(); feed.start() }
            }
        }
        #expect(events.count == 3)
        if case .rebuild(let host, _, _, 1) = events[0] { #expect(host == .defaultOutput) } else { Issue.record("first: \(events[0])") }
        if case .rebuild(let host, _, _, 2) = events[1] { #expect(host == .preferred) } else { Issue.record("second: \(events[1])") }
        if case .giveUp = events[2] {} else { Issue.record("third: \(events[2])") }
        #expect(feed.watch.gaveUp)
    }

    @Test func aRebuiltTapThatRecoversEarnsTheBudgetBack() {
        var feed = Feed()
        feed.start()
        _ = feed.window(whole: 10, holed: 300)
        guard case .rebuild = feed.window(whole: 10, holed: 300) else {
            Issue.record("expected a rebuild")
            return
        }
        feed.watch.tapReplaced()
        feed.start()
        #expect(feed.watch.rebuilds == 1)
        var refilled = false
        for _ in 0..<TapHoleWatch.cleanWindowsToRefill {
            if feed.window(whole: Self.fullWhole, holed: 2) == .refilled { refilled = true }
        }
        #expect(refilled)
        #expect(feed.watch.rebuilds == 0)
        // Holes an hour later get the whole ladder again, starting over on
        // the default output.
        _ = feed.window(whole: 10, holed: 300)
        guard case .rebuild(let host, _, _, 1) = feed.window(whole: 10, holed: 300) else {
            Issue.record("expected a first rebuild again")
            return
        }
        #expect(host == .defaultOutput)
    }

    // MARK: - Digital silence after sound

    @Test func soundThenLongZerosProbesOnceAndLogsTheAnswer() {
        // 29.11: from 59:12 to the end, 31 minutes of exact zeros while the
        // buffers kept coming.
        var feed = Feed()
        feed.start()
        #expect(feed.window(whole: Self.fullWhole, holed: 0) == nil)
        var events: [TapHoleWatch.Event] = []
        for _ in 0..<Int(TapHoleWatch.lateSilence / TapHoleWatch.window) {
            if let event = feed.window(whole: 0, holed: 0, silent: 470) { events.append(event) }
        }
        #expect(events == [.silenceProbe(seconds: TapHoleWatch.lateSilence)])
        // The probe rebuilds: a new tap, still nothing but zeros.
        feed.watch.tapReplaced()
        feed.start()
        events = []
        for _ in 0..<60 {
            if let event = feed.window(whole: 0, holed: 0, silent: 470) { events.append(event) }
        }
        // One answer, and no second probe in the same silence.
        #expect(events == [.probeAnswered(heard: false)])
    }

    @Test func aProbeThatBringsSoundBackSaysSo() {
        var feed = Feed()
        feed.start()
        _ = feed.window(whole: Self.fullWhole, holed: 0)
        for _ in 0..<Int(TapHoleWatch.lateSilence / TapHoleWatch.window) {
            _ = feed.window(whole: 0, holed: 0, silent: 470)
        }
        feed.watch.tapReplaced()
        feed.start()
        #expect(feed.window(whole: Self.fullWhole, holed: 0) == .probeAnswered(heard: true))
        // Sound re-arms the probe for the next silent stretch.
        var events: [TapHoleWatch.Event] = []
        for _ in 0..<Int(TapHoleWatch.lateSilence / TapHoleWatch.window) {
            if let event = feed.window(whole: 0, holed: 0, silent: 470) { events.append(event) }
        }
        #expect(events == [.silenceProbe(seconds: TapHoleWatch.lateSilence)])
    }

    @Test func anOrdinaryPauseIsLeftAlone() {
        var feed = Feed()
        feed.start()
        for _ in 0..<5 {
            #expect(feed.window(whole: Self.fullWhole, holed: 0) == nil)
            // 40 s of nobody speaking, then sound again.
            for _ in 0..<8 {
                #expect(feed.window(whole: 0, holed: 0, silent: 470) == nil)
            }
        }
    }

    @Test func silenceFromTheStartIsNotProbed() {
        // Nothing heard yet: a meeting that hasn't begun, or an in-person
        // one — the silent-content monitor's business, not this.
        var feed = Feed()
        feed.start()
        for _ in 0..<40 {
            #expect(feed.window(whole: 0, holed: 0, silent: 470) == nil)
        }
    }

    // MARK: - What the route-flip check reads

    @Test func onlyTheLatestRecentWindowWithSoundMakesATapSuspect() {
        var feed = Feed()
        feed.start()
        _ = feed.window(whole: 10, holed: 300)
        #expect(feed.watch.suspect(at: feed.now))
        // Silence after it: still the latest window with sound, still
        // recent.
        _ = feed.window(whole: 0, holed: 0, silent: 470)
        #expect(feed.watch.suspect(at: feed.now))
        // …but not for long: a route-flip check 15 s on reads an old one.
        _ = feed.window(whole: 0, holed: 0, silent: 470)
        _ = feed.window(whole: 0, holed: 0, silent: 470)
        #expect(!feed.watch.suspect(at: feed.now))
    }

    @Test func aCleanOrMiddlingWindowAfterABadOneClearsTheSuspicion() {
        var feed = Feed()
        feed.start()
        _ = feed.window(whole: 10, holed: 300)
        _ = feed.window(whole: Self.fullWhole, holed: 0)
        #expect(!feed.watch.suspect(at: feed.now))
        _ = feed.window(whole: 10, holed: 300)
        // 25 % holed: between clean and bad, not a hole.
        _ = feed.window(whole: 300, holed: 100)
        #expect(!feed.watch.suspect(at: feed.now))
    }

    @Test func aReplacedTapIsNotSuspect() {
        var feed = Feed()
        feed.start()
        _ = feed.window(whole: 10, holed: 300)
        feed.watch.tapReplaced()
        #expect(!feed.watch.suspect(at: feed.now))
    }

    // MARK: - The route-flip check

    @Test func soundWithHolesDoesNotKeepATapAfterARouteChange() {
        let changed = Date(timeIntervalSince1970: 1_800_000_000)
        let heard = changed.addingTimeInterval(4)
        #expect(RouteFlipCheck.decide(changedAt: changed, lastAudibleAt: heard, rebuilds: 1, clockChanged: false) == .keep)
        #expect(RouteFlipCheck.decide(changedAt: changed, lastAudibleAt: heard, rebuilds: 1, clockChanged: false,
                                      contentHoled: true) == .freshBuild(.defaultOutput))
        #expect(RouteFlipCheck.decide(changedAt: changed, lastAudibleAt: heard, rebuilds: 0, clockChanged: true,
                                      contentHoled: true) == .freshBuild(.preferred))
        #expect(RouteFlipCheck.decide(changedAt: changed, lastAudibleAt: heard, rebuilds: RouteFlipCheck.maxRebuilds,
                                      clockChanged: false, contentHoled: true) == .giveUp)
    }

    // MARK: - Quiet room vs stalled tap (10.12, Zoom join hung)

    @Test func aTapWithNoCyclesWhileNothingPlaysIsNotStalled() {
        #expect(TapStallCheck.isQuietNotStalled(cycles: 0, outputRunning: false))
    }

    @Test func aTapWithNoCyclesWhileSoundPlaysIsStalled() {
        #expect(!TapStallCheck.isQuietNotStalled(cycles: 0, outputRunning: true))
    }

    @Test func aTapThatCycledButDeliveredNothingIsStalled() {
        #expect(!TapStallCheck.isQuietNotStalled(cycles: 12, outputRunning: false))
    }
}
