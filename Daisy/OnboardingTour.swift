// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  OnboardingTour.swift
//  Daisy
//
//  Onboarding 2.0 (Egor 23–24.10): the first run is a short tour in which
//  Daisy introduces herself and teaches by doing — nine steps, the order
//  and the words of the approved prototype (v3). The window shows the
//  scene (OnboardingTourView), Daisy speaks from the coach bubble beside
//  the widget (TourBubble), and every line comes from OnboardingCopy.
//
//  Three layers here:
//   • `OnboardingTour` — the pure state machine: which steps a path has,
//     what moves between them, which event finishes which step, and the
//     resume snapshot. Unit-tested without a screen.
//   • `TourHooks` — the three calls into the demo meeting and the style
//     samples (packages C and D), swappable for the tests.
//   • `OnboardingTourController` — the one live tour: side effects per
//     step (widget, permissions, hotkeys, the practice field, the models),
//     the bubble's script, and `finish()`, which keeps what FirstRunView's
//     did: `hasShownFirstRun`, «What's New» marked seen, the window grown
//     to the shell's floor.
//
//  Step 8 asks where to transcribe — this Mac or the cloud (Egor 27.12);
//  what stands behind its cloud branch is in OnboardingCloudChoice.swift.
//  The speech model it used to wait for comes down in the background.
//
//  Calendar, the processing plan, the summary provider and templates are
//  no longer asked here — they move to contextual tips (package E).
//

import AppKit
import Foundation
import os

// MARK: - State machine

nonisolated struct OnboardingTour: Equatable, Sendable {
    /// Flow order. Raw values are persisted (resume) — spelled out so a
    /// reorder never resumes onto a different step.
    enum Step: String, CaseIterable, Sendable {
        case hello
        case you
        case widget
        case dictation
        case style
        case daisyKey
        /// Full path only.
        case meeting
        /// «Где расшифровывать?» (Egor 27.12): this Mac or the cloud. Until
        /// then the step showed the standard model coming down, hence the
        /// name and the raw value — kept, so a tour saved on the old step
        /// resumes on the choice. The model still comes down in the
        /// background; «Готово» says where it is.
        case models
        case done
    }

    /// The pick on «Где расшифровывать?». «Пропустить» is `thisMac`.
    enum Place: String, Sendable {
        case thisMac
        case cloud
    }

    /// The pick on «Ты»: what Daisy is for. Not an app mode — it only
    /// decides whether the tour shows the meeting step.
    enum Path: String, Sendable {
        case full
        case dictationOnly
    }

    /// What the person did. Each finishes exactly one step, and only
    /// while that step is the current one.
    enum Event: Equatable, Sendable {
        /// The widget was dragged (`FloatingPanelController.widgetMoved`).
        case widgetMoved
        /// «Оставить здесь».
        case widgetKept
        /// A dictation landed in the practice field.
        case dictationLanded
        /// The passage was read into the practice field.
        case passageRead
        /// A Daisy-key note was saved.
        case noteSaved
        /// The demo or the person's own recording is on screen.
        case meetingShown
    }

    private(set) var step: Step
    private(set) var path: Path
    /// The current step's task is done: Daisy says her «done» line and
    /// «Дальше» appears. Reset on every move.
    private(set) var isStepDone = false

    init(step: Step = .hello, path: Path = .full) {
        self.step = step
        self.path = path
    }

    static func steps(for path: Path) -> [Step] {
        switch path {
        case .full: Step.allCases
        case .dictationOnly: Step.allCases.filter { $0 != .meeting }
        }
    }

    var steps: [Step] { Self.steps(for: path) }

    /// «4 из 9» — the place within this path.
    var number: Int { (steps.firstIndex(of: step) ?? 0) + 1 }
    var total: Int { steps.count }

    /// The step a given event finishes.
    static func step(finishedBy event: Event) -> Step {
        switch event {
        case .widgetMoved, .widgetKept: .widget
        case .dictationLanded: .dictation
        case .passageRead: .style
        case .noteSaved: .daisyKey
        case .meetingShown: .meeting
        }
    }

    /// The dictation and Daisy keys work from the dictation step on —
    /// before it nothing has explained them, and registering the fn
    /// monitor is what makes macOS ask for Input Monitoring.
    var keysLive: Bool {
        let all = Step.allCases
        return all.firstIndex(of: step)! >= all.firstIndex(of: .dictation)!
    }

    /// «Дальше», and «Пропустить» on a step — the same move: the next
    /// step of the path. Stays on `.done`, which only `finish` leaves.
    mutating func next() {
        let all = Step.allCases
        let position = all.firstIndex(of: step)!
        if let following = all[(position + 1)...].first(where: steps.contains) {
            step = following
        }
        isStepDone = false
    }

    /// A card on «Ты»: the path is set and the tour moves on.
    mutating func choosePath(_ path: Path) {
        guard step == .you else { return }
        self.path = path
        next()
    }

    /// A card on «Где расшифровывать?», or what its cloud branch ended in
    /// (the consent answered, «Остаться на этом Маке»): the tour moves on.
    /// What the pick turns on is the controller's (`choosePlace`).
    mutating func placeChosen() {
        guard step == .models else { return }
        next()
    }

    /// «Пропустить тур» — straight to «Готово» (the prototype's goTo(N)).
    mutating func skipTour() {
        step = .done
        isStepDone = false
    }

    /// True when the event finished the current step (it wasn't already
    /// done, and it belongs to this step). Anything else is ignored: a
    /// late drag of the widget doesn't finish the dictation step.
    @discardableResult
    mutating func handle(_ event: Event) -> Bool {
        guard !isStepDone, Self.step(finishedBy: event) == step else { return false }
        isStepDone = true
        return true
    }

    // MARK: Resume

    /// Where a resumed tour lands: the saved step if this path has it,
    /// else the nearest earlier one, else the start.
    static func resumeStep(savedRaw: String?, path: Path) -> Step {
        guard let savedRaw, let saved = Step(rawValue: savedRaw) else { return .hello }
        let steps = steps(for: path)
        if steps.contains(saved) { return saved }
        let all = Step.allCases
        let index = all.firstIndex(of: saved)!
        return all[..<index].last(where: steps.contains) ?? .hello
    }

    static func load(from defaults: UserDefaults) -> OnboardingTour {
        let path = Path(rawValue: defaults.string(forKey: AppSettings.k_tourPath) ?? "") ?? .full
        let step = resumeStep(savedRaw: defaults.string(forKey: AppSettings.k_tourStep), path: path)
        return OnboardingTour(step: step, path: path)
    }

    func save(to defaults: UserDefaults) {
        defaults.set(step.rawValue, forKey: AppSettings.k_tourStep)
        defaults.set(path.rawValue, forKey: AppSettings.k_tourPath)
    }

    static func clear(_ defaults: UserDefaults) {
        for key in [AppSettings.k_tourStep, AppSettings.k_tourPath, AppSettings.k_tourAccessibilityAsked] {
            defaults.removeObject(forKey: key)
        }
    }
}

