// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LaunchModelDownload.swift
//  Daisy
//
//  A fresh install starts downloading its standard speech model the moment
//  it is launched, before the person clicks anything (Egor 30.11: «человек
//  только запустил приложение, у него уже должна качаться модель»). Until
//  then it began only after the tour's second step, «Ты».
//
//  This only decides WHEN. The download is the tour's own preparation
//  (`OnboardingTourController.startLaunchDownload` → `runPreparation`), so
//  the tour's steps show it and reuse it: one owner, never a second copy.
//
//  Not at launch — the tour's existing start on «Ты» stays the fallback:
//   • the first run is finished (an existing install changes nothing);
//   • the standard model is already on disk;
//   • Low Data Mode is on: the person asked macOS to save data, so nothing
//     600 MB starts before they have said what Daisy is for;
//   • the test host, which runs the app on the real preferences.
//  A hotspot (expensive, not constrained) does start: the person installed
//  an app that says it needs the model, and nothing in Daisy treated an
//  expensive path differently before. Offline, it waits for the network.
//

import Foundation

enum LaunchModelDownload {
    nonisolated enum Decision: Equatable, Sendable {
        case start
        /// No network yet: decided again when it comes.
        case waitForNetwork
        case skip(SkipReason)
    }

    nonisolated enum SkipReason: Equatable, Sendable {
        case testHost
        case firstRunFinished
        case modelOnDisk
        case lowDataMode
    }

    nonisolated static func decide(isTestHost: Bool, hasShownFirstRun: Bool,
                                   standardModelOnDisk: Bool, path: NetworkPathKind) -> Decision {
        if isTestHost { return .skip(.testHost) }
        if hasShownFirstRun { return .skip(.firstRunFinished) }
        if standardModelOnDisk { return .skip(.modelOnDisk) }
        if path.isConstrained { return .skip(.lowDataMode) }
        if !path.isSatisfied { return .waitForNetwork }
        return .start
    }

    /// What `begin` reads and does — swapped in the tests, which must touch
    /// neither the network nor the real preferences.
    struct Environment {
        var isTestHost: Bool
        var hasShownFirstRun: () -> Bool
        var standardModelOnDisk: () async -> Bool
        var path: () async -> NetworkPathKind
        /// Runs the action once, when the network is back.
        var whenOnline: (@escaping () -> Void) -> Void
        var start: () -> Void
    }

    static func live(settings: AppSettings) -> Environment {
        Environment(
            isTestHost: TestHost.isActive,
            hasShownFirstRun: { [weak settings] in settings?.hasShownFirstRun ?? true },
            standardModelOnDisk: { await standardModelOnDisk() },
            path: { await NetworkMonitor.shared.currentPath() },
            whenOnline: { action in NetworkMonitor.shared.runWhenOnline(id: "launch.modelDownload", action) },
            start: { [weak settings] in
                guard let settings else { return }
                OnboardingTourController.shared.startLaunchDownload(settings: settings)
            })
    }

    /// Called once at launch. Returns at once for the test host and for a
    /// finished first run, before the disk or the network is looked at.
    @discardableResult
    static func begin(_ environment: Environment) async -> Decision {
        if environment.isTestHost { return .skip(.testHost) }
        if environment.hasShownFirstRun() { return .skip(.firstRunFinished) }
        let onDisk = await environment.standardModelOnDisk()
        let path = await environment.path()
        // Read again: the first run can't finish in these moments, but the
        // answer is the one `start` acts on.
        let decision = decide(isTestHost: false, hasShownFirstRun: environment.hasShownFirstRun(),
                              standardModelOnDisk: onDisk, path: path)
        switch decision {
        case .start:
            environment.start()
        case .waitForNetwork:
            environment.whenOnline {
                Task { await begin(environment) }
            }
        case .skip:
            break
        }
        return decision
    }

    /// The model the tour prepares on this Mac is complete on disk: Whisper's
    /// standard model, or Faster (Parakeet) on an Intel Mac, where Whisper
    /// doesn't run (`WhisperEngine.runsOnThisMac`). A few file reads, off
    /// the main actor all the same — it runs while the app comes up.
    @concurrent
    nonisolated static func standardModelOnDisk() async -> Bool {
        WhisperEngine.runsOnThisMac
            ? WhisperEngine.cachedModelFolder(variant: WhisperEngine.defaultModelID) != nil
            : ParakeetEngine.hasCompleteModel()
    }
}
