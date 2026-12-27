// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  OnboardingTourLookTests.swift
//  DaisyTests
//
//  A way to look at the tour's «Где расшифровывать?» and the screens
//  around it without running a second Daisy: each scene drawn into a PNG,
//  as WhatsNewRecordingLookTests does for «What's New». Does nothing in a
//  normal run — only with a folder to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -testLanguage ru -testRegion RU -only-testing:DaisyTests/OnboardingTourLookTests
//
//  The scenes read the one live tour (`OnboardingTourController.shared`),
//  so the test drives it through its own moves, on faked cloud hooks, and
//  puts it back when done.
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

@Suite("Onboarding tour look: where to transcribe", .serialized)
@MainActor
struct OnboardingTourLookTests {
    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// The tour's window at its narrowest.
    private static let size = CGSize(width: 760, height: 600)

    private func draw(_ view: some View, wait: TimeInterval = 0.4) throws -> Data {
        let hosting = NSHostingView(rootView: view
            .frame(width: Self.size.width, height: Self.size.height)
            .background(Color.daisyBgPrimary)
            .environment(\.colorScheme, .light))
        hosting.frame = CGRect(origin: .zero, size: Self.size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func drawEveryScreen() async throws {
        guard let directory = outputDirectory else { return }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tour = OnboardingTourController.shared
        defer { tour.stopForTesting() }
        func save(_ name: String, _ data: Data) throws {
            try data.write(to: directory.appendingPathComponent("tour-\(name)-\(language)-light.png"))
        }
        func place(_ cloud: FakeTourCloud) {
            tour.startForTesting(OnboardingTour(step: .models, path: .full))
            tour.cloudHooks = cloud.hooks
        }
        func cloud(subscribed: Bool = false, lowMemory: Bool = false, trial: Int? = 3,
                   features: Set<TourCloudFeature> = [.meetings, .dictation]) -> FakeTourCloud {
            let cloud = FakeTourCloud()
            cloud.subscribed = subscribed
            cloud.lowMemory = lowMemory
            cloud.features = features
            cloud.trial = trial
            cloud.price = DaisyAccountStore.Plan.month.priceLine
            return cloud
        }

        // 1 — the first step, with its new line (it rises in after 0.8 s).
        tour.startForTesting(OnboardingTour(step: .hello, path: .full))
        try save("1-hello", draw(HelloScene(), wait: 2.2))

        // 8 — the choice: an ordinary Mac, one with 8 GB, and no trial known.
        var fake = cloud()
        place(fake)
        try save("8-choice", draw(ModelsScene()))
        fake = cloud(lowMemory: true)
        place(fake)
        try save("8-choice-8gb", draw(ModelsScene()))
        fake = cloud(trial: nil)
        place(fake)
        try save("8-choice-no-trial", draw(ModelsScene()))

        // «В облаке» without the subscription.
        fake = cloud()
        fake.price = SubscriptionTrialCopy.offer(days: 3, priceLine: DaisyAccountStore.Plan.month.priceLine)
        place(fake)
        tour.choosePlace(.cloud)
        #expect(tour.cloud == .subscription)
        try save("8-subscription", draw(ModelsScene()))

        // «В облаке», a subscriber: the consent.
        fake = cloud(subscribed: true)
        place(fake)
        await tour.choosePlace(.cloud)?.value
        #expect(tour.cloud == .consent([.meetings, .dictation]))
        try save("8-consent", draw(ModelsScene()))

        // A subscriber the server gave nothing.
        fake = cloud(subscribed: true, features: [])
        place(fake)
        await tour.choosePlace(.cloud)?.value
        #expect(tour.cloud == .unavailable)
        try save("8-unavailable", draw(ModelsScene()))

        // 9 — «Готово», the model still coming down.
        tour.startForTesting(OnboardingTour(step: .done, path: .full))
        try save("9-done-downloading", draw(DoneScene(modelStatus: .downloading(0.4)), wait: 1.2))
        try save("9-done-ready", draw(DoneScene(modelStatus: .ready), wait: 1.2))
    }
}