// MARK: - The standard model's status

/// What the tour says about the standard model: one state at a time, from
/// the one preparation (`OnboardingTourController.preparation`) and the
/// engine downloading for it. Pure, so the tests read it without engines.
nonisolated enum TourModelStatus: Equatable, Sendable {
    /// Nothing under way: Low Data Mode held the launch back and «Ты» hasn't
    /// come yet, or a recording made the preparation step aside.
    case waiting
    case downloading(Double)
    /// Downloaded; being loaded and checked — the preparation's stage.
    case preparing(String)
    case ready
    /// Failed, with the reason; the step offers «Download and check».
    case failed(String)

    init(ready: Bool, isRunning: Bool, downloadProgress: Double?, stage: String, error: String?) {
        if ready {
            self = .ready
        } else if let downloadProgress {
            // Also the engine's own retry after a reconnect, with the
            // preparation's offline failure still on it.
            self = .downloading(downloadProgress)
        } else if isRunning {
            self = .preparing(stage)
        } else if let error {
            self = .failed(error)
        } else {
            self = .waiting
        }
    }
}

// MARK: - The model work the tour drives

/// What the tour's model work reads and does. In the app it comes from
/// `AppSettings` (`live`); the tests give fakes, as they can't make an
/// `AppSettings` (it lives on the real preferences).
struct TourModelHooks {
    var hasShownFirstRun: () -> Bool
    /// One standard model on everything (Egor 24.10), on the first run.
    var chooseStandardModel: () -> Void
    /// The standard model is prepared — `ModelPreparation.canFinish`.
    var isReady: (ModelPreparation) -> Bool
    var prepare: (ModelPreparation, _ userInitiated: Bool) async -> Void
    /// Meetings can be recorded here: not on an Intel Mac.
    var meetingsRunHere: Bool
    var speakersOn: () -> Bool
    var hasRecordedMeetings: () -> Bool
    /// True when the files are in place.
    var fetchSpeakerFiles: () async -> Bool
    var completeInBackground: () -> Void

    static func live(settings: AppSettings) -> TourModelHooks {
        TourModelHooks(
            hasShownFirstRun: { [weak settings] in settings?.hasShownFirstRun ?? true },
            chooseStandardModel: { [weak settings] in
                guard let settings else { return }
                // Dictation on the engine that shares the meeting model.
                WhisperEngine.shared.modelID = WhisperEngine.defaultModelID
                // An Intel Mac can't run Whisper (`runsOnThisMac`): Faster.
                settings.dictationEngine = WhisperEngine.runsOnThisMac ? .whisper : .parakeet
                settings.dictationUseNemotronLive = false
            },
            isReady: { [weak settings] preparation in
                guard let settings else { return false }
                // Prepared, or ready another way (the engine's own retry):
                // the models step follows the engines, not the last run.
                return preparation.canFinish(settings: settings, includeSpeakers: false)
                    || (!preparation.isRunning && ModelPreparation.enginesReady(settings: settings))
            },
            prepare: { [weak settings] preparation, userInitiated in
                guard let settings else { return }
                await preparation.prepare(settings: settings, includeSpeakers: false, userInitiated: userInitiated)
            },
            meetingsRunHere: WhisperEngine.runsOnThisMac,
            speakersOn: { [weak settings] in
                guard let settings else { return false }
                return settings.diarizeRemoteSpeakers || settings.diarizeMicrophone
            },
            hasRecordedMeetings: { SessionStore.shared.sessions.contains { $0.hasSystemAudio } },
            fetchSpeakerFiles: {
                // Not beside a recording: it loads what it needs on its own.
                guard !RecordingSession.isCapturingOrTranscribing, !SessionAudioProcessing.shared.isRunning else {
                    return false
                }
                if DiarizationEngine.shared.isAvailable { return true }
                do {
                    try await MacModelHosting.fetch(.diarizer)
                    return true
                } catch {
                    return false
                }
            },
            completeInBackground: { [weak settings] in
                guard let settings else { return }
                ModelPreparation.completeInBackground(settings: settings, includeSpeakers: false)
            })
    }
}

// MARK: - Hooks into the demo meeting and the style profile

/// The tour's three calls into work built alongside it (packages C and
/// D, merged 24.10): the demo meeting and the style samples. Swappable so
/// the tests can run the tour without a Library or a corpus.
@MainActor
enum TourHooks {
    /// Installs the bundled demo meeting in the given language ("ru", "en")
    /// and returns its session id (`StoredSession.ID`), or nil when it
    /// could not be written (`DemoSession.install` logs why).
    static var installDemoMeeting: @MainActor (String) async -> String? = { locale in
        let id = await DemoSession.install(locale: locale)
        return id.isEmpty ? nil : id
    }

