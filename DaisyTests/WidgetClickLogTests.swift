// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WidgetClickLogTests.swift
//  DaisyTests
//
//  What the widget's click trail says (2026-12-28): which states drop a
//  left click, that a failure's message stays out of the log, and which
//  menu counts as the widget's own.
//

import Foundation
import Testing
@testable import Daisy

@MainActor
struct WidgetClickLogTests {
    @Test func busyStatesDropTheLeftClick() {
        #expect(WidgetClickLog.leftClick(in: .preparing) == .ignored)
        #expect(WidgetClickLog.leftClick(in: .stopping) == .ignored)
        #expect(WidgetClickLog.leftClick(in: .summarizing) == .ignored)
    }

    @Test func otherStatesAct() {
        #expect(WidgetClickLog.leftClick(in: .idle) == .start)
        #expect(WidgetClickLog.leftClick(in: .finished) == .start)
        #expect(WidgetClickLog.leftClick(in: .failed("x")) == .start)
        #expect(WidgetClickLog.leftClick(in: .recording) == .pause)
        #expect(WidgetClickLog.leftClick(in: .paused) == .resume)
    }

    @Test func failureMessageStaysOutOfTheName() {
        let name = WidgetClickLog.name(of: .failed("the microphone said something private"))
        #expect(name == "failed")
    }

    @Test func onlyAMenuRightAfterTheClickIsTheWidgets() {
        let click = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(WidgetClickLog.isWidgetMenu(rightClickAt: click, menuBeganAt: click.addingTimeInterval(0.05)))
        #expect(!WidgetClickLog.isWidgetMenu(rightClickAt: click, menuBeganAt: click.addingTimeInterval(5)))
        #expect(!WidgetClickLog.isWidgetMenu(rightClickAt: click, menuBeganAt: click.addingTimeInterval(-1)))
        #expect(!WidgetClickLog.isWidgetMenu(rightClickAt: nil, menuBeganAt: click))
    }
}
