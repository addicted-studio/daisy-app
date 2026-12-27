// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  OnboardingTourView.swift
//  Daisy
//
//  The first-run tour's window (Onboarding 2.0): one scene per step,
//  centred, a rounded heading and a line or two — the approved
//  prototype's `.scene`s. The script and every side effect live in
//  `OnboardingTourController`; this file draws the window and the one
//  piece of AppKit the tour needs beyond the bubble, the flower that
//  flies from the window to the widget on step 3.
//
//  While Daisy speaks from the widget (steps 3, 6, 7) the window steps
//  aside — a touch smaller and fainter, as in the prototype — so the eye
//  goes to the widget.
//

import AppKit
import SwiftUI

struct OnboardingTourView: View {
    @Bindable var session: RecordingSession
    @Bindable var settings: AppSettings
    @Bindable private var tour = OnboardingTourController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topTrailing) {
            scene
                .id(tour.tour.step)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scaleEffect(stepsAside ? 0.96 : 1)
                .opacity(stepsAside ? 0.92 : 1)
            if showsSkipTour {
                Button(OnboardingCopy.text(.skipTour)) { tour.skipTour() }
                    .buttonStyle(DaisyButtonStyle(tone: .quiet, shape: .capsule))
                    .controlSize(.small)
                    .padding(.top, 14)
                    .padding(.trailing, 16)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: tour.tour.step)
        .animation(reduceMotion ? nil : .spring(duration: 0.6), value: stepsAside)
        .background(Color.daisyBgPrimary)
        .onAppear { tour.attach(settings: settings, session: session) }
        // The plans' trial, for «В облаке» on step 8: read early, so the
        // card has it by then; again there if this one failed.
        .task(id: tour.tour.step == .models) {
            if !TestHost.isActive { await PlanTrial.shared.refresh() }
        }
        .onChange(of: session.isDictating) { _, listening in tour.setListening(listening) }
        .onChange(of: settings.dictationHotkey) { _, _ in tour.refreshBubble() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            SystemPermissions.shared.refresh()
        }
    }

    /// Daisy speaks from the widget; the window gives her the stage.
    private var stepsAside: Bool {
        switch tour.tour.step {
        case .widget, .daisyKey: true
        case .meeting:
            if case .showing = tour.meeting { false } else { true }
        default: false
        }
    }

    /// «Пропустить тур» in the corner of every step but the first (which
    /// has it beside «Поехали») and the last.
    private var showsSkipTour: Bool {
        tour.tour.step != .hello && tour.tour.step != .done
    }

    @ViewBuilder
    private var scene: some View {
        switch tour.tour.step {
        case .hello: HelloScene()
        case .you: YouScene(settings: settings)
        case .widget: WidgetScene()
        case .dictation: PracticeScene(session: session, settings: settings, isStyle: false)
        case .style: PracticeScene(session: session, settings: settings, isStyle: true)
        case .daisyKey: DaisyKeyScene(session: session)
        case .meeting: MeetingScene()
        case .models: ModelsScene()
        case .done: DoneScene()
        }
    }
}

// MARK: - Shared pieces

private struct TourHeading: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.daisyLargeTitle)
            .tracking(-0.7)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TourLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(Color.daisyTextSecondary)
            .multilineTextAlignment(.center)
            .lineSpacing(3)
            .frame(maxWidth: 420)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The centred column every scene sits in.
private struct SceneColumn<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 14) {
            content
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension ButtonStyle where Self == DaisyButtonStyle {
    static var tourPrimary: DaisyButtonStyle { DaisyButtonStyle(tone: .primary, shape: .capsule) }
    static var tourGhost: DaisyButtonStyle { DaisyButtonStyle(tone: .quiet, shape: .capsule) }
}

/// A choice card — the prototype's `.card`: bold title, a quiet line.
private struct TourCard: View {
    let title: String
    let detail: String
    var isPicked = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.daisyTextPrimary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.daisyTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .padding(14)
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .background(Color.daisyBgSidebar, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isPicked ? Color.daisyAccent : Color.daisyDivider, lineWidth: isPicked ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }
}

/// One permission the step needs, with the one line that says why.
private struct TourPermissionRow: View {
    let icon: String
    let why: String
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Color.daisyAccent)
                .frame(width: 22)
            Text(why)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if isBusy {
                ProgressView().controlSize(.small)
            } else {
                Button(OnboardingCopy.text(.allow), action: action)
                    .buttonStyle(.tourPrimary)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 460)
        .background(Color.daisyBgSidebar, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.daisyDivider, lineWidth: 1))
    }
}