    /// The dictation step's text, in the person's own words, and the
    /// dictation locale ("ru-RU", "en", "auto"). `appendTourSample` finds
    /// the same words `DictationPaste` already put in the corpus and only
    /// tags them — nothing is counted twice.
    static var styleSample: @MainActor (String, String) -> Void = { text, locale in
        VoiceProfileStore.shared.appendTourSample(text, locale: locale)
    }

    /// The counter on the style step: words so far toward a style profile
    /// for that locale, and the threshold. Read in a view body, so it
    /// updates live through the store's observation.
    static var styleProgress: @MainActor (String) -> (words: Int, threshold: Int) = { locale in
        VoiceProfileStore.shared.progress(locale: locale)
    }
}

// MARK: - The live tour

@MainActor @Observable
final class OnboardingTourController {
    static let shared = OnboardingTourController()

    /// The meeting step's own little flow.
    enum MeetingPhase: Equatable {
        case choosing
        /// «Запишу сам»: recording since this moment (nil while starting).
        case recording(since: Date?)
        /// Stopping, or installing the demo.
        case finishing
        /// The meeting to show in the window, when there is one.
        case showing(String?)
    }

    private(set) var tour = OnboardingTour()
    /// The tour owns the main window: first run, or a replay from Help /
    /// About. MainView branches on it with `hasShownFirstRun`.
    private(set) var isActive = false
    /// What the practice field holds on the dictation and style steps.
    var practiceText = ""
    /// A key is held and Daisy is listening — the bubble says «Слушаю…».
    private(set) var isListening = false
    private(set) var meeting: MeetingPhase = .choosing
    /// «Где расшифровывать?»: the two cards, or what «В облаке» led to.
    private(set) var cloud: TourCloudPhase = .choosing
    /// «Отправлять звук» is on its way to the server.
    private(set) var isAgreeingToCloud = false
    /// The words of an «Отправлять звук» that didn't go through.
    private(set) var cloudError: String?
    /// The account, the server and the switches behind the cloud branch —
    /// the app's own, or a test's.
    @ObservationIgnored var cloudHooks: TourCloudHooks = .live
    @ObservationIgnored private var cloudTask: Task<Void, Never>?
    private(set) var isAskingMeetingAccess = false
    /// The tour already fired the one-shot Accessibility prompt (macOS asks
    /// once; after that only System Settings helps). Persisted.
    private(set) var accessibilityAsked = false
    /// The ONE standard model (Egor 24.10 «одна стандартная на всё»). On a
    /// fresh install it starts at launch, before the tour's first click
    /// (`LaunchModelDownload`, Egor 30.11); otherwise — Low Data Mode, a
    /// resume — once the path is known. Dictation on step 4 waits for it;
    /// the models step shows where it is. Only `runPreparation` starts it.
    let preparation = ModelPreparation()
    /// The preparation `runPreparation` started, until it ends — set in the
    /// same turn, so a second start in that turn (the launch and a resumed
    /// tour, say) finds it before `preparation.isRunning` turns true.
    @ObservationIgnored private var preparationTask: Task<Void, Never>?
    /// The tour was finished while `preparationTask` ran: when it ends short
    /// of ready (it stepped aside for a recording, say), the model finishes
    /// in the background as after any other finish.
    @ObservationIgnored private var finishedDuringPreparation = false
    /// The speaker models' files, fetched apart from the preparation and
    /// after it: the tour's finish never waits on them.
    @ObservationIgnored private var speakerFilesTask: Task<Void, Never>?
    @ObservationIgnored private var speakerFilesDone = false
    /// What the model work reads and does — from `AppSettings` in the app,
    /// fakes in the tests. Set by `attach` or `startLaunchDownload`.
    @ObservationIgnored private var models: TourModelHooks?
    /// This is the first run's tour, not a replay: only it may download
    /// anything beyond what a replay always did (the speaker models).
    @ObservationIgnored private var isFirstRunTour = false
    /// «Ты» answered, or a resumed tour that had it: the path is known. A
    /// tour skipped before «Ты» never learns it.
    @ObservationIgnored private var isPathKnown = false
    /// The test host runs the app on the real preferences: no model work
    /// starts there. A parameter so the tests can run that work with fakes.
    @ObservationIgnored private let isTestHost: Bool

    @ObservationIgnored private weak var settings: AppSettings?
    @ObservationIgnored private weak var session: RecordingSession?
    @ObservationIgnored private var defaults: UserDefaults = .standard
    /// The step whose side effects have run — `enter` is idempotent.
    @ObservationIgnored private var enteredStep: OnboardingTour.Step?
    @ObservationIgnored private var keysApplied = false
    /// The widget switch before a replay turned it on — put back by
    /// `finish`: a tour shown again mustn't undo «hide the widget».
    @ObservationIgnored private var widgetEnabledBeforeReplay: Bool?
    /// The flower is flying to the widget; the bubble waits for it.
    @ObservationIgnored private var isFlying = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// A step's background work (the Accessibility watch, the meeting
    /// timer) — cancelled when the step is left.
    @ObservationIgnored private var stepTask: Task<Void, Never>?

    private let log = Logger(subsystem: "app.essazanov.Daisy", category: "OnboardingTour")

    private init(isTestHost: Bool = TestHost.isActive) {
        self.isTestHost = isTestHost
    }

    /// The keys are registered for the tour (ServiceWiring reads this
    /// beside `hasShownFirstRun`).
    var keysLive: Bool { isActive && tour.keysLive }

