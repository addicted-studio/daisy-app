// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LowMemoryMacTests.swift
//  DaisyTests
//
//  The 8 GB light mode (Egor, 15.12.2026): which Macs get it, and what
//  it leaves to choose. Pure values — the real Mac's memory is not read.
//

import Foundation
import Testing
@testable import Daisy

@MainActor
struct LowMemoryMacTests {
    @Test func eightGigabytesIsLowMemoryAndSixteenIsNot() {
        #expect(LowMemoryMac.applies(physicalMemory: 8 << 30))
        #expect(!LowMemoryMac.applies(physicalMemory: 16 << 30))
        #expect(!LowMemoryMac.applies(physicalMemory: 18 << 30))
        #expect(!LowMemoryMac.applies(physicalMemory: 12 << 30))
    }

    @Test func theDebugOverrideWinsBothWays() {
        #expect(LowMemoryMac.applies(physicalMemory: 64 << 30, override: true))
        #expect(!LowMemoryMac.applies(physicalMemory: 8 << 30, override: false))
    }

    @Test func eightGigabytesOffersNoMaximumPlan() {
        #expect(ProcessingPreset.offered(lowMemory: true) == [.economy, .balanced])
        #expect(ProcessingPreset.offered(lowMemory: false) == ProcessingPreset.allCases)
    }

    @Test func noPlanHasALiveTranscriptOnEightGigabytes() {
        for plan in ProcessingPreset.offered(lowMemory: true) {
            let v = plan.values(lowMemory: true)
            #expect(v.liveTranscript == .off, "\(plan)")
            #expect(!v.diarizeMicrophone, "\(plan)")
        }
        // Balanced still tells the other side's speakers apart.
        #expect(ProcessingPreset.balanced.values(lowMemory: true).diarizeRemoteSpeakers)
        // Bigger Macs keep today's plans.
        #expect(ProcessingPreset.balanced.values(lowMemory: false).liveTranscript == .lite)
        #expect(ProcessingPreset.maximum.values(lowMemory: false).liveTranscript == .full)
    }

    /// Only on a Mac in the light mode: the plan Settings shows there.
    @Test(.enabled(if: LowMemoryMac.isActive, "this Mac has the full plans"))
    func theLightPlansMatchTheirOwnValues() {
        let start = ProcessingPreset.State(
            liveTranscript: .off, diarizeRemoteSpeakers: true, diarizeMicrophone: false,
            transcriptSecondPass: true, screenshotsEnabled: false, screenshotIntervalSec: 60)
        #expect(ProcessingPreset.matching(start) == .balanced, "a fresh install is Balanced")
        for plan in ProcessingPreset.offered {
            #expect(ProcessingPreset.matching(plan.applied(to: start)) == plan, "\(plan)")
        }
    }

    @Test func eightGigabytesOffersOnlyTheDefaultWhisper() {
        let ids = WhisperEngine.offeredModels(lowMemory: true).map(\.id)
        #expect(ids == [WhisperEngine.defaultModelID])
        #expect(WhisperEngine.offeredModels(lowMemory: false).count == WhisperEngine.availableModels.count)
    }

    @Test func theMemoryLineSaysPressureAndFootprint() {
        let line = MemoryDiagnostics.line()
        #expect(line.contains("lowMemoryMode="))
        #expect(line.contains("pressure="))
        #expect(line.contains("daisy="))
    }
}
