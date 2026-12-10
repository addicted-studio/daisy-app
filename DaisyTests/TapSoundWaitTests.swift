// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  TapSoundWaitTests.swift
//  DaisyTests
//
//  10.12 (user report: Zoom hung at «join with computer audio» while Daisy
//  recorded): a recording's process tap is built only once something plays
//  through the default output, after a short settle. No audio device is
//  touched: the decisions are fed what the output is doing.
//

import Foundation
import Testing
@testable import Daisy

struct TapSoundWaitTests {

    // MARK: - At start

    @Test func aRecordingsTapWaitsWhileNothingPlays() {
        #expect(TapSoundWait.defersBuild(processTap: true, settingsMeter: false, outputRunning: false))
    }

    @Test func aRecordingsTapIsBuiltAtOnceWhenSomethingPlays() {
        #expect(!TapSoundWait.defersBuild(processTap: true, settingsMeter: false, outputRunning: true))
    }

    @Test func theSettingsMeterNeverWaits() {
        #expect(!TapSoundWait.defersBuild(processTap: true, settingsMeter: true, outputRunning: false))
    }

    @Test func screenCaptureKitNeverWaits() {
        #expect(!TapSoundWait.defersBuild(processTap: false, settingsMeter: false, outputRunning: false))
    }

    // MARK: - While waiting

    @Test func silenceKeepsWaiting() {
        #expect(TapSoundWait.step(outputRunning: false, settling: false) == .keepWaiting)
        #expect(TapSoundWait.step(outputRunning: false, settling: true) == .keepWaiting)
    }

    @Test func soundStartsTheSettle() {
        #expect(TapSoundWait.step(outputRunning: true, settling: false) == .settle)
    }

    @Test func aSecondFireDuringTheSettleStartsNoOther() {
        #expect(TapSoundWait.step(outputRunning: true, settling: true) == .alreadySettling)
    }

    @Test func theSettleLetsTheStartingAppGoFirst() {
        #expect(TapSoundWait.settle >= 1 && TapSoundWait.settle <= 3)
    }

    @Test func aBlipThatEndedDuringTheSettleBuildsNothing() {
        #expect(!TapSoundWait.buildsAfterSettle(outputRunning: false))
        #expect(TapSoundWait.buildsAfterSettle(outputRunning: true))
    }

    // MARK: - The archive

    @Test func theFirstFrameAfterAWaitSitsOnTheTimeline() {
        #expect(TapSoundWait.padAfterWaiting(timelineAtFirstFrame: 75, archivedSeconds: 15) == 60)
    }

    @Test func anArchiveAheadOfTheTimelineGetsNoPad() {
        #expect(TapSoundWait.padAfterWaiting(timelineAtFirstFrame: 10, archivedSeconds: 12) == 0)
    }
}