    /// Show the tour instead of the app's shell.
    static func showsTour(hasShownFirstRun: Bool, isActive: Bool) -> Bool {
        !hasShownFirstRun || isActive
    }

    // MARK: Start, restart, finish

    /// The tour's window appeared. On a first run this is the start (or
    /// the resume); on a replay `restart` already started it.
    func attach(settings: AppSettings, session: RecordingSession) {
        // The test host runs the app on real prefs: nothing starts by itself.
        guard !isTestHost else { return }
        self.settings = settings
        self.session = session
        guard attachTour(models: .live(settings: settings)) else { return }
        installObservers()
        enter()
    }

    /// The tour's side of `attach`, without a window: false when there is
    /// no tour to show (a finished first run, and no replay running).
    @discardableResult
    func attachTour(models: TourModelHooks) -> Bool {
        guard !isTestHost else { return false }
        self.models = models
        if !isActive {
            guard !models.hasShownFirstRun() else { return false }
            isFirstRunTour = true
            tour = OnboardingTour.load(from: defaults)
            accessibilityAsked = defaults.bool(forKey: AppSettings.k_tourAccessibilityAsked)
            isActive = true
            // Resumed past «Ты»: the path was answered, and the model was
            // on its way before the quit.
            if tour.step != .hello && tour.step != .you {
                isPathKnown = defaults.string(forKey: AppSettings.k_tourPath) != nil
                startPreparation()
            }
        }
        return true
    }

    /// «Пройти тур заново» (Help, About, the last screen): step 1 again.
    func restart(settings: AppSettings? = nil) {
        guard !TestHost.isActive else { return }
        // A Settings or About sheet left open would come back after it.
        AppNavigation.shared.closePanel()
        if let settings { self.settings = settings }
        if let entered = enteredStep { leave(entered) }
        enteredStep = nil
        if !isActive, let settings = self.settings, settings.hasShownFirstRun {
            widgetEnabledBeforeReplay = settings.floatingWidgetEnabled
        }
        if let settings = self.settings {
            if models == nil { models = .live(settings: settings) }
            isFirstRunTour = !settings.hasShownFirstRun
        }
        isPathKnown = false
        tour = OnboardingTour()
        practiceText = ""
        meeting = .choosing
        resetCloud()
        isListening = false
        isActive = true
        // The window shows the tour once MainView sees `isActive`; if the
        // tour is already on screen (the «Готово» screen), enter here.
        if self.settings != nil { enter() }
    }

    /// «Открыть Daisy». Today's effects of finishing onboarding, plus the
    /// tour's own clean-up.
    func finish() {
        guard isActive, !TestHost.isActive else { return }
        if let entered = enteredStep { leave(entered) }
        enteredStep = nil
        TourBubbleCenter.shared.hide()
        FloatingPanelController.shared?.setAttentionRing(false)
        showWidget()
        if let wasEnabled = widgetEnabledBeforeReplay {
            widgetEnabledBeforeReplay = nil
            settings?.floatingWidgetEnabled = wasEnabled
            FloatingPanelController.shared?.reevaluateVisibility()
        }
        finishModels()
        growWindowToShellFloor()
        // The path and the day outlive the tour: the tips after it read them.
        ContextTips.tourFinished(path: tour.path, defaults: defaults)
        OnboardingTour.clear(defaults)
        // FirstRunView's snapshot, from a build before the tour.
        for key in ["daisy.firstRun.resumeStep", "daisy.firstRun.resumePath",
                    "daisy.firstRun.accessibilityAsked", "daisy.firstRun.modelStepSeeded",
                    "daisy.preparation.started"] {
            defaults.removeObject(forKey: key)
        }
        // A fresh install learned all of it here; «What's New» is for an update.
        WhatsNew.markSeen()
        isActive = false
        practiceText = ""
        settings?.hasShownFirstRun = true
        // «В облаке» without a subscription, paid for while the tour was
        // still up: the consent is asked now, in the app's own window.
        CloudIntent.check()
    }

    /// The model's side of `finish`: skipped or not ready yet, the model
    /// finishes in the background, and the first recording waits for it. A
    /// preparation still running is left to end first — then, if it ended
    /// short of ready, the background one starts (`preparationEnded`).
    func finishModels() {
        guard !isTestHost, let models, !models.hasShownFirstRun() else { return }
        if preparationTask != nil || preparation.isRunning {
            finishedDuringPreparation = true
        } else if !models.isReady(preparation) {
            models.completeInBackground()
        }
    }

    // MARK: Moves

    func next() {
        tour.next()
        enter()
    }

    func skipTour() {
        tour.skipTour()
        enter()
    }

    func choosePath(_ path: OnboardingTour.Path) {
        // The card's 350 ms can lose to «Пропустить тур».
        guard isActive, tour.step == .you else { return }
        tour.choosePath(path)
        isPathKnown = true
        startPreparation()
        // The meetings path, with the model already there: the speaker
        // models now (otherwise after the model, `preparationEnded`).
        fetchSpeakerFilesIfWanted()
        enter()
    }

    // MARK: Where to transcribe

    /// A card on «Где расшифровывать?», or «Пропустить» (this Mac). This
    /// Mac: the tour moves on, and nothing is sent anywhere. The cloud: a
    /// subscriber is asked the one consent for meetings and dictation;
    /// anyone else is told the cloud comes with the subscription, and the
    /// wish is remembered (`CloudIntent`) so the consent is asked once the
    /// subscription is there. The task is the server being asked, for the
    /// tests to wait on.
    @discardableResult
    func choosePlace(_ place: OnboardingTour.Place) -> Task<Void, Never>? {
        // The card's 350 ms can lose to «Пропустить тур».
        guard isActive, tour.step == .models, cloud == .choosing else { return nil }
        switch place {
        case .thisMac:
            CloudIntent.setWanted(false, defaults: defaults)
            placeChosen()
            return nil
        case .cloud:
            guard cloudHooks.isSubscribed() else {
                CloudIntent.setWanted(true, defaults: defaults)
                cloud = .subscription
                return nil
            }
            return askCloudFeatures()
        }
    }

