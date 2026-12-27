// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LaunchModelDownloadTests.swift
//  DaisyTests
//
//  The standard model's download at a fresh install's launch (Egor 30.11):
//  when it starts and when it doesn't, that the tour reuses it instead of
//  starting a second one, and what the models step says about it. Nothing
//  here reaches the network, the real preferences or a real engine.
//

import Foundation
import Testing
@testable import Daisy

@Suite("Launch model download — the decision")
struct LaunchModelDownloadDecisionTests {
    private let wifi = NetworkPathKind(isSatisfied: true, isConstrained: false, isExpensive: false)

    private func decide(testHost: Bool = false, firstRunDone: Bool = false, onDisk: Bool = false,
                        path: NetworkPathKind? = nil) -> LaunchModelDownload.Decision {
        LaunchModelDownload.decide(isTestHost: testHost, hasShownFirstRun: firstRunDone,
                                   standardModelOnDisk: onDisk, path: path ?? wifi)
    }

    @Test("A fresh install without the model, on an ordinary network, starts")
    func freshInstallStarts() {
        #expect(decide() == .start)
    }

    @Test("A finished first run never starts it")
    func firstRunFinished() {
        #expect(decide(firstRunDone: true) == .skip(.firstRunFinished))
        #expect(decide(firstRunDone: true, onDisk: true) == .skip(.firstRunFinished))
    }

    @Test("The model already on disk: nothing to download")
    func modelOnDisk() {
        #expect(decide(onDisk: true) == .skip(.modelOnDisk))
    }

    @Test("Low Data Mode holds it back until the tour asks")
    func lowDataMode() {
        let constrained = NetworkPathKind(isSatisfied: true, isConstrained: true, isExpensive: false)
        #expect(decide(path: constrained) == .skip(.lowDataMode))
        let constrainedHotspot = NetworkPathKind(isSatisfied: true, isConstrained: true, isExpensive: true)
        #expect(decide(path: constrainedHotspot) == .skip(.lowDataMode))
    }

    @Test("A hotspot that isn't in Low Data Mode starts")
    func hotspotStarts() {
        #expect(decide(path: NetworkPathKind(isSatisfied: true, isConstrained: false, isExpensive: true)) == .start)
    }

    @Test("Offline: wait for the network")
    func offlineWaits() {
        #expect(decide(path: NetworkPathKind(isSatisfied: false, isConstrained: false, isExpensive: false)) == .waitForNetwork)
    }

    @Test("The test host never starts it, whatever else is true")
    func testHost() {
        #expect(decide(testHost: true) == .skip(.testHost))
        #expect(decide(testHost: true, firstRunDone: true, onDisk: true) == .skip(.testHost))
    }
}

@Suite("Launch model download — at launch")
@MainActor
struct LaunchModelDownloadBeginTests {
    /// A fake world: what `begin` asked, and how often it started.
    final class World {
        var firstRunDone = false
        var onDisk = false
        var path = NetworkPathKind(isSatisfied: true, isConstrained: false, isExpensive: false)
        var looked = 0
        var starts = 0
        var pendingOnline: (() -> Void)?

        func environment(testHost: Bool = false) -> LaunchModelDownload.Environment {
            LaunchModelDownload.Environment(
                isTestHost: testHost,
                hasShownFirstRun: { self.firstRunDone },
                standardModelOnDisk: { self.looked += 1; return self.onDisk },
                path: { self.looked += 1; return self.path },
                whenOnline: { self.pendingOnline = $0 },
                start: { self.starts += 1 })
        }
    }

    @Test("A fresh install starts the download once")
    func startsOnce() async {
        let world = World()
        #expect(await LaunchModelDownload.begin(world.environment()) == .start)
        #expect(world.starts == 1)
    }

    @Test("The test host looks at neither the disk nor the network, and starts nothing")
    func testHostTouchesNothing() async {
        let world = World()
        #expect(await LaunchModelDownload.begin(world.environment(testHost: true)) == .skip(.testHost))
        #expect(world.looked == 0)
        #expect(world.starts == 0)
    }

    @Test("A finished first run: no download, nothing looked at")
    func existingInstall() async {
        let world = World()
        world.firstRunDone = true
        #expect(await LaunchModelDownload.begin(world.environment()) == .skip(.firstRunFinished))
        #expect(world.looked == 0)
        #expect(world.starts == 0)
    }

