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

    private func sheet(_ audience: WhatsNewAudience, _ page: WhatsNewPage,
                       _ phase: WhatsNewRecordingScene.Phase = .live) -> WhatsNewRecordingSheet {
        WhatsNewRecordingSheet(audience: audience, start: page, still: phase, openSettings: {})
    }

    private func draw(_ view: WhatsNewRecordingSheet, scheme: ColorScheme) throws -> Data {
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        let size = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test("every page is the same size and fits a 13-inch MacBook Air, in this run's language")
    func theSheetFits() throws {
        var heights: Set<CGFloat> = []
        let people = [WhatsNewAudience(), WhatsNewAudience(missedLast: true),
                      WhatsNewAudience(light: true), WhatsNewAudience(light: true, lightLanguage: "fr", lightMegabytes: 34),
                      WhatsNewAudience(sections: false), WhatsNewAudience(sections: false, lowMemory: true),
                      WhatsNewAudience(sections: false, subscribed: false),
                      WhatsNewAudience(sections: false, cloudDictation: false)]
        for audience in people {
            for page in audience.pages {
                let size = NSHostingView(rootView: sheet(audience, page)).fittingSize
                #expect(size.width == WhatsNewRecordingSheet.width)
                #expect(size.height < 520, "\(page) \(size.height)")
                heights.insert(size.height)
            }
        }
        // The window doesn't jump from page to page.
        #expect(heights.count == 1, "\(heights)")
    }

    @Test func drawEveryMoment() throws {
        guard let directory = outputDirectory else { return }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let everyone = WhatsNewAudience(sections: false)
        let moments: [(String, WhatsNewRecordingSheet)] = [
            ("0-light", sheet(WhatsNewAudience(light: true), .light)),
            ("0-light-french", sheet(WhatsNewAudience(light: true, lightLanguage: "fr", lightMegabytes: 34), .light)),
            ("0-records-before", sheet(WhatsNewAudience(), .records, .window)),
            ("0-records", sheet(WhatsNewAudience(), .records)),
            ("0-dictionary-before", sheet(WhatsNewAudience(), .dictionary, .window)),
            ("0-dictionary", sheet(WhatsNewAudience(), .dictionary)),
            ("1-menu", sheet(everyone, .menu)),
            ("2-transcript-window", sheet(everyone, .transcript, .window)),
            ("2-transcript-live", sheet(everyone, .transcript, .live)),
            ("2-transcript-sidebar", sheet(WhatsNewAudience(sections: false, topMenu: false), .transcript, .live)),
            ("2-transcript-light-mode", sheet(WhatsNewAudience(sections: false, lowMemory: true), .transcript, .live)),
            ("3-bloom", sheet(everyone, .bloom)),
            ("4-cloud", sheet(everyone, .cloud)),
            ("4-cloud-meetings", sheet(WhatsNewAudience(sections: false, cloudDictation: false), .cloud)),
            ("4-cloud-no-subscription", sheet(WhatsNewAudience(sections: false, subscribed: false), .cloud)),
        ]
        for (name, view) in moments {
            for scheme in [ColorScheme.light, .dark] {
                try draw(view, scheme: scheme).write(to: directory.appendingPathComponent(
                    "whatsnew-\(name)-\(language)-\(scheme == .dark ? "dark" : "light").png"))
            }
        }
    }
}