    /// What the server gives this subscriber: the consent for it, or — it
    /// gave nothing, or didn't answer — this Mac for now, the wish kept.
    private func askCloudFeatures() -> Task<Void, Never> {
        cloud = .checking
        cloudTask?.cancel()
        let hooks = cloudHooks
        let task = Task { [weak self] in
            let features = await hooks.available()
            guard let self, !Task.isCancelled, self.isActive, self.tour.step == .models,
                  self.cloud == .checking else { return }
            if features.isEmpty {
                CloudIntent.setWanted(true, defaults: self.defaults)
                self.cloud = .unavailable
            } else {
                self.cloud = .consent(features)
            }
        }
        cloudTask = task
        return task
    }

    /// «Отправлять звук»: both yeses go to the server and both switches
    /// turn on (`TourCloudHooks.agree`), then the tour moves on. Refused
    /// or unanswered, the screen stays and says so.
    @discardableResult
    func agreeToCloud() -> Task<Void, Never>? {
        guard isActive, tour.step == .models, case .consent(let features) = cloud, !isAgreeingToCloud else { return nil }
        isAgreeingToCloud = true
        cloudError = nil
        let hooks = cloudHooks
        return Task { [weak self] in
            let agreed = await hooks.agree(features)
            guard let self else { return }
            self.isAgreeingToCloud = false
            guard self.isActive, self.tour.step == .models, case .consent = self.cloud else { return }
            if agreed {
                CloudIntent.setWanted(false, defaults: self.defaults)
                self.placeChosen()
            } else {
                self.cloudError = CloudCopy.text("The server didn't answer. Try again")
            }
        }
    }

    /// «Не сейчас» on the consent: this Mac, and the question isn't kept
    /// for later — it was answered.
    func declineCloud() {
        guard isActive, tour.step == .models, case .consent = cloud, !isAgreeingToCloud else { return }
        CloudIntent.setWanted(false, defaults: defaults)
        placeChosen()
    }

    /// «Остаться на этом Маке», or «Дальше» when the cloud didn't answer:
    /// the tour goes on, this Mac transcribes, the wish stays remembered.
    func stayOnThisMac() {
        guard isActive, tour.step == .models, cloud == .subscription || cloud == .unavailable else { return }
        placeChosen()
    }

    /// «Оформить подписку» came to its end: the payment page is open in
    /// the browser (the tour goes on; the consent is asked once the
    /// payment is seen), or signing in showed a subscription that was
    /// there all along (the consent is asked now).
    @discardableResult
    func subscriptionStarted() -> Task<Void, Never>? {
        guard isActive, tour.step == .models, cloud == .subscription else { return nil }
        if cloudHooks.isSubscribed() { return askCloudFeatures() }
        placeChosen()
        return nil
    }

    private func placeChosen() {
        tour.placeChosen()
        enter()
    }

    private func resetCloud() {
        cloudTask?.cancel()
        cloudTask = nil
        cloud = .choosing
        cloudError = nil
    }

    func handle(_ event: OnboardingTour.Event) {
        guard isActive, tour.handle(event) else { return }
        if tour.step == .widget {
            FloatingPanelController.shared?.setAttentionRing(false)
        }
        refreshBubble()
    }

    /// The session started or stopped listening (a dictation or Daisy-key
    /// hold) — fed by the tour view.
    func setListening(_ on: Bool) {
        guard isListening != on else { return }
        isListening = on
        refreshBubble()
    }

    // MARK: Steps

    private func enter() {
        guard isActive, enteredStep != tour.step, !isTestHost, let settings else { return }
        if let previous = enteredStep { leave(previous) }
        enteredStep = tour.step
        if !settings.hasShownFirstRun { tour.save(to: defaults) }
        if tour.keysLive != keysApplied {
            keysApplied = tour.keysLive
            applyHotkeys()
        }
        switch tour.step {
        case .hello, .you:
            // The widget arrives on step 3, flying out of the window.
            FloatingPanelController.shared?.hide()
        case .widget:
            flyToWidget()
        case .dictation, .style:
            showWidget()
            practiceText = ""
            DictationPaste.shared.practiceSink = { [weak self] text in
                self?.practiceLanded(text) ?? false
            }
            // Someone else's words read aloud aren't the person's style
            // («стиль соберу из твоих настоящих диктовок»).
            DictationPaste.shared.practiceKeepsOutOfCorpus = tour.step == .style
        case .daisyKey:
            showWidget()
            askAccessibility()
        case .meeting:
            showWidget()
            meeting = .choosing
        case .models:
            showWidget()
            resetCloud()
            // As when this step showed the download: a model that failed
            // on the way here is tried again by itself.
            modelsStepEntered()
        case .done:
            showWidget()
        }
        refreshBubble()
    }

    private func leave(_ step: OnboardingTour.Step) {
        stepTask?.cancel()
        stepTask = nil
        switch step {
        case .widget:
            isFlying = false
            // A flight still in the air would land on a step that is over.
            TourFlight.cancel()
            FloatingPanelController.shared?.setAttentionRing(false)
            FloatingPanelController.shared?.widgetWindow?.alphaValue = 1
        case .dictation, .style:
            DictationPaste.shared.practiceSink = nil
            DictationPaste.shared.practiceKeepsOutOfCorpus = false
        case .meeting:
            // Left mid-recording («Пропустить тур»): the take is the
            // person's, saved like any other.
            if case .recording = meeting, let session, Self.isCapturing(session) {
                Task { await session.stop() }
            }
        case .models:
            cloudTask?.cancel()
            cloudTask = nil
        default:
            break
        }
        isListening = false
    }

