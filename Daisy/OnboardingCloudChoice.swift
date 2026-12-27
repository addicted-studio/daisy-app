// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  OnboardingCloudChoice.swift
//  Daisy
//
//  «Где расшифровывать?» in the first-run tour (Egor, 27.12.2026): this Mac
//  or the cloud, asked once, where the tour used to show the speech model
//  coming down. The step and its moves are in OnboardingTour.swift, the
//  scenes in OnboardingTourView.swift. Here is what stands behind the cloud
//  branch:
//
//   • `TourCloudHooks` — the account, the server and the two switches
//     (cloud transcription of meetings, cloud dictation), swappable for
//     the tests, as `TourModelHooks` is.
//   • `CloudIntent` — «В облаке» picked by someone without the
//     subscription: remembered, and the same consent is asked once when
//     the subscription is there, in a sheet on the main window.
//
//  One yes covers both features, but the server keeps a consent for each,
//  with a version of its own: «Отправлять звук» gives both through the
//  calls Settings use (`CloudTranscription.agree`, `CloudDictation.agree`).
//  A feature the server doesn't give this account is neither named on the
//  consent nor turned on.
//
//  The words name no company and no country (Egor 19.12); who receives the
//  audio is in the privacy policy the consent links to.
//

import AppKit
import SwiftUI

/// What the one consent covers.
nonisolated enum TourCloudFeature: String, Hashable, Sendable {
    case meetings
    case dictation
}

/// «Где расшифровывать?» and what «В облаке» leads to.
nonisolated enum TourCloudPhase: Equatable, Sendable {
    /// The two cards.
    case choosing
    /// A subscriber picked the cloud: the server is asked what it gives.
    case checking
    /// «Отправлять звук в облако?», for the features the server gives.
    case consent(Set<TourCloudFeature>)
    /// Not signed in, or no subscription: «Облако входит в Подписку Daisy».
    case subscription
    /// A subscriber, and the server gave nothing or didn't answer.
    case unavailable
}

struct TourCloudHooks {
    /// A Mac with 8 GB (`LowMemoryMac`): the cards say what that means,
    /// and the cloud is the one advised.
    var isLowMemory: Bool
    /// Signed in, with a live subscription — as the rows of Settings ask.
    var isSubscribed: () -> Bool
    /// Asks the server now; the features this account has. Empty when it
    /// gives none or didn't answer.
    var available: () async -> Set<TourCloudFeature>
    /// The yes for each of these features, recorded on the server, and its
    /// switch on. False when any of them didn't go through.
    var agree: (Set<TourCloudFeature>) async -> Bool
    /// «Пробный период 3 дня, затем $7,99 в месяц» when the server offers
    /// this account the trial, else «$7,99 в месяц»: the days are the
    /// server's, the price is the plan's.
    var priceLine: () -> String

    static let live = TourCloudHooks(
        isLowMemory: LowMemoryMac.isActive,
        isSubscribed: {
            let store = DaisyAccountStore.shared
            return store.isSignedIn && store.subscription?.active == true
        },
        available: {
            var features: Set<TourCloudFeature> = []
            if await CloudTranscription.shared.refresh() != nil, CloudTranscription.shared.isAvailable {
                features.insert(.meetings)
            }
            if await CloudDictation.shared.refresh() != nil, CloudDictation.shared.isAvailable {
                features.insert(.dictation)
            }
            return features
        },
        agree: { features in
            var agreed = true
            if features.contains(.meetings) {
                let cloud = CloudTranscription.shared
                if let consent = await cloud.refresh() {
                    if consent.current {
                        cloud.isEnabled = true
                    } else {
                        do { try await cloud.agree(to: consent.version) } catch { agreed = false }
                    }
                } else {
                    agreed = false
                }
            }
            if features.contains(.dictation) {
                let cloud = CloudDictation.shared
                if let consent = await cloud.refresh() {
                    if consent.current {
                        cloud.isEnabled = true
                    } else {
                        do { try await cloud.agree(to: consent.version) } catch { agreed = false }
                    }
                } else {
                    agreed = false
                }
            }
            return agreed
        },
        priceLine: {
            let plan = DaisyAccountStore.Plan.month
            return SubscriptionTrial.offerLine(for: plan, status: DaisyAccountStore.shared.subscription) ?? plan.priceLine
        })
}

