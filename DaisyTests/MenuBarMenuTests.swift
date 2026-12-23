// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MenuBarMenuTests.swift
//  DaisyTests
//

import Foundation
import Testing
@testable import Daisy

@Suite("Menu under Daisy's icon")
@MainActor
struct MenuBarMenuTests {
    @Test func theFirstItemDoesWhatTheHotkeyDoes() {
        #expect(MenuBarMenu.primary(status: .idle) == .record)
        #expect(MenuBarMenu.primary(status: .finished) == .record)
        #expect(MenuBarMenu.primary(status: .failed("x")) == .record)
        #expect(MenuBarMenu.primary(status: .recording) == .pause)
        #expect(MenuBarMenu.primary(status: .paused) == .resume)
        #expect(MenuBarMenu.primary(status: .preparing) == .preparing)
        #expect(MenuBarMenu.primary(status: .stopping) == .saving)
    }

    @Test func stopIsOfferedOnlyForARunningRecording() {
        #expect(MenuBarMenu.canStop(status: .recording))
        #expect(MenuBarMenu.canStop(status: .paused))
        #expect(!MenuBarMenu.canStop(status: .idle))
        #expect(!MenuBarMenu.canStop(status: .preparing))
        #expect(!MenuBarMenu.canStop(status: .stopping))
    }

    @Test func meetingsAndLanguageAreOfferedOnlyBeforeARecording() {
        #expect(MenuBarMenu.canStart(status: .idle))
        #expect(MenuBarMenu.canStart(status: .finished))
        #expect(MenuBarMenu.canStart(status: .failed("x")))
        #expect(!MenuBarMenu.canStart(status: .recording))
        #expect(!MenuBarMenu.canStart(status: .paused))
        #expect(!MenuBarMenu.canStart(status: .preparing))
        #expect(!MenuBarMenu.canStart(status: .stopping))
    }

    @Test func aQuietMenuHasNoNotices() {
        #expect(MenuBarMenu.notices(status: .idle, model: nil, systemAudio: .pending, isMeeting: true).isEmpty)
        #expect(MenuBarMenu.notices(status: .recording, model: nil, systemAudio: .capturing, isMeeting: true).isEmpty)
    }

    @Test func theModelLoadingIsNamed() {
        #expect(MenuBarMenu.notices(status: .idle, model: .checking, systemAudio: .pending, isMeeting: true) == [.checkingModels])
        #expect(MenuBarMenu.notices(status: .idle, model: .downloading(progress: 0.426, totalMB: 600), systemAudio: .pending, isMeeting: true)
            == [.downloadingModel(percent: 43)])
        #expect(MenuBarMenu.notices(status: .preparing, model: .loading(estimatedProgress: nil), systemAudio: .pending, isMeeting: true)
            == [.preparingModel(percent: nil)])
        #expect(MenuBarMenu.notices(status: .preparing, model: .loading(estimatedProgress: 1.4), systemAudio: .pending, isMeeting: true)
            == [.preparingModel(percent: 100)])
    }

    @Test func theOtherSideNotHeardIsNamedDuringAMeetingOnly() {
        #expect(MenuBarMenu.notices(status: .recording, model: nil, systemAudio: .denied, isMeeting: true) == [.otherSideNeedsPermission])
        #expect(MenuBarMenu.notices(status: .paused, model: nil, systemAudio: .failed("x"), isMeeting: true) == [.otherSideLost])
        // A voice note records the microphone alone.
        #expect(MenuBarMenu.notices(status: .recording, model: nil, systemAudio: .denied, isMeeting: false).isEmpty)
        // Before Record nothing has been missed yet.
        #expect(MenuBarMenu.notices(status: .idle, model: nil, systemAudio: .denied, isMeeting: true).isEmpty)
    }

    @Test func aFailedRecordingSaysWhy() {
        #expect(MenuBarMenu.notices(status: .failed("No microphone"), model: nil, systemAudio: .pending, isMeeting: true)
            == [.failed("No microphone")])
        #expect(MenuBarMenu.notices(status: .failed(""), model: nil, systemAudio: .pending, isMeeting: true).isEmpty)
    }

    @Test func theMeetingsAreTheNextThreeAroundNow() {
        struct Event: Equatable { let name: String; let start: Date; let end: Date }
        let now = Date(timeIntervalSince1970: 10_000)
        func event(_ name: String, from: TimeInterval, to: TimeInterval) -> Event {
            Event(name: name, start: now.addingTimeInterval(from), end: now.addingTimeInterval(to))
        }
        let events = [
            event("later", from: 7_000, to: 9_000),
            event("ended", from: -3_600, to: -60),
            event("third", from: 3_000, to: 4_000),
            event("running", from: -600, to: 1_200),
            event("too far", from: 30_000, to: 33_000),
            event("next", from: 900, to: 2_700),
        ]
        let picked = MenuBarMenu.meetings(events, start: \.start, end: \.end, now: now, window: 8 * 3_600)
        #expect(picked.map(\.name) == ["running", "next", "third"])
    }
}