    /// A dictation arrived while the practice field is on screen.
    private func practiceLanded(_ text: String) -> Bool {
        guard isActive, tour.step == .dictation || tour.step == .style else { return false }
        practiceText = practiceText.isEmpty ? text : practiceText + " " + text
        if tour.step == .dictation {
            TourHooks.styleSample(text, styleLocale)
            handle(.dictationLanded)
        } else {
            handle(.passageRead)
        }
        return true
    }

    // MARK: Widget

    private func showWidget() {
        settings?.floatingWidgetEnabled = true
        FloatingPanelController.shared?.reevaluateVisibility()
        FloatingPanelController.shared?.widgetWindow?.alphaValue = 1
    }

    /// Step 3: the flower flies from the window to the widget's place,
    /// the widget fades in, the ring starts, Daisy speaks.
    private func flyToWidget() {
        showWidget()
        let ringAndBubble = { [weak self] in
            guard let self, self.tour.step == .widget else { return }
            self.isFlying = false
            if !self.tour.isStepDone { FloatingPanelController.shared?.setAttentionRing(true) }
            self.refreshBubble()
        }
        guard let widget = FloatingPanelController.shared?.widgetWindow,
              let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) })
        else {
            ringAndBubble()
            return
        }
        isFlying = true
        widget.alphaValue = 0
        let from = NSRect(x: window.frame.midX - 28, y: window.frame.midY - 28, width: 56, height: 56)
        TourFlight.fly(from: from, to: widget.frame) { [weak self] in
            guard let self, self.tour.step == .widget else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                widget.animator().alphaValue = 1
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                ringAndBubble()
            }
        }
    }

    // MARK: Permissions

    /// Step 6: the Daisy key needs key-up events — Accessibility. Asked
    /// once on entering (the system prompt), then watched: once granted,
    /// the key is registered at once.
    private func askAccessibility() {
        guard !AXIsProcessTrusted() else { return }
        if !accessibilityAsked {
            accessibilityAsked = true
            defaults.set(true, forKey: AppSettings.k_tourAccessibilityAsked)
            SystemPermissions.shared.requestAccessibility()
        }
        stepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard AXIsProcessTrusted() else { continue }
                SystemPermissions.shared.refresh()
                self?.applyHotkeys()
                return
            }
        }
    }

    /// The Accessibility row's Allow / Open Settings.
    func requestAccessibilityAgain() {
        if accessibilityAsked {
            SystemPermissions.shared.openAccessibilitySettings()
        } else {
            askAccessibility()
        }
    }

    /// The meeting step's access: System Audio (the process tap, asked by
    /// listening for Daisy's own tone, as its sheet does) and Screen
    /// Recording — last, because its grant ends with «Quit & Reopen».
    var needsMeetingAccess: Bool {
        ProcessTapPermission.shouldAsk || SystemPermissions.shared.screenRecording != .granted
    }

    func askMeetingAccess() {
        guard !isAskingMeetingAccess else { return }
        isAskingMeetingAccess = true
        Task { [weak self] in
            if ProcessTapPermission.shouldAsk {
                let outcome = await ProcessTapPermission.probe(timeout: .seconds(90)) {
                    self?.tour.step != .meeting
                }
                ProcessTapPermission.record(outcome)
            }
            guard let self else { return }
            self.isAskingMeetingAccess = false
            // Left the step during the 90 s probe: no prompt on «Готово».
            guard self.isActive, self.tour.step == .meeting else { return }
            if SystemPermissions.shared.screenRecording != .granted {
                SystemPermissions.shared.requestScreenRecording()
            }
        }
    }

    // MARK: Meeting

    /// «Покажи на демо».
    func showDemo() {
        guard meeting == .choosing else { return }
        meeting = .finishing
        refreshBubble()
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        Task { [weak self] in
            let id = await TourHooks.installDemoMeeting(language)
            await SessionStore.shared.refresh()
            self?.meetingReady(id)
        }
    }

    /// «Запишу сам»: an ordinary meeting recording, stopped by a tap on
    /// the widget (which pauses it) or after 20 seconds.
    func recordMeeting() {
        guard meeting == .choosing, let session, Self.isIdle(session) else { return }
        meeting = .recording(since: nil)
        refreshBubble()
        stepTask = Task { [weak self] in
            await session.start()
            guard let self, !Task.isCancelled else {
                // The step was left while the recording was starting
                // («Пропустить тур»): `leave` couldn't stop what hadn't
                // started yet, so stop it here — saved like any take. A
                // start still in `.preparing` is waited out (up to 5 s),
                // in a task of its own: this one is cancelled, and its
                // sleeps would return at once.
                Task { @MainActor in
                    for _ in 0..<50 where session.status == .preparing {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    if session.status == .recording || session.status == .paused { await session.stop() }
                }
                return
            }
            guard Self.isCapturing(session) else {
                // Refused (a toast said why): back to the two cards.
                self.meeting = .choosing
                self.refreshBubble()
                return
            }
            let since = Date()
            self.meeting = .recording(since: since)
            self.refreshBubble()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self.refreshBubble()
                if Date().timeIntervalSince(since) >= Self.selfRecordingSeconds
                    || session.status == .paused
                    || !Self.isCapturing(session) { break }
            }
            guard !Task.isCancelled else { return }
            let id = session.sessionDirectory?.lastPathComponent
            self.meeting = .finishing
            self.refreshBubble()
            if Self.isCapturing(session) { await session.stop() }
            await SessionStore.shared.refresh()
            self.meetingReady(id)
        }
    }

    static let selfRecordingSeconds: TimeInterval = 20

    private func meetingReady(_ id: String?) {
        guard isActive, tour.step == .meeting else { return }
        meeting = .showing(id)
        handle(.meetingShown)
    }

    private static func isIdle(_ session: RecordingSession) -> Bool {
        switch session.status {
        case .idle, .finished, .failed: true
        default: false
        }
    }

    private static func isCapturing(_ session: RecordingSession) -> Bool {
        switch session.status {
        case .preparing, .recording, .paused: true
        default: false
        }
    }

    // MARK: Models

    /// A fresh install was launched (`LaunchModelDownload`): the standard
    /// model starts now, before the tour's first click, as the tour's own
    /// preparation — the steps show it and reuse it, never a second copy.
    func startLaunchDownload(settings: AppSettings) {
        if self.settings == nil { self.settings = settings }
        startLaunchDownload(models: .live(settings: settings))
    }

    func startLaunchDownload(models: TourModelHooks) {
        guard !isTestHost, !models.hasShownFirstRun() else { return }
        if self.models == nil { self.models = models }
        isFirstRunTour = true
        startPreparation()
    }

    /// The standard model for meetings and dictation with its speech
    /// detection (`prepare`); the speaker models follow it once the
    /// meetings path is known (`fetchSpeakerFilesIfWanted`). The faster
    /// engine, the larger model and the local summary model come later,
    /// when asked for. `userInitiated`: the person pressed the step's
    /// button. The launch, a resume and entering the step start the
    /// preparation without anyone asking, and that must not lift a hold on
    /// a model whose load was in flight when the last two runs crashed
    /// (`ModelLoadGuard`).
    private func startPreparation(userInitiated: Bool = false) {
        guard !isTestHost, let models else { return }
        if !models.hasShownFirstRun() { models.chooseStandardModel() }
        runPreparation(alreadyReady: models.isReady(preparation)) { preparation in
            await models.prepare(preparation, userInitiated)
        }
    }

    /// The one place the standard model's preparation starts. A preparation
    /// on its way — this one, started in this same turn, or the background
    /// one after «Skip for now» — is reused, never doubled; a model already
    /// ready starts nothing. True when it started `work`.
    @discardableResult
    func runPreparation(alreadyReady: Bool,
                        _ work: @escaping @MainActor (ModelPreparation) async -> Void) -> Bool {
        guard preparationTask == nil, !preparation.isRunning,
              ModelPreparation.activePreparations == 0, !alreadyReady else {
            return false
        }
        let preparation = preparation
        preparationTask = Task { [weak self] in
            await work(preparation)
            self?.preparationTask = nil
            self?.preparationEnded()
        }
        return true
    }

    private func preparationEnded() {
        if finishedDuringPreparation {
            finishedDuringPreparation = false
            if let models, !models.isReady(preparation) { models.completeInBackground() }
        }
        fetchSpeakerFilesIfWanted()
    }

    /// Whether the speaker models' files come down now: only on the first
    /// run's tour (a replay downloads nothing it didn't before), on a Mac
    /// that records meetings, with speakers on, after the standard model —
    /// and once the person is known to want meetings: the meetings path
    /// answered, or meetings already recorded. Unknown (before «Ты», or
    /// the tour skipped there): the meeting fetches them itself.
    nonisolated static func wantsSpeakerFiles(isFirstRunTour: Bool, meetingsRunHere: Bool, speakersOn: Bool,
                                              modelReady: Bool, path: OnboardingTour.Path?,
                                              hasRecordedMeetings: Bool) -> Bool {
        guard isFirstRunTour, meetingsRunHere, speakersOn, modelReady else { return false }
        return path == .full || hasRecordedMeetings
    }

    /// The speaker models' files — 14 MB, fetched, not loaded (a meeting
    /// loads them; loading them here would keep them in memory on a Mac
    /// that never records). Apart from the preparation, so finishing the
    /// tour never waits on them; a meeting's own diarizer load waits for
    /// this fetch instead of fetching beside it (`MacModelHosting.fetch`).
    func fetchSpeakerFilesIfWanted() {
        guard !isTestHost, let models, speakerFilesTask == nil, !speakerFilesDone,
              preparationTask == nil, !preparation.isRunning,
              Self.wantsSpeakerFiles(isFirstRunTour: isFirstRunTour, meetingsRunHere: models.meetingsRunHere,
                                     speakersOn: models.speakersOn(), modelReady: models.isReady(preparation),
                                     path: isPathKnown ? tour.path : nil,
                                     hasRecordedMeetings: models.hasRecordedMeetings()) else { return }
        speakerFilesTask = Task { [weak self] in
            let fetched = await models.fetchSpeakerFiles()
            self?.speakerFilesTask = nil
            if fetched { self?.speakerFilesDone = true }
        }
    }

    /// «Где расшифровывать?» came (the models step, until 27.12): the
    /// preparation begun at launch or on «Ты» goes on, a failed one is
    /// tried again by itself. Nothing waits for it here any more: it is
    /// needed whatever the pick (offline, the live transcript, speakers),
    /// «Готово» says where it is in one line, and `finish` hands what is
    /// left to the background (`finishModels`).
    func modelsStepEntered() { startPreparation() }

    /// «Скачать и проверить» on «Готово» after a failure.
    func retryPreparation() { startPreparation(userInitiated: true) }

    /// Where the standard model is, for the line under the practice field
    /// and the one on «Готово».
    var modelStatus: TourModelStatus {
        var progress: Double?
        if case .downloading(let fraction) = WhisperEngine.shared.state { progress = fraction }
        return TourModelStatus(ready: modelsReady, isRunning: preparation.isRunning,
                               downloadProgress: progress, stage: preparation.stage,
                               error: preparation.error)
    }

    var modelsReady: Bool {
        models?.isReady(preparation) ?? false
    }

    // MARK: Keys and locale

    /// The dictation key the copy names; fn when none is set.
    var dictationKey: HotkeyChoice {
        guard let key = settings?.dictationHotkey, key.keyCode != nil else { return .fn }
        return key
    }

    /// The Daisy key; ⌃⌥ when none is set.
    var daisyKey: HotkeyChoice {
        guard let key = settings?.voiceNoteHotkey, key.keyCode != nil else { return .ctrlOpt }
        return key
    }

    var styleLocale: String {
        guard let settings else { return "auto" }
        return settings.dictationLocale.isEmpty ? settings.defaultTranscriptionLocale : settings.dictationLocale
    }

    private func applyHotkeys() {
        guard let settings, let session else { return }
        ServiceWiring.applyAllHotkeys(settings: settings, session: session)
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: FloatingPanelController.widgetMoved, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(.widgetMoved) }
        })
        observers.append(center.addObserver(
            forName: DaisyKeyController.noteSaved, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(.noteSaved) }
        })
    }

    // MARK: The bubble

    func refreshBubble() {
        guard isActive, !TestHost.isActive, !isFlying else { return }
        if let content = bubbleContent() {
            TourBubbleCenter.shared.show(content)
        } else {
            TourBubbleCenter.shared.hide()
        }
    }

    /// What Daisy says beside the widget right now; nil on the steps that
    /// live in the window alone (1, 2, 8, 9).
    func bubbleContent() -> TourBubbleContent? {
        typealias Action = TourBubbleContent.Action
        let next = Action(title: OnboardingCopy.text(.next)) { [weak self] in self?.next() }
        let skip = Action(title: OnboardingCopy.text(.skipStep)) { [weak self] in self?.next() }
        func say(_ text: String, primary: Action? = nil, secondary: Action? = nil,
                 waiting: String? = nil, skip: Action? = nil) -> TourBubbleContent {
            TourBubbleContent(text: text, step: tour.number, total: tour.total,
                              primary: primary, secondary: secondary, waiting: waiting, skip: skip)
        }
        let done = tour.isStepDone
        switch tour.step {
        case .widget:
            if done { return say(OnboardingCopy.text(.widgetDone), primary: next) }
            let stay = Action(title: OnboardingCopy.text(.widgetStay)) { [weak self] in self?.handle(.widgetKept) }
            return say(OnboardingCopy.text(.widgetBubble), secondary: stay, skip: skip)
        case .dictation:
            if done { return say(OnboardingCopy.text(.dictationDone), primary: next) }
            if isListening { return say(OnboardingCopy.text(.listening)) }
            return say(OnboardingCopy.dictationBubble(dictationKey),
                       waiting: "", skip: skip)
        case .style:
            if done { return say(OnboardingCopy.text(.styleDone), primary: next) }
            if isListening { return say(OnboardingCopy.text(.listening)) }
            return say(OnboardingCopy.styleBubble(dictationKey),
                       waiting: "", skip: skip)
        case .daisyKey:
            if done { return say(OnboardingCopy.text(.daisyKeyDone), primary: next) }
            if isListening { return say(OnboardingCopy.text(.listening)) }
            return say(OnboardingCopy.daisyKeyBubble(daisyKey),
                       waiting: "", skip: skip)
        case .meeting:
            switch meeting {
            case .choosing:
                return say(OnboardingCopy.text(.meetingLine), skip: skip)
            case .recording(let since):
                let seconds = since.map { Int(Date().timeIntervalSince($0)) } ?? 0
                return say(OnboardingCopy.text(.meetingRecording),
                           waiting: String(format: "%d:%02d", seconds / 60, seconds % 60))
            case .finishing:
                return say(OnboardingCopy.text(.meetingRecording), waiting: "…")
            case .showing:
                // «Дальше» is in the window, under the meeting.
                return say(OnboardingCopy.text(.meetingDone))
            }
        case .hello, .you, .models, .done:
            return nil
        }
    }

    // MARK: Window

    /// The tour allows a narrower window than the shell (560 pt); grow it
    /// to the shell's floor before handing over, so AppKit doesn't snap
    /// it 300 pt in one frame (as FirstRunView did).
    private func growWindowToShellFloor() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        var frame = window.frame
        guard frame.width < MainWindowShellFloor.width || frame.height < MainWindowShellFloor.height else { return }
        // Keep the top edge (windows are y-up): grow right and down.
        let newWidth = max(frame.width, MainWindowShellFloor.width)
        let newHeight = max(frame.height, MainWindowShellFloor.height)
        frame.origin.y -= (newHeight - frame.height)
        frame.size = NSSize(width: newWidth, height: newHeight)
        if let screen = window.screen?.visibleFrame {
            frame.origin.x = max(min(frame.origin.x, screen.maxX - frame.width), screen.minX)
            frame.origin.y = max(min(frame.origin.y, screen.maxY - frame.height), screen.minY)
        }
        window.setFrame(frame, display: true, animate: true)
    }

    // MARK: Tests

    /// A tour on its own defaults, for tests: no window, no side effects.
    /// `isTestHost: false` runs the model work, on the hooks a test gives
    /// it (`attachTour`, `startLaunchDownload(models:)`).
    static func forTesting(defaults: UserDefaults, isTestHost: Bool = true) -> OnboardingTourController {
        let controller = OnboardingTourController(isTestHost: isTestHost)
        controller.defaults = defaults
        return controller
    }

    /// Tests drive the state without the window (`attach` needs one).
    func startForTesting(_ tour: OnboardingTour = OnboardingTour()) {
        self.tour = tour
        resetCloud()
        isActive = true
    }

    /// Puts back what `startForTesting` changed — for a test that had to
    /// use `shared` (the scenes read it): the test host is the real app.
    func stopForTesting() {
        resetCloud()
        cloudHooks = .live
        tour = OnboardingTour()
        isActive = false
    }
}