// MARK: - The consent's words

enum TourCloudCopy {
    /// What the consent says, a line per feature the server gives; that
    /// speakers stay on this Mac is about meetings only.
    static func consentLines(_ features: Set<TourCloudFeature>) -> [String] {
        var lines: [String] = []
        if features.contains(.meetings) { lines.append(OnboardingCopy.text(.cloudConsentMeetings)) }
        if features.contains(.dictation) { lines.append(OnboardingCopy.text(.cloudConsentDictation)) }
        if features.contains(.meetings) { lines.append(CloudCopy.text("Speakers are still told apart on this Mac")) }
        return lines
    }
}

// MARK: - The wish, kept until there is a subscription

/// «В облаке» picked in the tour without the subscription. The Mac goes on
/// transcribing itself; when the subscription shows up, the tour's consent
/// is asked once — never the switches turned on unasked.
enum CloudIntent {
    nonisolated static func isWanted(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: AppSettings.k_cloudWantedInTour)
    }

    nonisolated static func setWanted(_ wanted: Bool, defaults: UserDefaults = .standard) {
        if wanted {
            defaults.set(true, forKey: AppSettings.k_cloudWantedInTour)
        } else {
            defaults.removeObject(forKey: AppSettings.k_cloudWantedInTour)
        }
    }

    /// Whether to go and ask the server now: the wish is there, so is the
    /// subscription, and the tour is not on screen (it asks by itself).
    nonisolated static func shouldAsk(wanted: Bool, subscribed: Bool, tourShowing: Bool) -> Bool {
        wanted && subscribed && !tourShowing
    }

    private static var isChecking = false

    /// Called when the account or the subscription changed, and when the
    /// tour ends. Cheap when there is no wish.
    static func check(hooks: TourCloudHooks = .live, defaults: UserDefaults = .standard) {
        guard !TestHost.isActive, !isChecking else { return }
        func due() -> Bool {
            let tour = OnboardingTourController.shared
            let firstRunDone = RecordingSession.current?.settings.hasShownFirstRun ?? false
            return shouldAsk(wanted: isWanted(defaults: defaults), subscribed: hooks.isSubscribed(),
                             tourShowing: OnboardingTourController.showsTour(hasShownFirstRun: firstRunDone,
                                                                             isActive: tour.isActive))
        }
        guard due() else { return }
        isChecking = true
        Task { @MainActor in
            defer { isChecking = false }
            let features = await hooks.available()
            // Nothing from the server yet: the wish stays for the next change.
            guard !features.isEmpty, await SheetQueue.waitForNoPanel(), due(),
                  let window = AppNavigation.mainWindow, window.isVisible else { return }
            // Asked once: answered either way, or closed, it isn't asked again.
            setWanted(false, defaults: defaults)
            present(features, hooks: hooks, on: window)
        }
    }

    private static func present(_ features: Set<TourCloudFeature>, hooks: TourCloudHooks, on window: NSWindow) {
        let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let close = { [weak window, weak sheet] in
            guard let window, let sheet else { return }
            window.endSheet(sheet)
        }
        sheet.contentViewController = NSHostingController(
            rootView: CloudIntentConsentSheet(features: features, agree: hooks.agree, close: close))
        window.beginSheet(sheet)
    }
}

/// The tour's consent, asked later: the same words, as a sheet.
struct CloudIntentConsentSheet: View {
    let features: Set<TourCloudFeature>
    let agree: (Set<TourCloudFeature>) async -> Bool
    let close: () -> Void
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(OnboardingCopy.text(.cloudConsentTitle))
                .font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                ForEach(TourCloudCopy.consentLines(features), id: \.self) { line in
                    Text(line)
                }
                Text(CloudCopy.text("You can stop this in Settings at any time"))
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Link(CloudCopy.text("Privacy policy"), destination: CloudTranscriptionClient.policyURL)
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.daisyWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(CloudCopy.text("Not now"), role: .cancel, action: close)
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Button(CloudCopy.text("Send audio")) {
                    busy = true
                    error = nil
                    Task {
                        let agreed = await agree(features)
                        busy = false
                        if agreed { close() } else { error = CloudCopy.text("The server didn't answer. Try again") }
                    }
                }
                .buttonStyle(.daisyPrimary)
                .disabled(busy)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}