    @Test("The model on disk, or Low Data Mode: nothing starts")
    func heldBack() async {
        let onDisk = World()
        onDisk.onDisk = true
        #expect(await LaunchModelDownload.begin(onDisk.environment()) == .skip(.modelOnDisk))
        let lowData = World()
        lowData.path = NetworkPathKind(isSatisfied: true, isConstrained: true, isExpensive: false)
        #expect(await LaunchModelDownload.begin(lowData.environment()) == .skip(.lowDataMode))
        #expect(onDisk.starts + lowData.starts == 0)
    }

    @Test("Offline at launch: starts once the network is back")
    func offlineThenOnline() async throws {
        let world = World()
        world.path = NetworkPathKind(isSatisfied: false, isConstrained: false, isExpensive: false)
        #expect(await LaunchModelDownload.begin(world.environment()) == .waitForNetwork)
        #expect(world.starts == 0)
        let online = try #require(world.pendingOnline)
        world.path = NetworkPathKind(isSatisfied: true, isConstrained: false, isExpensive: false)
        online()
        for _ in 0..<200 where world.starts == 0 { await Task.yield() }
        #expect(world.starts == 1)
    }

    @Test("Offline, and the first run finished before the network came: nothing")
    func offlineThenFinished() async {
        let world = World()
        world.path = NetworkPathKind(isSatisfied: false, isConstrained: false, isExpensive: false)
        await LaunchModelDownload.begin(world.environment())
        world.firstRunDone = true
        world.path = NetworkPathKind(isSatisfied: true, isConstrained: false, isExpensive: false)
        world.pendingOnline?()
        for _ in 0..<50 { await Task.yield() }
        #expect(world.starts == 0)
    }
}

/// The tour's model work with nothing real behind it: a preparation that
/// waits until the test lets it go, and counts of what was asked.
@MainActor
final class FakeTourModels {
    var firstRunDone = false
    var ready = false
    /// What a preparation leaves: ready, or short of it (failed, stepped aside).
    var readyAfterPreparing = true
    var speakersOn = true
    var meetingsRunHere = true
    var recordedMeetings = false
    var prepares = 0
    var preparesEnded = 0
    var speakerFetches = 0
    var backgroundCompletes = 0
    private var gateOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Holds the speaker fetch until `releaseSpeakerFetch`.
    var holdsSpeakerFetch = false
    private var speakerWaiter: CheckedContinuation<Void, Never>?

    func releaseSpeakerFetch() {
        holdsSpeakerFetch = false
        speakerWaiter?.resume()
        speakerWaiter = nil
    }

    func open() {
        gateOpen = true
        for waiter in waiting { waiter.resume() }
        waiting.removeAll()
    }

    var hooks: TourModelHooks {
        TourModelHooks(
            hasShownFirstRun: { self.firstRunDone },
            chooseStandardModel: {},
            isReady: { _ in self.ready },
            prepare: { _, _ in
                self.prepares += 1
                if !self.gateOpen { await withCheckedContinuation { self.waiting.append($0) } }
                self.ready = self.readyAfterPreparing
                self.preparesEnded += 1
            },
            meetingsRunHere: meetingsRunHere,
            speakersOn: { self.speakersOn },
            hasRecordedMeetings: { self.recordedMeetings },
            fetchSpeakerFiles: {
                self.speakerFetches += 1
                if self.holdsSpeakerFetch { await withCheckedContinuation { self.speakerWaiter = $0 } }
                return true
            },
            completeInBackground: { self.backgroundCompletes += 1 })
    }
}

/// Lets queued main-actor work run.
@MainActor
func settle(_ rounds: Int = 50) async {
    for _ in 0..<rounds { await Task.yield() }
}

@Suite("Launch model download — one owner")
@MainActor
struct LaunchModelDownloadOwnerTests {
    private let scratch = ScratchDefaults("LaunchModelDownloadOwner")

    private func tour(_ defaults: UserDefaults? = nil) -> OnboardingTourController {
        OnboardingTourController.forTesting(defaults: defaults ?? scratch.make(), isTestHost: false)
    }

    @Test("The tour reuses the launch download: attach, «Ты» and the models step start nothing new")
    func tourReusesLaunchDownload() async {
        let models = FakeTourModels()
        let tour = tour()
        tour.startLaunchDownload(models: models.hooks)
        await settle()
        #expect(models.prepares == 1)
        #expect(tour.attachTour(models: models.hooks))
        tour.next()                       // «Ты»
        tour.choosePath(.full)
        tour.modelsStepEntered()
        await settle()
        #expect(models.prepares == 1)
        models.open()
        await settle()
        #expect(models.preparesEnded == 1)
        #expect(tour.modelsReady)
    }

