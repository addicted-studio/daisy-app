// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SubscriptionUsageLookTests.swift
//  DaisyTests
//
//  A way to look at Settings → AI → «Used on the subscription» without an
//  account that has used anything: the block's counts and bars on a
//  settings card, drawn into PNG files, light and dark. Does nothing in a
//  normal run — only with a folder to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -testLanguage ru -testRegion RU -only-testing:DaisyTests/SubscriptionUsageLookTests
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

@Suite("Subscription usage look")
@MainActor
struct SubscriptionUsageLookTests {
    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private var language: String { Locale.current.language.languageCode?.identifier ?? "en" }

    /// What a person a few days into the month sees, and under it one
    /// count close to its limit.
    private var block: some View {
        let hour = 3_600
        let transcription = SubscriptionUsage.Meter(usedSeconds: 180, limitSeconds: 20 * hour)
        let dictationDay = SubscriptionUsage.Meter(usedSeconds: 14 * 60, limitSeconds: 2 * hour)
        let dictationMonth = SubscriptionUsage.Meter(usedSeconds: 15_120, limitSeconds: 30 * hour)
        let usage = SubscriptionUsage(resetsDay: Date(timeIntervalSince1970: 1_798_502_400),    // 29.12.2026 00:00 UTC
                                      resetsMonth: Date(timeIntervalSince1970: 1_798_761_600))  // 01.01.2027 00:00 UTC
        let zone = TimeZone(secondsFromGMT: 8 * hour) ?? .current
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(CloudCopy.text("Used on the subscription"))
                    SubscriptionUsageRows.meter(CloudCopy.text("Cloud transcription"),
                                                SubscriptionUsageCopy.month(transcription), transcription.fraction)
                    SubscriptionUsageRows.meter(CloudCopy.text("Cloud dictation"),
                                                SubscriptionUsageCopy.day(dictationDay), dictationDay.fraction)
                    SubscriptionUsageRows.meter(nil, SubscriptionUsageCopy.month(dictationMonth), dictationMonth.fraction)
                    SubscriptionUsageRows.meter(CloudCopy.text("Summaries and text fixes"),
                                                SubscriptionUsageCopy.dayShare(0.01), 0.01)
                    SubscriptionUsageRows.meter(nil, SubscriptionUsageCopy.monthShare(0.17), 0.17)
                    Text(SubscriptionUsageCopy.resets(usage, timeZone: zone))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Close to the limit: the bar turns to the warning colour.
                SubscriptionUsageRows.meter(CloudCopy.text("Summaries and text fixes"),
                                            SubscriptionUsageCopy.monthShare(0.95), 0.95)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .tint(Color.daisyTextPrimary)
        .background(Color.daisyBgPrimary)
    }

    @Test func drawTheBlock() throws {
        guard let directory = outputDirectory else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let size = CGSize(width: 620, height: 400)
        for scheme in [ColorScheme.light, .dark] {
            let hosting = NSHostingView(rootView: block.frame(width: size.width, height: size.height)
                .environment(\.colorScheme, scheme))
            hosting.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("usage-bars-\(language)-\(scheme == .dark ? "dark" : "light").png"))
        }
    }
}
