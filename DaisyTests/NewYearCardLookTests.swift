// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NewYearCardLookTests.swift
//  DaisyTests
//
//  A way to look at the New Year card without waiting for 31 December: it
//  draws the window with figures and without, and the two pictures «Share»
//  saves, in Russian and in English, into PNG files. Does nothing in a
//  normal run — only with a folder to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -only-testing:DaisyTests/NewYearCardLookTests
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

@Suite("New Year card look")
@MainActor
struct NewYearCardLookTests {
    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private let full = NewYearCard.Figures(conversationSeconds: 312 * 3600, dictationWords: 486_000, days: 214)
    private let noDictation = NewYearCard.Figures(conversationSeconds: 41 * 3600, dictationWords: 0, days: 22)
    private let quiet = NewYearCard.Figures(conversationSeconds: 1200, dictationWords: 300, days: 3)

    private func writeWindow(_ figures: NewYearCard.Figures, name: String, language: String, to directory: URL) throws {
        let hosting = NSHostingView(rootView: NewYearCardSheet(figures: figures, copy: NewYearCopy(language: language),
                                                                showsWhatsNewLink: true))
        hosting.frame = CGRect(x: 0, y: 0, width: NewYearCardSheet.width, height: NewYearCardSheet.height(for: figures))
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent("newyear-window-\(name)-\(language).png"))
    }

    @Test func drawEverything() throws {
        guard let directory = outputDirectory else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for language in ["ru", "en"] {
            try writeWindow(full, name: "1-figures", language: language, to: directory)
            try writeWindow(quiet, name: "2-quiet", language: language, to: directory)
            try writeWindow(noDictation, name: "3-two-figures", language: language, to: directory)
            for format in NewYearSharePicture.Format.allCases {
                for (name, figures) in [("figures", full), ("two-figures", noDictation)] {
                    let png = try #require(NewYearShare.png(format, figures: figures, copy: NewYearCopy(language: language)))
                    try png.write(to: directory.appendingPathComponent("newyear-share-\(format.rawValue)-\(name)-\(language).png"))
                }
            }
        }
    }
}
