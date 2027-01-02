// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudPermissions.swift
//  Daisy
//
//  The cloud yeses given along the way, in one place on Privacy (Egor,
//  02.01.2027: «разрешения на отправку в облако перенесём в настройки
//  приватности, а то они разбросаны по всем настройкам»): the Daisy
//  key's commands per provider, the dictation fixes per provider and
//  address, and reading template examples. Each with a way to take it
//  back (backlog 34 research: a consent that can't be withdrawn isn't
//  one). Until 02.01.2027 each list sat with what asked for it:
//  Shortcuts → Daisy key, Dictation, AI.
//
//  The section is always there, so a link to it has a row to land on;
//  with no yes given it says so.
//

import SwiftUI

struct CloudPermissionsSection: View {
    /// UserDefaults isn't observed: a revoke bumps this to redraw.
    @State private var tick = 0

    var body: some View {
        let _ = tick
        let keyProviders = DaisyKeyController.cloudAllowedProviders
        // Every yes stored, also one for a provider that isn't chosen
        // now, or for an address the provider doesn't have now: it comes
        // back into force when the setting does, so it has to be seen,
        // and revocable, before that.
        let dictation = DictationCleanupConsent().grants()
        let reading = UserDefaults.standard.bool(forKey: MeetingTemplatePass.cloudReadingKey)
        let nothing = keyProviders.isEmpty && dictation.isEmpty && !reading

        Section {
            VStack(alignment: .leading, spacing: 6) {
                if nothing {
                    Text("Nothing yet. Daisy asks before the first send")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(keyProviders, id: \.self) { provider in
                    row(String(localized: "Daisy key commands — \(provider.shortName)")) {
                        DaisyKeyController.revokeCloud(provider)
                    }
                }
                ForEach(dictation, id: \.kind) { grant in
                    // A yes for dictation is for an address too, where
                    // the provider has one of its own: named with it.
                    row(String(localized: "Dictation fixes — \(grant.displayName)")) {
                        DictationCleanupConsent().revoke(grant.kind)
                    }
                }
                if reading {
                    row(String(localized: "Reading template examples")) {
                        UserDefaults.standard.removeObject(forKey: MeetingTemplatePass.cloudReadingKey)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsRow(.cloudGrants)
        } header: {
            Text("Allowed to send to the cloud")
        } footer: {
            if !nothing {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Revoked, Daisy asks again the next time.")
                    // For dictation nothing is asked the next time: the
                    // text goes in as recognized, and the row in
                    // Dictation offers the yes again.
                    if !dictation.isEmpty {
                        Text("After a revoke, dictation is inserted as recognized until you allow sending again")
                    }
                }
            }
        }
    }

    private func row(_ title: String, revoke: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(.callout)
            Spacer()
            Button("Revoke") {
                revoke()
                tick += 1
            }
            .controlSize(.small)
        }
    }
}
