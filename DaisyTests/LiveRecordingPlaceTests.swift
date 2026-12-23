// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LiveRecordingPlaceTests.swift
//  DaisyTests
//
//  The running recording in the Library (Egor, 30.11.2026 and 23.12):
//  which recording gets the row at the top, and when the detail pane
//  shows its live page. Pure values — nothing is recorded.
//

import Foundation
import Testing
@testable import Daisy

@MainActor
struct LiveRecordingPlaceTests {
    @Test func aRunningRecordingIsLiveFromPreparingToStopping() {
        for status: RecordingSession.Status in [.preparing, .recording, .paused, .stopping] {
            #expect(LiveRecordingPlace.liveID(status: status, isDictation: false, directoryName: "a") == "a")
        }
        for status: RecordingSession.Status in [.idle, .finished, .failed("x"), .summarizing] {
            #expect(LiveRecordingPlace.liveID(status: status, isDictation: false, directoryName: "a") == nil)
        }
    }

    @Test func aDictationNeverGetsARow() {
        #expect(LiveRecordingPlace.liveID(status: .recording, isDictation: true, directoryName: "a") == nil)
    }

    @Test func noFolderYetMeansNoRow() {
        #expect(LiveRecordingPlace.liveID(status: .preparing, isDictation: false, directoryName: nil) == nil)
    }

    @Test func theLivePageShowsForTheRunningRecordingOnly() {
        #expect(LiveRecordingPlace.showsLivePage(
            selectedID: "a", liveID: "a", sessionDirectoryName: "a", isDictation: false, storeHasRow: false))
        // A mid-recording refresh read the folder from disk: still the live page.
        #expect(LiveRecordingPlace.showsLivePage(
            selectedID: "a", liveID: "a", sessionDirectoryName: "a", isDictation: false, storeHasRow: true))
        #expect(!LiveRecordingPlace.showsLivePage(
            selectedID: "b", liveID: "a", sessionDirectoryName: "a", isDictation: false, storeHasRow: true))
    }

    @Test func afterStopTheLivePageStaysUntilTheLibraryHasTheRecording() {
        #expect(LiveRecordingPlace.showsLivePage(
            selectedID: "a", liveID: nil, sessionDirectoryName: "a", isDictation: false, storeHasRow: false))
        #expect(!LiveRecordingPlace.showsLivePage(
            selectedID: "a", liveID: nil, sessionDirectoryName: "a", isDictation: false, storeHasRow: true))
    }

    @Test func theClockAddsHoursFromTheFirstHour() {
        #expect(LiveRecordingPlace.clock(0) == "0:00")
        #expect(LiveRecordingPlace.clock(65) == "1:05")
        #expect(LiveRecordingPlace.clock(3725) == "1:02:05")
    }
}
