// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MainTopBarTests.swift
//  DaisyTests
//
//  The rules of the main window's top bar (MainTopBar.swift): what it
//  gives up in a narrow window, where the menu stands, when «Update»
//  takes the Daisy capsule's place.
//

import CoreGraphics
import Foundation
import Testing
@testable import Daisy

@Suite("Main top bar")
@MainActor
struct MainTopBarTests {
    /// Words go before controls: first the titles of the sections that
    /// are not selected, then the words on the right, then the last title.
    @Test func aNarrowBarGivesUpWordsInOrder() {
        #expect(TopBarDensity.allCases == [.full, .iconSections, .iconControls, .minimal])
        for section in MainSection.allCases {
            #expect(TopBarDensity.full.showsTitle(of: section, selected: .home))
            #expect(!TopBarDensity.minimal.showsTitle(of: section, selected: section))
        }
        for density in [TopBarDensity.iconSections, .iconControls] {
            #expect(density.showsTitle(of: .library, selected: .library))
            #expect(!density.showsTitle(of: .home, selected: .library))
            #expect(!density.showsTitle(of: .voice, selected: .library))
        }
        #expect(TopBarDensity.full.showsControlWords)
        #expect(TopBarDensity.iconSections.showsControlWords)
        #expect(!TopBarDensity.iconControls.showsControlWords)
        #expect(!TopBarDensity.minimal.showsControlWords)
    }

    /// The menu is centred in the window while both neighbours leave it
    /// room, moves left when the right group is long, and never crosses
    /// the left group.
    @Test func theMenuIsCentredUntilANeighbourIsInTheWay() {
        let gap: CGFloat = 12
        // Room on both sides: centred.
        #expect(TopBarLayout.middleX(width: 1000, leading: 150, middle: 400, trailing: 160, gap: gap) == 300)
        // A long right group (a recording): pushed left, clear of it.
        #expect(TopBarLayout.middleX(width: 1000, leading: 150, middle: 400, trailing: 320, gap: gap) == 268)
        // No room at all: against the left group, never over it.
        #expect(TopBarLayout.middleX(width: 600, leading: 150, middle: 400, trailing: 320, gap: gap) == 162)
    }

    /// «Update» stands where «Daisy» stands — and gives the place back
    /// while a recording runs or is paused.
    @Test func updateWaitsForTheRecordingToEnd() {
        var state = MainTopBarState()
        #expect(state.shownUpdate == nil)
        state.update = .available(version: "1.0.9")
        #expect(state.shownUpdate == .available(version: "1.0.9"))
        for status in [RecordingSession.Status.recording, .paused] {
            state.status = status
            #expect(state.isCapturing)
            #expect(state.shownUpdate == nil)
        }
        state.status = .finished
        #expect(!state.isCapturing)
        #expect(state.shownUpdate == .available(version: "1.0.9"))
        state.update = .downloading(version: "1.0.9")
        #expect(state.shownUpdate == .downloading(version: "1.0.9"))
    }

    /// The record capsule keeps its states: what it says, when a click
    /// does nothing.
    @Test func theRecordCapsuleKeepsItsStates() {
        func capsule(_ status: RecordingSession.Status) -> RecordCapsule {
            RecordCapsule(status: status, elapsed: 724, hotkeyLabel: "⌥⌘R", action: {})
        }
        #expect(capsule(.idle).icon == "record.circle")
        #expect(capsule(.recording).icon == "pause.fill")
        #expect(capsule(.paused).icon == "play.fill")
        #expect(!capsule(.idle).isDisabled)
        #expect(!capsule(.recording).isDisabled)
        #expect(!capsule(.paused).isDisabled)
        #expect(!capsule(.failed("x")).isDisabled)
        for status in [RecordingSession.Status.preparing, .stopping, .summarizing] {
            #expect(capsule(status).isDisabled)
            #expect(capsule(status).helpText.isEmpty)
        }
        #expect(RecordCapsule.formatTime(724) == "12:04")
        #expect(RecordCapsule.formatTime(3_725) == "1:02:05")
    }

    /// The ring draws a fraction only when there is one to trust, and
    /// always has words for the tooltip and VoiceOver.
    @Test func theModelRingHasAFractionAndWords() {
        #expect(ModelLoadActivity.checking.fraction == nil)
        #expect(ModelLoadActivity.downloading(progress: 0.42, totalMB: 626).fraction == 0.42)
        #expect(ModelLoadActivity.downloading(progress: 1.7, totalMB: nil).fraction == 1)
        #expect(ModelLoadActivity.loading(estimatedProgress: nil).fraction == nil)
        #expect(ModelLoadActivity.loading(estimatedProgress: 0.5).fraction == 0.5)
        let activities: [ModelLoadActivity] = [
            .checking, .downloading(progress: 0.42, totalMB: 626), .downloading(progress: 0.42, totalMB: nil),
            .loading(estimatedProgress: nil), .loading(estimatedProgress: 0.5),
        ]
        for activity in activities {
            #expect(!activity.label.isEmpty)
        }
        #expect(ModelLoadActivity.downloading(progress: 0.5, totalMB: 600).label.contains("300 / 600"))
    }

    /// A full-width page lives in a 620 pt window; the Library asks for
    /// its two columns. Onboarding grows the window to the same floor.
    @Test func theWindowFloorFollowsTheSection() {
        #expect(MainWindowShellFloor.width == 620)
        for section in [MainSection.home, .dictation, .voice] {
            #expect(MainWindowShellFloor.width(for: section) == MainWindowShellFloor.width)
        }
        #expect(MainWindowShellFloor.width(for: .library)
                == MainWindowShellFloor.libraryListWidth + MainWindowShellFloor.libraryDetailMinWidth)
        #expect(MainWindowShellFloor.width(for: .library) > MainWindowShellFloor.width)
    }

    /// Every section has its own small motion under the pointer.
    @Test func everySectionHasAnIconAndAMotion() {
        for section in MainSection.allCases {
            #expect(!section.systemImage.isEmpty)
            #expect(!section.title.isEmpty)
        }
        #expect(Set(MainSection.allCases.map { "\($0.hoverMotion)" }).count == MainSection.allCases.count)
    }

    /// The sections since 29.12.2026: the same four cases under the
    /// names saved and linked to, «Recordings» and «Dictations» on
    /// screen, and the vocabulary as the first part of My style.
    @Test func theMenuNamesRecordingsAndDictations() {
        #expect(MainSection.primaryCases.map(\.rawValue) == ["home", "library", "dictation", "voice"])
        #expect(MainSection.library.title == String(localized: "Recordings"))
        #expect(MainSection.dictation.title == String(localized: "Dictations"))
        #expect(LibraryScope.recordings.title == String(localized: "Meetings"))
        #expect(LibraryScope.recordings.title != MainSection.library.title)
        #expect(MyStyleTab.allCases.first == .vocabulary)
        #expect(SettingsTab(rawValue: "library") == .library)
    }
}