// MARK: - 1 Hello

/// Not private, as `ModelsScene` and `DoneScene`: the look tests draw them
/// (OnboardingTourLookTests).
struct HelloScene: View {
    @State private var shown = false
    @State private var leaving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SceneColumn {
            TourBloom(size: 84)
                .scaleEffect(leaving ? 0.2 : 1)
                .opacity(leaving ? 0 : 1)
                .padding(.bottom, 6)
            VStack(spacing: 10) {
                Text(OnboardingCopy.text(.helloTitle))
                    .font(.daisyDisplay(size: 30))
                    .tracking(-0.8)
                    .rising(shown, delay: 0)
                TourLine(text: OnboardingCopy.text(.helloLine))
                    .rising(shown, delay: 0.8)
            }
            HStack(spacing: 10) {
                Button(OnboardingCopy.text(.go)) {
                    // One move per press: a double click mustn't skip «Ты».
                    guard !leaving else { return }
                    withAnimation(reduceMotion ? nil : .easeIn(duration: 0.35)) { leaving = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 350))
                        OnboardingTourController.shared.next()
                    }
                }
                .buttonStyle(.tourPrimary)
                .keyboardShortcut(.defaultAction)
                Button(OnboardingCopy.text(.skipTour)) {
                    OnboardingTourController.shared.skipTour()
                }
                .buttonStyle(.tourGhost)
            }
            .padding(.top, 8)
        }
        .onAppear { shown = true }
    }
}

private extension View {
    /// The prototype's line-by-line `rise`: up 6 pt and in, after a delay.
    func rising(_ shown: Bool, delay: Double) -> some View {
        modifier(Rising(shown: shown, delay: delay))
    }
}

private struct Rising: ViewModifier {
    let shown: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.5).delay(delay), value: shown)
    }
}

/// The Daisy mark opening petal by petal (the prototype's `.bloom`): eight
/// petals of the widget's shape grow out one after another around the
/// brand-amber core.
struct TourBloom: View {
    let size: CGFloat
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let count = 8

    var body: some View {
        let length = size * 0.278
        let width = size * DaisyPetalShape.boxWidth / 100
        let core = size * 0.21
        let gap = size * 0.037
        ZStack {
            ForEach(0..<Self.count, id: \.self) { i in
                DaisyPetalShape()
                    .fill(Color.daisyTextPrimary)
                    .frame(width: width, height: length)
                    .scaleEffect(open || reduceMotion ? 1 : 0, anchor: .bottom)
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.6).delay(0.05 * Double(i + 1)), value: open)
                    .offset(y: -(core / 2 + length / 2 + gap))
                    .rotationEffect(.degrees(Double(i) * 360 / Double(Self.count)))
            }
            Circle()
                .fill(Color.daisyAccent)
                .frame(width: core, height: core)
        }
        .frame(width: size, height: size)
        .onAppear { open = true }
        .accessibilityHidden(true)
    }
}

// MARK: - 2 You

private struct YouScene: View {
    @Bindable var settings: AppSettings
    @State private var picked: OnboardingTour.Path?

    var body: some View {
        SceneColumn {
            TourHeading(text: OnboardingCopy.text(.youTitle))
            TextField(OnboardingCopy.text(.youPlaceholder), text: $settings.userDisplayName)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
                .padding(.bottom, 10)
            TourLine(text: OnboardingCopy.text(.youPurpose))
            HStack(alignment: .top, spacing: 12) {
                TourCard(title: OnboardingCopy.text(.youFullTitle),
                         detail: OnboardingCopy.text(.youFullDetail),
                         isPicked: picked == .full) { pick(.full) }
                TourCard(title: OnboardingCopy.text(.youDictationTitle),
                         detail: OnboardingCopy.text(.youDictationDetail),
                         isPicked: picked == .dictationOnly) { pick(.dictationOnly) }
            }
            .frame(maxWidth: 460)
        }
    }

    /// The card lights up, then the tour moves on (the prototype's 350 ms).
    private func pick(_ path: OnboardingTour.Path) {
        guard picked == nil else { return }
        picked = path
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            OnboardingTourController.shared.choosePath(path)
        }
    }
}

// MARK: - 3 Widget