    @Test("Launch and a resumed tour in the same turn: one preparation")
    func sameTurn() async {
        let defaults = scratch.make()
        OnboardingTour(step: .widget, path: .full).save(to: defaults)
        let models = FakeTourModels()
        let tour = tour(defaults)
        tour.startLaunchDownload(models: models.hooks)
        #expect(tour.attachTour(models: models.hooks))
        await settle()
        #expect(models.prepares == 1)
        models.open()
    }

    @Test("A model already ready when the step comes: nothing prepared again")
    func readyNeedsNoWait() async {
        let models = FakeTourModels()
        models.open()
        let tour = tour()
        tour.startLaunchDownload(models: models.hooks)
        await settle()
        #expect(models.prepares == 1)
        #expect(models.ready)             // the launch download left it ready
        #expect(tour.attachTour(models: models.hooks))
        for _ in 0..<7 { tour.next() }    // to the models step on the full path
        #expect(tour.tour.step == .models)
        tour.modelsStepEntered()
        await settle()
        // The step is the choice of where to transcribe now (27.12): the
        // model's readiness no longer finishes it.
        #expect(tour.modelsReady)
        #expect(!tour.tour.isStepDone)
        #expect(models.prepares == 1)
    }

    @Test("After a failure the models step tries again")
    func retryAfterFailure() async {
        let models = FakeTourModels()
        models.readyAfterPreparing = false
        models.open()
        let tour = tour()
        tour.startLaunchDownload(models: models.hooks)
        await settle()
        #expect(!tour.modelsReady)
        models.readyAfterPreparing = true
        tour.retryPreparation()
        await settle()
        #expect(models.prepares == 2)
        #expect(tour.modelsReady)
    }

    @Test("A finished first run or the test host: nothing starts")
    func nothingForFinishedOrTestHost() async {
        let finished = FakeTourModels()
        finished.firstRunDone = true
        let tour = tour()
        tour.startLaunchDownload(models: finished.hooks)
        #expect(!tour.attachTour(models: finished.hooks))
        let hosted = FakeTourModels()
        let testHost = OnboardingTourController.forTesting(defaults: scratch.make())
        testHost.startLaunchDownload(models: hosted.hooks)
        #expect(!testHost.attachTour(models: hosted.hooks))
        await settle()
        #expect(finished.prepares + hosted.prepares == 0)
    }
}

@Suite("Launch model download — finishing the tour")
@MainActor
struct TourFinishModelsTests {
    private let scratch = ScratchDefaults("TourFinishModels")

    private func started(_ models: FakeTourModels) async -> OnboardingTourController {
        let tour = OnboardingTourController.forTesting(defaults: scratch.make(), isTestHost: false)
        tour.startLaunchDownload(models: models.hooks)
        await settle()
        return tour
    }

    @Test("Finished while the model is still coming, and it ends short (a recording): finishes in the background")
    func finishedDuringPreparation() async {
        let models = FakeTourModels()
        models.readyAfterPreparing = false
        let tour = await started(models)
        tour.finishModels()
        #expect(models.backgroundCompletes == 0)
        models.open()
        await settle()
        #expect(models.backgroundCompletes == 1)
    }

    @Test("Finished while it's coming, and it ends ready: nothing more")
    func finishedDuringPreparationReady() async {
        let models = FakeTourModels()
        let tour = await started(models)
        tour.finishModels()
        models.open()
        await settle()
        #expect(models.backgroundCompletes == 0)
    }

    @Test("Finished with nothing running and the model not ready: finishes in the background at once")
    func finishedNotReady() async {
        let models = FakeTourModels()
        models.readyAfterPreparing = false
        models.open()
        let tour = await started(models)
        tour.finishModels()
        #expect(models.backgroundCompletes == 1)
    }

    @Test("Finished during the speaker models' fetch: the model's own completion isn't held back by it")
    func speakerFetchDoesNotHoldFinish() async {
        let models = FakeTourModels()
        models.recordedMeetings = true
        models.holdsSpeakerFetch = true
        models.open()
        let tour = await started(models)
        #expect(models.speakerFetches == 1)          // under way, and held
        models.ready = false                         // the model went (unloaded under pressure, say)
        tour.finishModels()
        #expect(models.backgroundCompletes == 1)     // at once, not after the fetch
        models.releaseSpeakerFetch()
        await settle()
        #expect(models.backgroundCompletes == 1)
    }
}

