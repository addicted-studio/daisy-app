// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WhatsNewRecordingLookTests.swift
//  DaisyTests
//
//  A way to look at «What's New» — the edition about the recording in the
//  main window — without running a second Daisy: the sheet drawn into PNG
//  files at each moment of its scene, as WhatsNewLookTests does for the
//  paywall. Does nothing in a normal run — only with a folder to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -testLanguage ru -testRegion RU -only-testing:DaisyTests/WhatsNewRecordingLookTests
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

@Suite("What's New look: the recording in the main window")
@MainActor
struct WhatsNewRecordingLookTests {
    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func draw(_ phase: WhatsNewRecordingScene.Phase, lowMemory: Bool, scheme: ColorScheme) throws -> (Data, CGSize) {
        let hosting = NSHostingView(rootView: WhatsNewRecordingSheet(lowMemory: lowMemory, still: phase, openLibrary: {})
            .environment(\.colorScheme, scheme))
        let size = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return (try #require(rep.representation(using: .png, properties: [:])), size)
    }

    @Test("the sheet is its fixed width and fits a 13-inch MacBook Air, in this run's language")
    func theSheetFits() throws {
        for lowMemory in [false, true] {
            let size = NSHostingView(rootView: WhatsNewRecordingSheet(lowMemory: lowMemory, still: .live, openLibrary: {})).fittingSize
            #expect(size.width == WhatsNewRecordingSheet.width)
            #expect(size.height < 520, "\(size.height)")
        }
    }

    @Test func drawEveryMoment() throws {
        guard let directory = outputDirectory else { return }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let moments: [(String, WhatsNewRecordingScene.Phase, Bool)] = [
            ("1-window", .window, false),
            ("2-moved", .moved, false),
            ("3-live", .live, false),
            ("4-light-mode", .live, true),
        ]
        for (name, phase, lowMemory) in moments {
            for scheme in [ColorScheme.light, .dark] {
                let (png, _) = try draw(phase, lowMemory: lowMemory, scheme: scheme)
                try png.write(to: directory.appendingPathComponent(
                    "whatsnew-recording-\(name)-\(language)-\(scheme == .dark ? "dark" : "light").png"))
            }
        }
    }
}