private struct WidgetScene: View {
    var body: some View {
        SceneColumn {
            TourHeading(text: OnboardingCopy.text(.widgetTitle))
            TourLine(text: OnboardingCopy.text(.widgetLine))
        }
    }
}

// MARK: - 4 Dictation, 5 Style

/// The practice field and the key: dictation (4) asks for anything, style
/// (5) gives a passage to read. The real pipeline fills the field —
/// `DictationPaste.practiceSink` hands the text over.
private struct PracticeScene: View {
    @Bindable var session: RecordingSession
    @Bindable var settings: AppSettings
    let isStyle: Bool
    @Bindable private var tour = OnboardingTourController.shared
    @FocusState private var focused: Bool

    var body: some View {
        SceneColumn {
            TourHeading(text: OnboardingCopy.text(isStyle ? .styleTitle : .dictationTitle))
            if isStyle {
                // Plain, a size up — a text to read, not a warning (Egor 24.10).
                Text(OnboardingCopy.text(.stylePassage))
                    .font(.system(size: 17))
                    .lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            practiceField
            if isStyle {
                styleCounter
            }
            HStack(spacing: 16) {
                WhatsNewKeycaps(caps: WhatsNewKeycaps.caps(for: tour.dictationKey), down: session.isDictating)
                if !isStyle { keyPicker }
            }
            .padding(.top, 4)
            ModelProgressLine()
        }
        .onAppear { focused = true }
    }

    private var practiceField: some View {
        TextEditor(text: $tour.practiceText)
            .font(.system(size: 15))
            .scrollContentBackground(.hidden)
            .focused($focused)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 110, maxHeight: 150)
            .background(Color.daisyBgSidebar, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.daisyDivider, lineWidth: 1))
            .overlay(alignment: .topLeading) {
                if tour.practiceText.isEmpty {
                    Text(isStyle ? OnboardingCopy.stylePlaceholder(tour.dictationKey)
                                 : OnboardingCopy.text(.dictationPlaceholder))
                        .font(.system(size: 15))
                        .foregroundStyle(Color.daisyTextTertiary)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
    }

    /// «27 / 300 слов до профиля стиля» and the bar under it.
    private var styleCounter: some View {
        let progress = TourHooks.styleProgress(tour.styleLocale)
        let fraction = progress.threshold > 0 ? min(1, Double(progress.words) / Double(progress.threshold)) : 0
        return VStack(spacing: 6) {
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .tint(Color.daisyAccent)
            Text(OnboardingCopy.styleCounter(words: progress.words, threshold: progress.threshold))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Color.daisyTextSecondary)
        }
    }

    /// fn / right ⌘ / right ⌥ / ⌃Space, bound to the real setting.
    private var keyPicker: some View {
        var options = OnboardingCopy.dictationKeys
        if settings.dictationHotkey.keyCode != nil,
           !options.contains(where: { $0.choice == settings.dictationHotkey }) {
            options.append((settings.dictationHotkey, settings.dictationHotkey.displayLabel))
        }
        return Picker(selection: $settings.dictationHotkey) {
            ForEach(options, id: \.choice) { option in
                Text(option.name).tag(option.choice)
            }
        } label: {
            Text(OnboardingCopy.text(.dictationKeyLabel))
        }
        .pickerStyle(.menu)
        .fixedSize()
    }
}

/// Under the practice field while the standard model is still on its way:
/// a dictation started now waits for it, and this says how long.
private struct ModelProgressLine: View {
    @Bindable private var whisper = WhisperEngine.shared
    @Bindable private var tour = OnboardingTourController.shared

    var body: some View {
        // The download that began at launch, or on «Ты» — the same one.
        switch tour.modelStatus {
        case .downloading(let progress):
            line(Text("\(Int(progress * Double(whisper.activeModelSizeMB))) / \(whisper.activeModelSizeMB) MB"))
        case .preparing(let stage) where !whisper.isReady:
            line(Text(stage))
        default:
            EmptyView()
        }
    }

    private func line(_ text: Text) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            text
        }
        .font(.caption)
        .foregroundStyle(Color.daisyTextSecondary)
    }
}

// MARK: - 6 Daisy key

private struct DaisyKeyScene: View {
    @Bindable var session: RecordingSession
    @Bindable private var tour = OnboardingTourController.shared
    @Bindable private var permissions = SystemPermissions.shared