@Suite("Launch model download — the speaker models")
@MainActor
struct TourSpeakerFilesTests {
    private let scratch = ScratchDefaults("TourSpeakerFiles")

    @Test("The rule: first run, meetings here, speakers on, model ready, and meetings wanted")
    func rule() {
        func wants(first: Bool = true, here: Bool = true, on: Bool = true, ready: Bool = true,
                   path: OnboardingTour.Path? = .full, recorded: Bool = false) -> Bool {
            OnboardingTourController.wantsSpeakerFiles(isFirstRunTour: first, meetingsRunHere: here, speakersOn: on,
                                                       modelReady: ready, path: path, hasRecordedMeetings: recorded)
        }
        #expect(wants())
        #expect(!wants(path: .dictationOnly))
        #expect(!wants(path: nil))
        #expect(wants(path: nil, recorded: true))
        #expect(!wants(first: false))        // a replay downloads nothing new
        #expect(!wants(here: false))         // an Intel Mac
        #expect(!wants(on: false))
        #expect(!wants(ready: false))        // the speech model first
    }

    private func launched(_ models: FakeTourModels) async -> OnboardingTourController {
        models.open()
        let tour = OnboardingTourController.forTesting(defaults: scratch.make(), isTestHost: false)
        tour.startLaunchDownload(models: models.hooks)
        await settle()
        #expect(tour.attachTour(models: models.hooks))
        tour.next()
        return tour
    }

    @Test("At launch the path is unknown: the speech model alone, the speaker models on «Встречи и диктовка»")
    func afterMeetingsPath() async {
        let models = FakeTourModels()
        let tour = await launched(models)
        #expect(models.speakerFetches == 0)
        tour.choosePath(.full)
        await settle()
        #expect(models.speakerFetches == 1)
        tour.fetchSpeakerFilesIfWanted()
        await settle()
        #expect(models.speakerFetches == 1)
    }

    @Test("«Только диктовка»: no speaker models")
    func dictationOnly() async {
        let models = FakeTourModels()
        let tour = await launched(models)
        tour.choosePath(.dictationOnly)
        await settle()
        #expect(models.speakerFetches == 0)
    }

    @Test("Meetings already recorded: the speaker models right after the speech model")
    func recordedMeetings() async {
        let models = FakeTourModels()
        models.recordedMeetings = true
        models.open()
        let tour = OnboardingTourController.forTesting(defaults: scratch.make(), isTestHost: false)
        tour.startLaunchDownload(models: models.hooks)
        await settle()
        #expect(models.speakerFetches == 1)
    }
}

@Suite("Launch model download — what the models step says")
struct TourModelStatusTests {
    @Test("Downloading: the progress, from a preparation begun at launch or on «Ты»")
    func downloading() {
        #expect(TourModelStatus(ready: false, isRunning: true, downloadProgress: 0.4,
                                stage: "Preparing speech recognition…", error: nil) == .downloading(0.4))
    }

    @Test("Downloaded and being checked: the stage")
    func preparing() {
        #expect(TourModelStatus(ready: false, isRunning: true, downloadProgress: nil,
                                stage: "Preparing speech detection…", error: nil) == .preparing("Preparing speech detection…"))
    }

    @Test("Ready: done, whatever else is left over")
    func ready() {
        #expect(TourModelStatus(ready: true, isRunning: false, downloadProgress: nil, stage: "", error: nil) == .ready)
        #expect(TourModelStatus(ready: true, isRunning: false, downloadProgress: nil, stage: "", error: "old") == .ready)
    }

    @Test("Failed: the reason, once — and the engine's own retry after a reconnect shows as a download")
    func failed() {
        #expect(TourModelStatus(ready: false, isRunning: false, downloadProgress: nil,
                                stage: "", error: "Not enough disk space") == .failed("Not enough disk space"))
        #expect(TourModelStatus(ready: false, isRunning: false, downloadProgress: 0.1,
                                stage: "", error: "You’re offline") == .downloading(0.1))
    }

    @Test("Nothing under way: waiting")
    func waiting() {
        #expect(TourModelStatus(ready: false, isRunning: false, downloadProgress: nil, stage: "", error: nil) == .waiting)
    }
}
