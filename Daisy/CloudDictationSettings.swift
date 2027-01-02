// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudDictationSettings.swift
//  Daisy
//
//  Settings → AI → «Подписка Daisy»: the «Cloud dictation» switch, under
//  cloud transcription, with a consent sheet of its own (Egor,
//  19.12.2026). Shown only to a signed-in subscriber whose account the
//  server says has it (CloudDictation.swift).
//
//  As there, the words name no company and no country: what leaves the
//  Mac and why is said here, who receives it is in the privacy policy.
//  The strings share the CloudTranscription table.
//
//  The switch is the only control (Egor, 24.12.2026). Off: the stream of
//  a dictation in the air closes and this Mac takes it; nothing of a
//  dictation is kept on the server, so there is nothing to delete. The
//  yes stays with the account: the iPhone keyboard goes by the same one.
//

import DaisyCore
import SwiftUI

struct CloudDictationRows: View {
    @Bindable private var store: DaisyAccountStore
    private var cloud: CloudDictation { .shared }
    @State private var asking: Asking?
    @State private var busy = false
    @State private var error: String?

    struct Asking: Identifiable {
        let version: String
        var id: String { version }
    }

    init(store: DaisyAccountStore) {
        self.store = store
    }

    private var subscribed: Bool { store.isSignedIn && store.subscription?.active == true }

    var body: some View {
        if cloud.isAvailable, subscribed {
            Toggle(isOn: Binding(get: { cloud.isEnabled }, set: { $0 ? turnOn() : (cloud.isEnabled = false) })) {
                Text(CloudCopy.text("Cloud dictation"))
                Text(CloudCopy.text("Dictation is recognized on a server as you speak. When the network is slow, this Mac does it. Comes with the Daisy Subscription"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(CloudCopy.withPolicyLink("Dictation audio is not kept on the server"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(busy)
            .task { _ = await cloud.refresh() }
            .sheet(item: $asking) { asking in
                CloudDictationConsentSheet(
                    agree: {
                        self.asking = nil
                        run { try await cloud.agree(to: asking.version) }
                    },
                    decline: { self.asking = nil })
            }
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.daisyWarning)
                    .fixedSize(horizontal: false, vertical: true)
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

/// The yes to sending the microphone out of the Mac while dictating.
struct CloudDictationConsentSheet: View {
    let agree: () -> Void
    let decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(CloudCopy.text("Send dictation audio to the cloud?"))
                .font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                Text(CloudCopy.text("While you hold the dictation key, the microphone audio goes to our speech recognition partner"))
                Text(CloudCopy.text("It is used only to turn your speech into text and is not kept after"))
                Text(CloudCopy.text("When the network is slow, this Mac recognizes the dictation itself"))
                Text(CloudCopy.text("You can stop this in Settings at any time"))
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

/// Turns CloudDictation on from a menu's choice: the yes to the current
/// policy is asked once and recorded on the server, and without an answer
/// from the server nothing changes. No row of its own (Egor 02.01.2027:
/// the cloud is a choice in the model's menu, not a switch beside it).
struct CloudDictationTurnOn: View {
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
            .task { _ = await CloudDictation.shared.refresh() }
            .onChange(of: request) { _, wanted in
                guard wanted else { return }
                request = false
                turnOn()
            }
            .sheet(item: $asking) { asking in
                CloudDictationConsentSheet(
                    agree: {
                        self.asking = nil
                        Task {
                            do {
                                try await CloudDictation.shared.agree(to: asking.version)
                            } catch {
                                self.error = CloudCopy.text("The server didn't answer. Try again")
                            }
                        }
                    },
                    decline: {
                        self.asking = nil
                    })
            }
    }

    private func turnOn() {
        error = nil
        Task {
            guard let consent = await CloudDictation.shared.refresh() else {
                error = CloudCopy.text("The server didn't answer. Try again")
                return
            }
            if consent.current {
                CloudDictation.shared.isEnabled = true
            } else {
                asking = Asking(version: consent.version)
            }
        }
    }
}