    var body: some View {
        SceneColumn {
            TourHeading(text: OnboardingCopy.text(.daisyKeyTitle))
            TourLine(text: OnboardingCopy.text(.daisyKeyLine))
            WhatsNewKeycaps(caps: WhatsNewKeycaps.caps(for: tour.daisyKey), down: session.isDictating)
                .padding(.top, 6)
            if permissions.accessibility != .granted {
                TourPermissionRow(icon: "keyboard",
                                  why: OnboardingCopy.text(.daisyKeyAccessWhy),
                                  isBusy: false) {
                    tour.requestAccessibilityAgain()
                }
                .padding(.top, 8)
            }
        }
    }
}

// MARK: - 7 Meeting

private struct MeetingScene: View {
    @Bindable private var tour = OnboardingTourController.shared
    @Bindable private var store = SessionStore.shared

    var body: some View {
        if case .showing(let id) = tour.meeting {
            shown(id)
        } else {
            SceneColumn {
                TourHeading(text: OnboardingCopy.text(.meetingTitle))
                TourLine(text: OnboardingCopy.text(.meetingLine))
                if tour.needsMeetingAccess {
                    TourPermissionRow(icon: "speaker.wave.2",
                                      why: OnboardingCopy.text(.meetingAccessWhy),
                                      isBusy: tour.isAskingMeetingAccess) {
                        tour.askMeetingAccess()
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    TourCard(title: OnboardingCopy.text(.meetingDemoTitle),
                             detail: OnboardingCopy.text(.meetingDemoDetail)) { tour.showDemo() }
                    TourCard(title: OnboardingCopy.text(.meetingSelfTitle),
                             detail: OnboardingCopy.text(.meetingSelfDetail)) { tour.recordMeeting() }
                }
                .frame(maxWidth: 460)
                .disabled(tour.meeting != .choosing)
            }
        }
    }

    /// The meeting itself — the demo, or the person's own 20 seconds —
    /// as the Library shows it, with «Дальше» under it.
    @ViewBuilder
    private func shown(_ id: String?) -> some View {
        VStack(spacing: 0) {
            if let id, let stored = store.sessions.first(where: { $0.id == id }) {
                SessionDetailView(initialSession: stored)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SceneColumn {
                    TourHeading(text: OnboardingCopy.text(.meetingTitle))
                }
            }
            Divider()
            HStack {
                Spacer()
                Button(OnboardingCopy.text(.next)) { tour.next() }
                    .buttonStyle(.tourPrimary)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
    }
}

// MARK: - 8 Where to transcribe

/// «Где расшифровывать?» (Egor 27.12): two cards, a click picks and moves
/// on. «В облаке» leads to the one consent (a subscriber) or to the
/// subscription (anyone else) — `OnboardingTourController.choosePlace`.
struct ModelsScene: View {
    @Bindable private var tour = OnboardingTourController.shared

    var body: some View {
        switch tour.cloud {
        case .choosing:
            PlaceChoiceScene()
        case .checking:
            SceneColumn {
                TourHeading(text: OnboardingCopy.text(.placeTitle))
                ProgressView().controlSize(.small)
            }
        case .consent(let features):
            CloudConsentScene(features: features)
        case .subscription:
            CloudSubscribeScene()
        case .unavailable:
            SceneColumn {
                TourHeading(text: OnboardingCopy.text(.cloudUnavailableTitle))
                TourLine(text: OnboardingCopy.text(.cloudUnavailableLine))
                Button(OnboardingCopy.text(.next)) { tour.stayOnThisMac() }
                    .buttonStyle(.tourPrimary)
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 8)
            }
        }
    }
}

private struct PlaceChoiceScene: View {
    @Bindable private var tour = OnboardingTourController.shared
    @State private var picked: OnboardingTour.Place?

    var body: some View {
        let lowMemory = tour.cloudHooks.isLowMemory
        SceneColumn {
            TourHeading(text: OnboardingCopy.text(.placeTitle))
            TourLine(text: OnboardingCopy.text(lowMemory ? .placeLineLowMemory : .placeLine))
            HStack(alignment: .top, spacing: 12) {
                PlaceCard(title: OnboardingCopy.text(.placeMacTitle),
                          badge: nil,
                          pros: [OnboardingCopy.text(.placeMacStays), OnboardingCopy.text(.placeMacOffline)],
                          cons: [OnboardingCopy.text(lowMemory ? .placeMacLate : .placeMacLoad)],
                          price: OnboardingCopy.text(.placeMacPrice),
                          isPicked: picked == .thisMac) { pick(.thisMac) }
                PlaceCard(title: OnboardingCopy.text(.placeCloudTitle),
                          badge: lowMemory ? OnboardingCopy.text(.placeCloudAdvised) : nil,
                          pros: [OnboardingCopy.text(.placeCloudAnyMac),
                                 OnboardingCopy.text(lowMemory ? .placeCloudFaster : .placeCloudNoLoad)],
                          cons: [OnboardingCopy.text(.placeCloudLeaves), OnboardingCopy.text(.placeCloudOnline)],
                          trial: tour.cloudHooks.trialDays().map(SubscriptionTrialCopy.days),
                          price: tour.cloudHooks.trialDays() == nil
                              ? OnboardingCopy.placeCloudPrice(tour.cloudHooks.planPrice())
                              : OnboardingCopy.placeCloudPriceAfterTrial(tour.cloudHooks.planPrice()),
                          isPicked: picked == .cloud) { pick(.cloud) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
            // «Пропустить» is this Mac: nothing leaves it unasked.
            Button(OnboardingCopy.text(.skipStep)) { pick(.thisMac) }
                .buttonStyle(.tourGhost)
                .padding(.top, 6)
        }
    }

    /// The card lights up, then the tour moves on (as on «Ты»).
    private func pick(_ place: OnboardingTour.Place) {
        guard picked == nil else { return }
        picked = place
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            OnboardingTourController.shared.choosePlace(place)
        }
    }
}

/// A card of «Где расшифровывать?»: `TourCard`'s look, with what speaks
/// for the place, what against, and what it costs.
private struct PlaceCard: View {
    let title: String
    let badge: String?
    let pros: [String]
    let cons: [String]
    /// «Пробный период 3 дня», above the price, when there is one to offer.
    var trial: String?
    let price: String
    var isPicked = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.daisyTextPrimary)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.daisyAccent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .overlay(Capsule().strokeBorder(Color.daisyAccent, lineWidth: 1))
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(pros, id: \.self) { row("plus", $0, Color.daisyTextPrimary) }
                    ForEach(cons, id: \.self) { row("minus", $0, Color.daisyTextSecondary) }
                }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 2) {
                    if let trial {
                        Text(trial)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.daisyTextPrimary)
                    }
                    Text(price)
                        .font(.caption)
                        .foregroundStyle(Color.daisyTextSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .background(Color.daisyBgSidebar, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isPicked ? Color.daisyAccent : Color.daisyDivider, lineWidth: isPicked ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func row(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.daisyTextSecondary)
                .frame(width: 10)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// «Отправлять звук в облако?»: one yes for meetings and dictation. The
/// words are `TourCloudCopy.consentLines`; who receives the audio is in
/// the policy the screen links to.
private struct CloudConsentScene: View {
    let features: Set<TourCloudFeature>
    @Bindable private var tour = OnboardingTourController.shared

    var body: some View {
        SceneColumn {
            TourHeading(text: OnboardingCopy.text(.cloudConsentTitle))
            VStack(alignment: .leading, spacing: 8) {
                ForEach(TourCloudCopy.consentLines(features), id: \.self) { line in
                    Text(line)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: 460, alignment: .leading)
            .background(Color.daisyBgSidebar, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.daisyDivider, lineWidth: 1))
            TourLine(text: CloudCopy.text("You can stop this in Settings at any time"))
            Link(CloudCopy.text("Privacy policy"), destination: CloudTranscriptionClient.policyURL)
                .font(.callout)
            if let error = tour.cloudError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.daisyWarningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(CloudCopy.text("Not now")) { tour.declineCloud() }
                    .buttonStyle(.tourGhost)
                Button(CloudCopy.text("Send audio")) { tour.agreeToCloud() }
                    .buttonStyle(.tourPrimary)
                if tour.isAgreeingToCloud { ProgressView().controlSize(.small) }
            }
            .disabled(tour.isAgreeingToCloud)
            .padding(.top, 8)
        }
    }
}

/// «Облако входит в Подписку Daisy», for someone not signed in or without
/// the subscription. «Оформить подписку» is the paywall's own way in
/// (`WhatsNewPurchase`): the question about sending text, signing in, the
/// payment page in the browser. Then the tour goes on and this Mac
/// transcribes; the consent comes once the payment is seen (`CloudIntent`).
private struct CloudSubscribeScene: View {
    @Bindable private var tour = OnboardingTourController.shared
    @Bindable private var store = DaisyAccountStore.shared
    @State private var purchase = WhatsNewPurchase()

    private let plan = DaisyAccountStore.Plan.month

    var body: some View {
        SceneColumn {
            TourHeading(text: OnboardingCopy.text(.cloudSubscribeTitle))
            TourLine(text: OnboardingCopy.cloudSubscribeLine(tour.cloudHooks.priceLine()))
            if let error = purchase.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.daisyWarningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(OnboardingCopy.text(.cloudSubscribeStay)) { tour.stayOnThisMac() }
                    .buttonStyle(.tourGhost)
                Button(String(localized: "daisySubscription.subscribe", defaultValue: "Subscribe")) {
                    follow(purchase.subscribe(plan: plan, store: store, openSettings: {}))
                }
                .buttonStyle(.tourPrimary)
                if purchase.isWorking { ProgressView().controlSize(.small) }
            }
            .disabled(purchase.isWorking)
            .padding(.top, 8)
        }
        .onDisappear { purchase.cancel() }
        // What the click still needs is asked here, as in «What's New».
        .daisySendTextQuestion(isPresented: Binding(get: { purchase.step == .consent }, set: { _ in }),
                               onCancel: { purchase.dismissed(.consent) }) {
            follow(purchase.consentGiven(plan: plan, store: store, openSettings: {}))
        }
        .sheet(isPresented: Binding(get: { purchase.step == .signIn },
                                    set: { shown in if !shown { purchase.dismissed(.signIn) } })) {
            DaisySignInSheet(store: store, purpose: .subscribe) {
                follow(purchase.signedIn(plan: plan, store: store, openSettings: {}))
            }
        }
    }

    /// A click that ended with nothing more to ask and nothing failed: the
    /// payment page is open, or the account turned out to be subscribed.
    private func follow(_ click: Task<Void, Never>?) {
        guard let click else { return }
        Task { @MainActor in
            await click.value
            guard !Task.isCancelled, purchase.step == nil, purchase.error == nil else { return }
            tour.subscriptionStarted()
        }
    }
}

// MARK: - 9 Done

struct DoneScene: View {
    @Bindable private var tour = OnboardingTourController.shared
    /// For the look tests: the model's state to draw, in place of the real one.
    var modelStatus: TourModelStatus?

