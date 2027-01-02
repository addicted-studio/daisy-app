// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudTranscriptionSettings.swift
//  Daisy
//
//  Settings → AI → «Подписка Daisy»: the «Cloud transcription» switch, the
//  minutes left this month (until SubscriptionUsage.swift's block shows them), the consent sheet and the one-time offer on a
//  Mac with 8 GB (Egor, 19.12.2026). Shown only to a signed-in subscriber,
//  and only in a build that has the feature (CloudTranscription.swift).
//
//  The words name no company and no country (Egor 19.12): what leaves the
//  Mac and why is said here, who receives it is said in the privacy
//  policy the sheet links to. Its strings live in their own table,
//  CloudTranscription.xcstrings.
//
//  The switch is the only control (Egor, 24.12.2026: a second row with a
//  «Stop sending» button said the same thing twice). Off: nothing more is
//  sent from this Mac, and what it still has on the server is deleted
//  (CloudFinalPass.forgetServerAudio). The yes to the policy stays with
//  the account, so turning it back on asks nothing.
//

import DaisyCore
import SwiftUI

nonisolated enum CloudCopy {
    static func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "CloudTranscription")
    }

    /// A caption that ends in the link to the privacy policy: who receives
    /// the audio is said there, not here.
    static func withPolicyLink(_ key: String.LocalizationValue) -> AttributedString {
        var link = AttributedString(text("Privacy policy"))
        link.link = CloudTranscriptionClient.policyURL
        return AttributedString(text(key) + ". ") + link
    }
}

struct CloudTranscriptionRows: View {
    @Bindable private var store: DaisyAccountStore
    @State private var cloud: CloudTranscription
    @State private var asking: Asking?
    @State private var busy = false
    @State private var error: String?
    private let memory: UInt64
    /// False while «Использовано по подписке» shows the same month.
    private let showsMinutesLeft: Bool

    struct Asking: Identifiable {
        let version: String
        var id: String { version }
    }

    init(store: DaisyAccountStore = .shared, cloud: CloudTranscription = .shared,
         physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory, showsMinutesLeft: Bool = true) {
        self.store = store
        _cloud = State(initialValue: cloud)
        memory = physicalMemory
        self.showsMinutesLeft = showsMinutesLeft
    }

    private var subscribed: Bool { store.isSignedIn && store.subscription?.active == true }

    var body: some View {
        if cloud.isAvailable, subscribed {
            if CloudTranscriptionOffer.applies(physicalMemory: memory, available: true, subscribed: true,
                                               enabled: cloud.isEnabled, dismissed: cloud.offerDismissed) {
                offer
            }
            Toggle(isOn: Binding(get: { cloud.isEnabled }, set: { $0 ? turnOn() : (cloud.isEnabled = false) })) {
                Text(CloudCopy.text("Cloud transcription"))
                Text(CloudCopy.text("Meetings are transcribed on a server instead of this Mac. Comes with the Daisy Subscription"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(CloudCopy.withPolicyLink("When you turn this off, meeting audio is deleted from the server"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if showsMinutesLeft, cloud.isEnabled, let allowance = cloud.allowance {
                    Text(String(format: CloudCopy.text("%lld min left this month"), allowance.remainingMinutes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(busy)
            .task { _ = await cloud.refresh() }
            .sheet(item: $asking) { asking in
                CloudConsentSheet(
                    agree: {
                        self.asking = nil
                        run { try await cloud.agree(to: asking.version) }
                    },
                    decline: {
                        self.asking = nil
                        cloud.dismissOffer()
                    })
            }
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.daisyWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var offer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CloudCopy.text("This Mac has 8 GB of memory, so transcription takes a while. A server does it faster"))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(CloudCopy.text("Turn on")) { turnOn() }
                    .buttonStyle(.daisyPrimary)
                Button(CloudCopy.text("Not now")) { cloud.dismissOffer() }
                    .buttonStyle(.bordered)
            }
        }
    }

    /// On needs the yes to the current policy: asked once, recorded on the
    /// server. Without an answer from the server the switch stays off.
    private func turnOn() {
        error = nil
        busy = true
        Task {
            defer { busy = false }
            guard let consent = await cloud.refresh() else {
                error = CloudCopy.text("The server didn't answer. Try again")
                return
            }
            if consent.current {
                cloud.isEnabled = true
            } else {
                asking = Asking(version: consent.version)
            }
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        error = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                try await work()
            } catch {
                self.error = CloudCopy.text("The server didn't answer. Try again")
            }
        }
    }
}

/// The yes to sending meeting audio out of the Mac. Says what leaves, what
/// for and how long it is kept; who receives it is in the policy.
struct CloudConsentSheet: View {
    let agree: () -> Void
    let decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(CloudCopy.text("Send meeting audio to the cloud?"))
                .font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                Text(CloudCopy.text("The audio of a meeting goes to Daisy's cloud and on to our speech recognition partner"))
                Text(CloudCopy.text("It is used only to transcribe the meeting and is deleted right after"))
                Text(CloudCopy.text("Speakers are still told apart on this Mac"))
                Text(CloudCopy.text("You can stop this in Settings at any time. What is still on the server is deleted"))
            }
            .fixedSize(horizontal: false, vertical: true)
            Link(CloudCopy.text("Privacy policy"), destination: CloudTranscriptionClient.policyURL)
            HStack {
                Spacer()
                Button(CloudCopy.text("Not now"), role: .cancel, action: decline)
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Button(CloudCopy.text("Send audio"), action: agree)
                    .buttonStyle(.daisyPrimary)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

/// Turns CloudTranscription on from a menu's choice: the yes to the current
/// policy is asked once and recorded on the server, and without an answer
/// from the server nothing changes. No row of its own (Egor 02.01.2027:
/// the cloud is a choice in the model's menu, not a switch beside it).
struct CloudTranscriptionTurnOn: View {
    @Binding var request: Bool
    @Binding var error: String?
    @State private var asking: Asking?

    struct Asking: Identifiable {
        let version: String
        var id: String { version }
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .task { _ = await CloudTranscription.shared.refresh() }
            .onChange(of: request) { _, wanted in
                guard wanted else { return }
                request = false
                turnOn()
            }
            .sheet(item: $asking) { asking in
                CloudConsentSheet(
                    agree: {
                        self.asking = nil
                        Task {
                            do {
                                try await CloudTranscription.shared.agree(to: asking.version)
                            } catch {
                                self.error = CloudCopy.text("The server didn't answer. Try again")
                            }
                        }
                    },
                    decline: {
                        self.asking = nil
                        CloudTranscription.shared.dismissOffer()
                    })
            }
    }

    private func turnOn() {
        error = nil
        Task {
            guard let consent = await CloudTranscription.shared.refresh() else {
                error = CloudCopy.text("The server didn't answer. Try again")
                return
            }
            if consent.current {
                CloudTranscription.shared.isEnabled = true
            } else {
                asking = Asking(version: consent.version)
            }
        }
    }
}
