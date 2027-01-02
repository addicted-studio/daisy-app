// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DaisySubscriptionSettings.swift
//  Daisy
//
//  Settings → AI → Provider «Подписка Daisy» (27.11, С-3): the account, the
//  subscription's state and the way to buy it on the website, and the
//  sign-in sheet. The same ways in, in the same order and words, as the
//  iPhone's SignInView: Apple, Google, an email code.
//
//  Never two purchases: with a live subscription — from the App Store on
//  the iPhone or from the website — there is no button to buy, only where
//  to manage it.
//

import AuthenticationServices
import SwiftUI
import struct DaisyCore.DaisySubscriptionStatus

struct DaisySubscriptionRows: View {
    @Bindable private var store: DaisyAccountStore
    @State private var showSignIn = false
    @State private var askDisclosure = false
    @State private var confirmDelete = false
    @State private var error: String?
    @State private var busy = false
    /// Called when the account or the subscription changed, so readiness is asked again.
    let changed: @MainActor () async -> Void

    /// `store`: the app's own account, or a test's.
    init(store: DaisyAccountStore = .shared, changed: @escaping @MainActor () async -> Void) {
        self.store = store
        self.changed = changed
    }

    var body: some View {
        // The sheet, the alerts and the refresh hang on one row: on a
        // Group they would be applied to every row of it.
        accountRow
            .settingsRow(.daisySubscription)
            .sheet(isPresented: $showSignIn) {
                DaisySignInSheet(store: store) {
                    showSignIn = false
                    Task { await changed() }
                }
            }
            // With this provider text goes through our server: said and
            // agreed to before the first sign-in. The sign-in sheet opens
            // only after the yes, here and in the paywall.
            .daisySendTextQuestion(isPresented: $askDisclosure) {
                store.acknowledgeCloudDisclosure()
                if !store.isSignedIn { showSignIn = true }
                Task { await changed() }
            }
            .confirmationDialog("Delete your Daisy account?", isPresented: $confirmDelete) {
                Button("Delete account", role: .destructive) { run { try await store.deleteAccount() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your email and ways to sign in are deleted from Daisy's server. A paid subscription isn't cancelled by this: cancel it where you bought it. Recordings on this Mac stay")
            }
            .task(id: store.isSignedIn) {
                guard store.isSignedIn else { return }
                await store.refreshAccount()
                await store.refreshSubscription()
                await changed()
            }
        if store.isSignedIn, !store.hasAcknowledgedCloudDisclosure {
            // Signed in, the yes not given (a session kept from before the
            // question existed): nothing is sent until it is.
            LabeledContent("Sending text") {
                Button("Confirm sending text…") { askDisclosure = true }
                    .buttonStyle(.daisyPrimary)
            }
        }
        if store.isSignedIn { subscriptionRows }
        if let error {
            Text(error)
                .font(.caption)
                .foregroundStyle(Color.daisyWarning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Account

    @ViewBuilder
    private var accountRow: some View {
        if let account = store.account, store.isSignedIn {
            LabeledContent("Daisy account") {
                HStack(spacing: 10) {
                    // Keyed: «Вход выполнен», not the shared «Подключено».
                    Text(account.email ?? String(localized: "daisyAccount.signedIn", defaultValue: "Signed in"))
                    Menu {
                        Button("Sign out") {
                            store.signOut()
                            Task { await changed() }
                        }
                        Button("Delete account…", role: .destructive) { confirmDelete = true }
                    } label: {
                        // Three dots and nothing else (Egor 02.01.2027):
                        // with the menu's own chevron beside them one
                        // menu read as two controls.
                        // In the same circle a menu's arrows sit in, so
                        // the two controls of the tab match.
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 20, height: 20)
                            .background(Color.primary.opacity(0.1), in: Circle())
                    }
                    // A plain button keeps the label as drawn; the
                    // borderless menu redraws it as a bare glyph.
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Account actions")
                }
            }
        } else {
            LabeledContent("Daisy account") {
                Button("Sign in") {
                    if store.hasAcknowledgedCloudDisclosure { showSignIn = true } else { askDisclosure = true }
                }
                .buttonStyle(.daisyPrimary)
            }
        }
    }

    // MARK: Subscription

    @ViewBuilder
    private var subscriptionRows: some View {
        if let status = store.subscription {
            if status.active {
                let source = status.primary
                // «Used on the subscription» is asked for from this row,
                // which is always there: a task on the block itself never
                // ran, the block being empty until the answer came (22.12).
                LabeledContent("Subscription") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(status.trial.map { SubscriptionTrialCopy.until($0.endsAt) }
                             ?? source.map(Self.activeLine) ?? String(localized: "Active"))
                        if source?.kind == .appStore {
                            Text("Bought on iPhone, managed in the App Store")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .task(id: "\(store.account?.id ?? "") \(status.trial == nil)") {
                    if store.isSignedIn, status.trial == nil { await SubscriptionUsageStore.shared.refresh() }
                }
                if let manage = source?.manageURL {
                    LabeledContent("") {
                        Button("Manage subscription") { NSWorkspace.shared.open(manage) }
                            .buttonStyle(.bordered)
                    }
                }
                // The cloud switches for meetings and dictation are the AI
                // tab's first two blocks since 02.01.2027.
                // What is used of the subscription and the limits (20.12);
                // on a trial, of the trial's own (21.12).
                if let trial = status.trial {
                    SubscriptionTrialRows(trial: trial, store: store)
                } else {
                    SubscriptionUsageRows(store: store)
                }
            } else {
                // «Not subscribed» is the badge beside the block's header
                // (`DaisySubscriptionBadge`); the row keeps what is left
                // without one.
                Text(status.trialRemaining > 0
                     ? String(localized: "Free summaries left: \(status.trialRemaining) of 3")
                     : String(localized: "The free summaries are used"))
                    .foregroundStyle(.secondary)
                if store.awaitingPayment {
                    // Never a dead end: the browser tab can be closed before
                    // paying, so the page opens again from here and the wait
                    // can be called off. After Cancel the store keeps asking
                    // quietly, so a payment that did go through still shows.
                    // No page to reopen once the return link came
                    // (`daisy://subscription`): that page was paid.
                    LabeledContent(String(localized: "daisySubscription.plan", defaultValue: "Plan")) {
                        VStack(alignment: .trailing, spacing: 8) {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Waiting for the payment…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 8) {
                                if store.pendingCheckout != nil {
                                    Button("Open the payment page again") { store.reopenCheckout() }
                                        .buttonStyle(.bordered)
                                }
                                Button("Cancel") {
                                    Task {
                                        await store.cancelCheckout()
                                        await changed()
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                } else if store.hasAcknowledgedCloudDisclosure {
                    // What the money buys, said before the prices (Egor
                    // 02.01.2027).
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The subscription includes")
                        ForEach(DaisySubscriptionCopy.included, id: \.self) { line in
                            Text(verbatim: "•  " + line)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // Not before the yes to sending text: one thing to
                    // decide at a time, and it comes first.
                    // «Plan» is keyed: a noun like the rows above it
                    // («Тариф»). So is the button: in Russian it takes the
                    // verb of the row above («Не оформлена» → «Оформить
                    // подписку»), not the «Подключить» of connecting an
                    // account.
                    //
                    // A choice, then a button (Egor 27.11): as two price
                    // buttons the row read as a choice between plans, and
                    // a click went straight to the payment. Now the prices
                    // only choose, and one button, saying where it leads,
                    // opens the payment page.
                    LabeledContent(String(localized: "daisySubscription.plan", defaultValue: "Plan")) {
                        VStack(alignment: .trailing, spacing: 8) {
                            // The label is hidden, and still what VoiceOver reads.
                            // The plan picked is the store's (`chosenPlan`):
                            // «What's New» hands its choice over to this row.
                            Picker(String(localized: "daisySubscription.plan", defaultValue: "Plan"), selection: $store.chosenPlan) {
                                Text(DaisyAccountStore.Plan.month.priceLine).tag(DaisyAccountStore.Plan.month)
                                Text(Self.yearLine).tag(DaisyAccountStore.Plan.year)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            // Only when the server offers this account the
                            // trial on the plan picked (21.12).
                            if let offer = SubscriptionTrial.offerLine(for: store.chosenPlan, status: status) {
                                Text(offer)
                                    .font(.callout)
                            }
                            HStack(spacing: 10) {
                                Button(String(localized: "daisySubscription.subscribe", defaultValue: "Subscribe")) {
                                    // The plan as it stands at the click.
                                    let picked = store.chosenPlan
                                    run { try await store.checkout(picked) }
                                }
                                .buttonStyle(.daisyPrimary)
                                .accessibilityHint(Text("The payment page opens in your browser"))
                            }
                        }
                        .disabled(busy)
                    }
                }
            }
        } else if store.subscriptionCheckFailed {
            LabeledContent("Subscription") {
                HStack(spacing: 8) {
                    Text("Daisy's server can't be reached")
                        .font(.caption)
                        .foregroundStyle(Color.daisyWarning)
                    Button("Retry") { Task { await store.refreshSubscription(); await changed() } }
                        .buttonStyle(.bordered)
                }
            }
        } else {
            LabeledContent("Subscription") { ProgressView().controlSize(.small) }
        }
    }

    /// The year's price with what it saves against twelve months.
    static var yearLine: String {
        let year = DaisyAccountStore.Plan.year
        guard let percent = DaisyPlanMath.savingsPercent(monthly: DaisyAccountStore.Plan.month.price, yearly: year.price) else {
            return year.priceLine
        }
        return String(localized: "\(year.priceLine), \(percent)% off")
    }

    static func activeLine(_ source: DaisySubscriptionStatus.Source) -> String {
        guard let date = source.renewsAt?.formatted(date: .long, time: .omitted) else {
            return String(localized: "Active")
        }
        if source.willRenew == false { return String(localized: "Active until \(date), won't renew") }
        return String(localized: "Active, renews \(date)")
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        error = nil
        busy = true
        Task {
            defer { busy = false }
            do { try await work() } catch { self.error = error.localizedDescription }
            await changed()
        }
    }
}

// MARK: - The question about sending text

/// «Send text through Daisy's server?», asked before the first sign-in
/// wherever it starts: the rows of Settings and the paywall's «Subscribe».
/// Buying is never this yes; Continue is.
private struct DaisySendTextQuestion: ViewModifier {
    @Binding var isPresented: Bool
    let onCancel: @MainActor () -> Void
    let onContinue: @MainActor () -> Void

    func body(content: Content) -> some View {
        content.alert("Send text through Daisy's server?", isPresented: $isPresented) {
            Button("Cancel", role: .cancel) { onCancel() }
            Button("Continue") { onContinue() }
        } message: {
            Text("With the Daisy Subscription, the text Daisy's AI works on — meetings, dictations, Daisy key commands, briefs — goes through Daisy's server to Anthropic. The server keeps none of it. Names and contacts are replaced before sending only if “Protect sensitive data before cloud AI” is on")
        }
    }
}

extension View {
    func daisySendTextQuestion(isPresented: Binding<Bool>, onCancel: @escaping @MainActor () -> Void = {},
                               onContinue: @escaping @MainActor () -> Void) -> some View {
        modifier(DaisySendTextQuestion(isPresented: isPresented, onCancel: onCancel, onContinue: onContinue))
    }
}

#if DEBUG
extension DaisySubscriptionRows {
    /// The sign-in sheet's content, for looking at it outside the app.
    static func signInSheetForInspection(store: DaisyAccountStore, purpose: DaisySignInSheet.Purpose = .account) -> some View {
        DaisySignInSheet(store: store, purpose: purpose) {}
    }
}
#endif

// MARK: - Sign in

/// The ways in, from the rows of Settings or from the paywall
/// («What's New»), whose «Subscribe» needs an account first.
struct DaisySignInSheet: View {
    /// Why the sheet is up, which its heading says.
    enum Purpose {
        /// «Sign in» in Settings.
        case account
        /// «Subscribe» while signed out: the payment page opens next.
        case subscribe
    }

    /// The account being signed in to: the rows' own, or the paywall's.
    let store: DaisyAccountStore
    let purpose: Purpose
    /// Signed in: the sheet's owner closes it and goes on.
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var nonce = DaisyAccountStore.makeNonce()
    @State private var error: String?
    @State private var busy = false
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var work: Task<Void, Never>?

    init(store: DaisyAccountStore, purpose: Purpose = .account, onDone: @escaping () -> Void) {
        self.store = store
        self.purpose = purpose
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                switch purpose {
                case .account:
                    Text("Sign in to Daisy")
                        .font(.daisyTitle)
                    Text("The Daisy Subscription belongs to your account, not to this Mac. Recording and transcription work without signing in")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .subscribe:
                    // Egor 30.11: «Оформить подписку» signed out must say why
                    // an account comes first, and go on to the payment.
                    Text("Sign in first")
                        .font(.daisyTitle)
                    Text("The subscription belongs to your Daisy account. Once you're signed in, the payment page opens")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Group {
                if codeSent { codeStep } else { ways }
            }
            .disabled(busy)

            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.daisyWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                // Never disabled: Google's page can be left open in the browser.
                Button("Cancel") {
                    work?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder
    private var ways: some View {
        VStack(spacing: 10) {
            if DaisyAccountStore.appleSignInAvailable {
                SignInWithAppleButton(.continue) { request in
                    request.requestedScopes = [.email]
                    request.nonce = DaisyAccountStore.sha256Hex(nonce)
                } onCompletion: { result in
                    apple(result)
                }
                .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                .frame(height: 32)
            }
            Button {
                run { try await store.signInWithGoogle() }
            } label: {
                Text("Continue with Google").frame(maxWidth: .infinity)
            }
            .controlSize(.large)

            Divider().padding(.vertical, 4)

            // Verbatim: as a localized key the address turns into a link.
            TextField("Email", text: $email, prompt: Text(verbatim: "name@example.com"))
                .textFieldStyle(.roundedBorder)
                .textContentType(.emailAddress)
                .onSubmit(sendCode)
            Button(action: sendCode) {
                Text("Continue with email").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(!email.contains("@"))
        }
    }

    private var codeStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("We sent a 6-digit code to \(email)")
                .fixedSize(horizontal: false, vertical: true)
            TextField("Code", text: $code, prompt: Text(verbatim: "123456"))
                .textFieldStyle(.roundedBorder)
                .textContentType(.oneTimeCode)
                .onSubmit(verify)
            HStack {
                Button("Use another email") {
                    codeSent = false
                    code = ""
                    error = nil
                }
                .buttonStyle(.link)
                Spacer()
                Button("Sign in", action: verify)
                    .buttonStyle(.daisyPrimary)
                    .disabled(code.filter(\.isNumber).count != 6)
            }
        }
    }

    private func sendCode() {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.contains("@") else { return }
        run {
            try await store.startEmail(address)
            email = address
            codeSent = true
            return false
        }
    }

    private func verify() {
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else { return }
        run {
            try await store.verifyEmail(email, code: digits)
            return true
        }
    }

    private func apple(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .failure(let failure):
            if (failure as? ASAuthorizationError)?.code != .canceled {
                error = String(localized: "Couldn't sign in. Try again")
            }
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else {
                error = String(localized: "Couldn't sign in. Try again")
                return
            }
            let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            let raw = nonce
            run {
                try await store.signInWithApple(identityToken: token, authorizationCode: code, rawNonce: raw)
                return true
            }
            nonce = DaisyAccountStore.makeNonce()
        }
    }

    /// `job` says whether it signed in. `onDone` only then, and never
    /// after Cancel: signing in reads the subscription after saving the
    /// session, and that read swallows a cancel, so a Cancel during it
    /// would otherwise end in `onDone` — for the paywall, the payment page.
    private func run(_ job: @escaping @MainActor () async throws -> Bool) {
        error = nil
        busy = true
        work = Task {
            defer { busy = false }
            do {
                if try await job(), !Task.isCancelled { onDone() }
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Who writes summaries

/// «Summaries are written by»: the one place where the writer is chosen
/// (Egor 02.01.2027: «пусть будет одно место, где выбирается, кто пишет
/// саммари. Единственное разделение: локальные и облачные модели»). One
/// menu in two groups, in the cloud and on this Mac; the Daisy
/// Subscription is the first of the cloud ones. Until then it was a
/// choice of two (subscription or «Your provider», 30.11) and a second
/// «Provider» menu in a block of its own.
struct SummaryWriterPicker: View {
    @Binding var selection: SummaryProviderKind
    /// The own providers offered (`Summarizer.offeredProviders`).
    let offered: [SummaryProviderKind]
    /// An Ollama `:cloud` model is not on this Mac: named and grouped so.
    var ollamaModel: String? = nil
    let isOnThisMac: (SummaryProviderKind) -> Bool

    var body: some View {
        Picker("Summaries, commands and fixes", selection: $selection) {
            Section("In the cloud") {
                Text(SummaryProviderKind.daisySubscription.displayName).tag(SummaryProviderKind.daisySubscription)
                ForEach(offered.filter { !isOnThisMac($0) }, id: \.self) { kind in
                    Text(name(kind)).tag(kind)
                }
            }
            Section("On this Mac") {
                ForEach(offered.filter(isOnThisMac), id: \.self) { kind in
                    Text(name(kind)).tag(kind)
                }
            }
        }
        .pickerStyle(.menu)
    }

    private func name(_ kind: SummaryProviderKind) -> String {
        kind.displayName(ollamaModel: kind == .ollama ? ollamaModel : nil)
    }
}

/// What the two blocks of Settings → AI say about who writes. Apart from
/// the view so the look and the rule are tested without the real account.
enum SummaryWriterCopy {
    /// Under the choice, while one's own provider writes and the person has
    /// a subscription: it isn't what writes.
    static func subscriptionNotWriting(ownProvider: String) -> String {
        String(localized: "The subscription is active, but summaries are written by \(ownProvider). Choose “Daisy Subscription” in Settings → Meetings to write them on the subscription")
    }
}

// MARK: - What the subscription is, in words

nonisolated enum DaisySubscriptionCopy {
    /// What a subscriber gets, one line each, for the block in Settings.
    static var included: [String] {
        [
            String(localized: "Summaries, follow-ups and briefs with no API key of your own"),
            String(localized: "Daisy key commands and rewriting in your voice"),
            String(localized: "Cloud transcription of meetings"),
            String(localized: "Cloud dictation"),
        ]
    }
}

/// The subscription's state as a word beside the block's header (Egor
/// 02.01.2027), where «Not subscribed» used to be a row of its own.
struct DaisySubscriptionBadge: View {
    @Bindable var store: DaisyAccountStore

    init(store: DaisyAccountStore = .shared) { self.store = store }

    var body: some View {
        if store.isSignedIn, let status = store.subscription {
            let active = status.active
            Text(active
                 ? (status.trial != nil ? String(localized: "Trial") : String(localized: "Active"))
                 : String(localized: "Not subscribed"))
                .font(.caption.weight(.medium))
                .textCase(nil)
                .foregroundStyle(active ? Color.daisySuccess : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background((active ? Color.daisySuccess : Color.secondary).opacity(0.14), in: Capsule())
        }
    }
}