    var body: some View {
        SceneColumn {
            TourBloom(size: 84)
                .padding(.bottom, 6)
            TourHeading(text: OnboardingCopy.text(.doneTitle))
            TourLine(text: OnboardingCopy.doneLine(tour.daisyKey))
            DoneModelLine(status: modelStatus ?? tour.modelStatus)
            HStack(spacing: 10) {
                Button(OnboardingCopy.text(.doneOpen)) { tour.finish() }
                    .buttonStyle(.tourPrimary)
                    .keyboardShortcut(.defaultAction)
                Button(OnboardingCopy.text(.again)) { tour.restart() }
                    .buttonStyle(.tourGhost)
            }
            .padding(.top, 8)
            // Asked on the tour's last step (it stood on the models step).
            ImprovementConsentRow()
                .frame(maxWidth: 460)
                .padding(.top, 10)
        }
    }
}

/// Where the standard speech model is, in one line — what the models step
/// showed with a bar until 27.12. Nothing once it is ready. «Открыть
/// Daisy» never waits for it: the rest comes down in the background and
/// the first recording waits (`OnboardingTourController.finishModels`).
private struct DoneModelLine: View {
    let status: TourModelStatus
    @Bindable private var tour = OnboardingTourController.shared
    @Bindable private var whisper = WhisperEngine.shared

    var body: some View {
        switch status {
        case .downloading(let progress):
            progressLine(OnboardingCopy.doneModelDownloading(
                doneMB: Int(progress * Double(whisper.activeModelSizeMB)), totalMB: whisper.activeModelSizeMB))
        case .preparing(let stage) where !whisper.isReady:
            progressLine(stage)
        case .failed(let error):
            VStack(spacing: 6) {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.daisyWarningText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Button("Download and check") { tour.retryPreparation() }
                    .controlSize(.small)
            }
            .frame(maxWidth: 420)
        default:
            EmptyView()
        }
    }

    private func progressLine(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(Color.daisyTextSecondary)
    }
}
