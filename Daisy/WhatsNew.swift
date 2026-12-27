// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WhatsNew.swift
//  Daisy
//
//  «What's New in Daisy»: a window that opens once after an update. This
//  edition (Egor 28.11) says that the Daisy Subscription exists and can be
//  used instead of one's own API key, as a paywall after the iPhone's
//  (DaisyLite, PaywallView.swift): a headline with what is promised about
//  the text, what the subscription gives, two plans side by side with the
//  year chosen, one button. Egor 30.11 took the badge and the field
//  photograph out (the photograph's asset stays, for when it comes back),
//  cut the rows to titles with tooltips and the small print to the
//  policies' links, so the window fits a 13-inch MacBook Air with room to
//  spare. The first edition (22.10) walked through the Daisy key in three
//  animated scenes; the keycaps they drew stay for the tour
//  (OnboardingTourView).
//
//  Buying is never a yes to sending text: «Subscribe» asks «Send text
//  through Daisy's server?» first, then signs the person in, both in the
//  window, and goes on to the payment page for the plan they picked
//  (`WhatsNewSubscribe`). It never drops them on another screen unsaid.
//

import AppKit
import Carbon.HIToolbox
import SwiftUI
import struct DaisyCore.DaisySubscriptionStatus

// MARK: - When it opens

enum WhatsNew {
    /// Bump with each new edition: the window opens once per edition for
    /// anyone who had Daisy before it. A fresh install sees the onboarding
    /// instead and is marked as having seen this one.
    // "daisy-key-2026-10", the first edition: the Daisy key in three scenes.
    // "-b": 1.0.8.37–38 marked the first edition seen as it opened, then
    // crashed drawing it (22.10) — everyone who updated gets it once more.
    // "-c": notes became a hold and the tap the layout fix (Egor 23.10).
    // "-d": the last scene says where the new tour is — someone who
    // updates never sees it otherwise (Onboarding 2.0, Egor 24.10).
    // "-e": and that Settings are eight tabs with search (S4, Egor 24.10).
    // "subscription-2026-11": the Daisy Subscription instead of one's own
    // key, as a paywall (Egor 28.11; redrawn 30.11, the same edition).
    nonisolated static let edition = "subscription-2026-11"
    nonisolated static let seenKey = "daisy.whatsNew.seenEdition"

    static func shouldOpen(hasShownFirstRun: Bool, defaults: UserDefaults = .standard) -> Bool {
        hasShownFirstRun && defaults.string(forKey: seenKey) != edition
    }

    static func markSeen(defaults: UserDefaults = .standard) {
        defaults.set(edition, forKey: seenKey)
    }

    /// What an update does with an edition not seen yet.
    nonisolated enum Arrival: Equatable {
        /// The window opens.
        case open
        /// It doesn't, and the edition counts as seen: the person has what
        /// it offers. It stays in Help, Settings and About.
        case seen
        /// Not now, and not seen either: asked again at the next launch.
        case later
    }

    /// This edition sells the subscription, so it doesn't open by itself
    /// for someone who has one. `subscriptionActive` is the server's answer
    /// for the signed-in account, nil when there was none: then nothing is
    /// known, and a subscriber must not get the window because the network
    /// was down for a moment — the next launch asks again. Signed out,
    /// this Mac has no subscription to use, whatever the person owns.
    nonisolated static func arrival(signedIn: Bool, subscriptionActive: Bool?) -> Arrival {
        guard signedIn else { return .open }
        switch subscriptionActive {
        case true?: return .seen
        case false?: return .open
        case nil: return .later
        }
    }

    /// The decision for an update, start to finish. Nil: nothing to decide
    /// — a fresh install (the tour marks the edition), or an edition seen
    /// already, by itself or by hand. A subscriber's edition is marked seen
    /// here. `.later` is asked again with the same call when the status
    /// arrives (`WhatsNewPresenter`), in the same launch or the next.
    static func arrive(hasShownFirstRun: Bool, signedIn: Bool, subscriptionActive: Bool?,
                       defaults: UserDefaults = .standard) -> Arrival? {
        guard shouldOpen(hasShownFirstRun: hasShownFirstRun, defaults: defaults) else { return nil }
        let arrival = arrival(signedIn: signedIn, subscriptionActive: subscriptionActive)
        if arrival == .seen { markSeen(defaults: defaults) }
        return arrival
    }

    /// This launch is through with the edition: it asked for the window,
    /// marked it seen, or put it off until the status is known.
    static var settledThisLaunch = false

    /// The window is on its way or on screen, so what else would come up
    /// by itself waits its turn: the Daisy key's one-time bubble
    /// (`DaisyKeyController.introduceIfNeeded`).
    nonisolated static func isAhead(due: Bool, settled: Bool, showing: Bool) -> Bool {
        showing || (due && !settled)
    }

    static func isAhead(hasShownFirstRun: Bool) -> Bool {
        // The New Year card took this launch: this window isn't coming, and
        // the card is what the Daisy key's bubble waits for.
        if NewYearCard.claimsLaunch(hasShownFirstRun: hasShownFirstRun) {
            return AppNavigation.shared.showsWhatsNew || NewYearCard.isAhead(hasShownFirstRun: hasShownFirstRun)
        }
        return isAhead(due: shouldOpen(hasShownFirstRun: hasShownFirstRun), settled: settledThisLaunch,
                       showing: AppNavigation.shared.showsWhatsNew)
            || AppNavigation.shared.showsNewYearCard
    }
}

/// Opens the window after an update, once the process-tap question (a
/// sheet of its own) is out of the way, and whenever the Help menu asks.
struct WhatsNewPresenter: ViewModifier {
    let settings: AppSettings
    let tapPermissionShowing: Bool
    @Bindable private var nav = AppNavigation.shared
    /// `nav.showsWhatsNew`, once the window has no other sheet: asked for
    /// over Settings (whose sheet closes for it), it comes up after.
    @State private var presented = false
    @State private var waiting: Task<Void, Never>?
    /// The account's status wasn't known when the update was looked at
    /// (`WhatsNew.Arrival.later`): decided again when it arrives.
    @State private var awaitsStatus = false
    private var account: DaisyAccountStore { .shared }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(
                get: { presented },
                set: { shown in
                    presented = shown
                    if !shown { nav.showsWhatsNew = false }
                }
            )) {
                WhatsNewSheet(maxHeight: WhatsNewSheet.heightLimit(under: AppNavigation.mainWindow))
                    // Here, not in the sheet: drawn in a test, the sheet
                    // must not write the person's own preferences.
                    .onAppear { WhatsNew.markSeen() }
            }
            .onChange(of: nav.showsWhatsNew, initial: true) { _, wanted in
                waiting?.cancel()
                guard wanted else {
                    presented = false
                    return
                }
                waiting = Task { @MainActor in
                    guard await SheetQueue.waitUntilClear(), nav.showsWhatsNew else { return }
                    presented = true
                }
            }
            .task(id: settings.hasShownFirstRun) {
                // The process-tap question goes first: when it will be asked,
                // this opens once its sheet closes (below). Read live — the
                // modifier's own copy is from before MainView decided.
                // The New Year card's launch (NewYearCard.swift): never two
                // windows in a row, this one comes at the next launch.
                guard !TestHost.isActive,
                      !NewYearCard.claimsLaunch(hasShownFirstRun: settings.hasShownFirstRun),
                      WhatsNew.shouldOpen(hasShownFirstRun: settings.hasShownFirstRun),
                      !ProcessTapPermission.shouldAsk else { return }
                // Let the window settle first; a Settings link that brought
                // Daisy up goes first.
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                await openAfterUpdate()
            }
            .onChange(of: tapPermissionShowing) { _, showing in
                if !showing, !TestHost.isActive,
                   !NewYearCard.claimsLaunch(hasShownFirstRun: settings.hasShownFirstRun),
                   WhatsNew.shouldOpen(hasShownFirstRun: settings.hasShownFirstRun) {
                    Task { @MainActor in await openAfterUpdate() }
                }
            }
            // The status that wasn't known at launch has arrived (Settings
            // were opened, a summary asked for it), or the account is gone.
            .onChange(of: account.subscription?.active) { _, _ in statusArrived() }
            .onChange(of: account.isSignedIn) { _, _ in statusArrived() }
    }

    /// The window by itself, unless the account signed in on this Mac has
    /// the subscription already (`WhatsNew.arrival`).
    private func openAfterUpdate() async {
        let active = account.isSignedIn ? await account.currentSubscription()?.active : nil
        await settle(subscriptionActive: active)
    }

    private func statusArrived() {
        guard awaitsStatus, !TestHost.isActive else { return }
        // Undecided again until `settle` ends: the Daisy-key bubble waits
        // on this, so the two don't come up together behind an open panel.
        WhatsNew.settledThisLaunch = false
        Task { @MainActor in await settle(subscriptionActive: account.subscription?.active) }
    }

    /// Decides with what is known now. Still once per edition and never for
    /// a subscriber (`WhatsNew.arrive`), still behind the other sheets.
    private func settle(subscriptionActive: Bool?) async {
        // Signed in read here, after the answer: a session the server
        // refused is signed out by now.
        let signedIn = account.isSignedIn
        let arrival = WhatsNew.arrive(hasShownFirstRun: settings.hasShownFirstRun, signedIn: signedIn,
                                      subscriptionActive: signedIn ? subscriptionActive : nil)
        awaitsStatus = arrival == .later
        if arrival == .open, !Task.isCancelled, await SheetQueue.waitForNoPanel(),
           // Opened from Help meanwhile: seen already.
           WhatsNew.shouldOpen(hasShownFirstRun: settings.hasShownFirstRun) {
            nav.showsWhatsNew = true
        }
        WhatsNew.settledThisLaunch = true
    }
}

// MARK: - What «Subscribe» does

/// One decision for the window's button, apart from the window.
nonisolated enum WhatsNewSubscribe: Equatable {
    /// The payment page for the chosen plan, as «Subscribe» in Settings
    /// opens it; then Settings at the subscription's block, where the wait
    /// for the payment shows.
    case checkout
    /// «Send text through Daisy's server?» first, in the window: buying is
    /// never that yes. Asked before signing in, as the rows of Settings ask.
    case askConsent
    /// Signing in first, in the window: the subscription is the account's.
    case signIn
    /// Signed in, the status not known: read it, then decide again.
    /// Unknown buys nothing, as in Settings, whose «Plan» row comes only
    /// with a status that says «not subscribed».
    case readStatus
    /// Subscribed already (it may come to light only on signing in):
    /// nothing to buy, and the window shows the subscription instead.
    case subscribed
    /// A payment page is open and waited for: never a second one. Settings
    /// at the block, where the wait shows with its Cancel and the page
    /// opens again.
    case awaitingPayment

    /// `active`: the account's status as the server last gave it; nil when
    /// it isn't known (signed out, not read yet, the server not reached).
    static func action(signedIn: Bool, consented: Bool, active: Bool?, awaitingPayment: Bool) -> WhatsNewSubscribe {
        if active == true { return .subscribed }
        if awaitingPayment { return .awaitingPayment }
        if !consented { return .askConsent }
        if !signedIn { return .signIn }
        return active == false ? .checkout : .readStatus
    }

    /// What one click came to. Never another screen in silence (Egor
    /// 30.11: signed out, «Subscribe» used to drop the person on Settings
    /// → AI with no word of why): what the click still needs is asked in
    /// the window, and the window clicks again once it has it.
    enum Outcome: Equatable {
        /// The page is open and Settings show its wait, or there was
        /// nothing to buy.
        case done
        /// The window asks about sending text.
        case needsConsent
        /// The window opens the sign-in sheet.
        case needsSignIn
        /// The words of what failed, shown under the button; nothing else
        /// happens.
        case failed(String)
    }

    /// Does it. `openSettings` closes the window and opens Settings → AI at
    /// the subscription's block.
    ///
    /// Settings open only once the page is: `DaisyAccountStore.onPaid`
    /// picks the subscription to write for a payment seen while the
    /// wait still shows, and the row that shows it, with its Cancel, is the
    /// one in Settings.
    @MainActor
    static func run(plan: DaisyAccountStore.Plan, store: DaisyAccountStore,
                    openSettings: @MainActor () -> Void) async -> Outcome {
        func decide() -> WhatsNewSubscribe {
            action(signedIn: store.isSignedIn, consented: store.hasAcknowledgedCloudDisclosure,
                   active: store.isSignedIn ? store.subscription?.active : nil,
                   awaitingPayment: store.awaitingPayment)
        }
        var decided = decide()
        if decided == .readStatus {
            // A session the server no longer takes is signed out by this,
            // and the decision is then to sign in.
            await store.refreshSubscription()
            if Task.isCancelled { return .done }
            decided = decide()
        }
        switch decided {
        case .subscribed:
            return .done
        case .awaitingPayment:
            openSettings()
            return .done
        case .askConsent, .signIn:
            // The row of Settings shows the same plan if the person goes
            // there instead.
            store.chosenPlan = plan
            return decided == .askConsent ? .needsConsent : .needsSignIn
        case .readStatus:
            return .failed(DaisyAccountFailure.server.localizedDescription)
        case .checkout:
            // The row in Settings shows the same plan if the wait is called off.
            store.chosenPlan = plan
            do {
                try await store.checkout(plan)
            } catch is CancellationError {
                // The window was closed while the page was being made.
                return .done
            } catch {
                return .failed(error.localizedDescription)
            }
            openSettings()
            return .done
        }
    }
}

/// The button's state, apart from the view: one purchase at a time.
@MainActor
@Observable
final class WhatsNewPurchase {
    /// What the window asks before a click can go on.
    enum Step: Equatable {
        /// «Send text through Daisy's server?»
        case consent
        /// The sign-in sheet, saying why an account comes first.
        case signIn
    }

    /// A click is on its way to its payment page (or to Settings).
    private(set) var isWorking = false
    /// The words of a click that failed.
    private(set) var error: String?
    /// Asked now; nil once answered or turned down.
    private(set) var step: Step?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// One click's worth of `WhatsNewSubscribe.run`. A second click, or
    /// Return held down, while the first is on its way does nothing:
    /// `.disabled` is redrawn too late to stop it, `checkout` takes every
    /// call, and two calls are two payment pages. Nil: nothing was started.
    @discardableResult
    func subscribe(plan: DaisyAccountStore.Plan, store: DaisyAccountStore,
                   openSettings: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        guard !isWorking else { return nil }
        isWorking = true
        error = nil
        step = nil
        let task = Task {
            switch await WhatsNewSubscribe.run(plan: plan, store: store, openSettings: openSettings) {
            case .done: break
            case .needsConsent: step = .consent
            case .needsSignIn: step = .signIn
            case .failed(let words): error = words
            }
            isWorking = false
        }
        work = task
        return task
    }

    /// «Continue» in the question about sending text: the yes, and the
    /// click goes on with the plan picked. Nil when the question wasn't
    /// the one asked (answered or turned down already).
    @discardableResult
    func consentGiven(plan: DaisyAccountStore.Plan, store: DaisyAccountStore,
                      openSettings: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        guard step == .consent else { return nil }
        step = nil
        store.acknowledgeCloudDisclosure()
        return subscribe(plan: plan, store: store, openSettings: openSettings)
    }

    /// The sign-in sheet says it signed in: the click goes on to the
    /// payment page. Only while the sheet is still the step asked — a
    /// Cancel that came first (`dismissed`) has the last word, even if the
    /// sign-in finished on the server meanwhile — and only for an account
    /// that is signed in.
    @discardableResult
    func signedIn(plan: DaisyAccountStore.Plan, store: DaisyAccountStore,
                  openSettings: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        guard step == .signIn else { return nil }
        step = nil
        guard store.isSignedIn else { return nil }
        return subscribe(plan: plan, store: store, openSettings: openSettings)
    }

    /// The question's Cancel, or the sheet closed without signing in:
    /// nothing more happens for this click.
    func dismissed(_ asked: Step) {
        if step == asked { step = nil }
    }

    /// The window is gone: a page still being made is not opened.
    func cancel() { work?.cancel() }
}

// MARK: - The window

struct WhatsNewSheet: View {
    @Bindable private var store: DaisyAccountStore
    private let openSettings: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    /// The year unless the person picks the month, as on the iPhone.
    @State private var plan: DaisyAccountStore.Plan = .year
    @State private var purchase = WhatsNewPurchase()
    /// The tallest the window may be (`heightLimit`); shorter than its
    /// content, the feature rows scroll.
    private let maxHeight: CGFloat

    static let width: CGFloat = 640
    /// The least of the feature rows left on screen to scroll: a row and
    /// the start of the next, so it reads as a list that goes on.
    nonisolated static let featuresMinimum: CGFloat = 76

    /// `store`: a test's account; nil is the app's own. `openSettings`
    /// closes the window and opens Settings → AI at the subscription's block.
    init(store: DaisyAccountStore? = nil, maxHeight: CGFloat = .infinity,
         openSettings: (@MainActor () -> Void)? = nil) {
        self.store = store ?? .shared
        self.maxHeight = maxHeight
        self.openSettings = openSettings ?? { AppNavigation.shared.openInSettings(.ai, row: .daisySubscription) }
    }

    private var isActive: Bool { store.subscription?.active == true }

    var body: some View {
        // On a display too short for the whole window only the feature
        // rows give way, down to a strip, and scroll. The headline with
        // what is promised about the text, and the plans (or the
        // subscription's state) with their button, never leave: a person
        // must see what «Subscribe» buys.
        VStack(spacing: 0) {
            header
                .layoutPriority(1)
            featureRows
            fixedPart
                .layoutPriority(2)
        }
        .frame(width: Self.width)
        .frame(maxHeight: maxHeight.isFinite ? maxHeight : nil)
        // Its own height, the limit at most: the sheet is as tall as this says.
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.daisyBgPrimary)
        // The status as it is now, for a window opened by hand.
        .task { if store.isSignedIn { _ = await store.currentSubscription() } }
        .onDisappear { purchase.cancel() }
        // What a click still needs, asked here (`WhatsNewSubscribe.Outcome`);
        // once given, the click goes on by itself with the plan picked.
        // The alert's buttons say which answer it was, whatever order
        // SwiftUI closes it and runs them in; the binding only shows it.
        .daisySendTextQuestion(isPresented: Binding(get: { purchase.step == .consent }, set: { _ in }),
                               onCancel: { purchase.dismissed(.consent) }) {
            purchase.consentGiven(plan: plan, store: store, openSettings: openSettings)
        }
        .sheet(isPresented: Binding(get: { purchase.step == .signIn },
                                    set: { shown in if !shown { purchase.dismissed(.signIn) } })) {
            DaisySignInSheet(store: store, purpose: .subscribe) {
                purchase.signedIn(plan: plan, store: store, openSettings: openSettings)
            }
        }
    }

    /// A sheet hangs under its window's title bar and may be taller than
    /// the window: macOS slides the window up for it. What it can't
    /// outgrow is the display. So the limit is the display's usable height
    /// less the title bar and a margin, not the window's height, which
    /// limits Settings and About (`PanelSize`): on a 13-inch MacBook Air at
    /// its default scaling nothing scrolls, Dock shown or not, with room
    /// to spare; at «Larger Text» with a tall Dock neither does it.
    static func heightLimit(under window: NSWindow?) -> CGFloat {
        guard let window, let screen = window.screen ?? NSScreen.main else { return .infinity }
        return heightLimit(displayHeight: screen.visibleFrame.height,
                           titleBar: window.frame.height - window.contentLayoutRect.height)
    }

    nonisolated static func heightLimit(displayHeight: CGFloat, titleBar: CGFloat) -> CGFloat {
        max(minimumHeight, displayHeight - max(0, titleBar) - PanelSize.margin)
    }

    /// The headline, a strip of feature rows, and the plans with the
    /// button and the links whole: never less (WhatsNewTests holds the
    /// three to it). 480: in English and Russian alike the three come to
    /// about 422 (headline 114, strip 76, fixed part 232); the rest is
    /// room for a click's error line under the button. The whole window
    /// is 531 in both.
    nonisolated static let minimumHeight: CGFloat = 480

    // MARK: The headline

    /// Egor 30.11: no badge and, for now, no photograph — the headline and
    /// what is promised about the text. Every word of the promise is what
    /// daisy-api does (`/v1/complete` and `/api/summary`: the text is
    /// passed to Anthropic over HTTPS and streamed back, never stored or
    /// logged; no route takes audio) and what mydaisy.io/privacy says.
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Processing by Daisy")
                .font(.daisyDisplay(size: 26))
                .tracking(-0.6)
                .foregroundStyle(Color.daisyTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Text travels encrypted through Daisy's server to Anthropic. The server keeps none of it, and audio never leaves your Mac")
                .font(.system(size: 14))
                .foregroundStyle(Color.daisyTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 24)
        // Clear of the close button.
        .padding(.trailing, 60)
        .padding(.top, 24)
        .padding(.bottom, 18)
        // A way out that reads as one (Egor 28.11, on the beta: «более
        // очевидную кнопку отмены»), where a window's close button is
        // looked for. Esc does the same.
        .overlay(alignment: .topTrailing) { closeButton }
    }

    // MARK: What it gives

    /// What the subscription gives: whole when there is room, a scrolling
    /// list when there isn't. The cut is marked the way the app marks a
    /// list over a fixed footer, a divider with a fade above it, and the
    /// scroller shows.
    private var featureRows: some View {
        ViewThatFits(in: .vertical) {
            features
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            ScrollView {
                features
                    .padding(.horizontal, 24)
                    .padding(.bottom, 22)
            }
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [Color.daisyBgPrimary.opacity(0), Color.daisyBgPrimary],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 18)
                    Divider()
                }
                .allowsHitTesting(false)
            }
            // Clear of the year's badge, which stands above its card.
            .padding(.bottom, 12)
        }
        .frame(minHeight: Self.featuresMinimum)
    }

    /// Titles only, in Egor's order (30.11); what each is, on hover. The
    /// subscription is the account's, not the Mac's: the server counts a
    /// web or an App Store subscription for whichever app asks.
    private var features: some View {
        VStack(alignment: .leading, spacing: 10) {
            feature("text.alignleft",
                    String(localized: "Summaries"),
                    String(localized: "Summaries of meetings and voice notes, follow-ups and pre-meeting briefs, with no API key of your own"))
            // The setting's own name (Settings → Dictation), so it is found there.
            feature("text.badge.checkmark",
                    String(localized: "Fix dictation by context"),
                    String(localized: "Daisy fixes the words the recognizer misheard, and the punctuation, by the context. The meaning and the wording stay yours"))
            feature("keyboard",
                    String(localized: "Daisy key"),
                    String(localized: "Hold the Daisy key and say what to do — for example, change the selected text: “in English”, “shorter”"))
            feature("laptopcomputer.and.iphone",
                    String(localized: "One subscription: Mac, iPhone and Windows"),
                    String(localized: "It belongs to your Daisy account and works on any Mac you sign in on. Daisy for iPhone and Windows will use the same subscription when they come out"))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.daisyBgElevated))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.daisyDivider, lineWidth: 0.5))
    }

    /// A title, and what it is in a tooltip: the whole row's width hovers.
    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.daisyAccent)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.daisyAccentSoft))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Color.daisyTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(detail)
        .accessibilityElement(children: .combine)
    }

    /// The choice, the button that acts on it and the links: one block,
    /// always whole. What renewal and cancelling are is said on the
    /// policies' pages, not in small print here (Egor 30.11).
    private var fixedPart: some View {
        VStack(spacing: 0) {
            Group {
                if isActive { activeCard } else { plans }
            }
            .padding(.bottom, 12)
            if isActive { doneButton } else { offer }
            footerLinks
                .padding(.top, 10)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
    }

    // MARK: The plans and the button

    private var plans: some View {
        HStack(alignment: .top, spacing: 12) {
            planCard(.year)
            planCard(.month)
        }
        // One height for both: the year has a line more.
        .fixedSize(horizontal: false, vertical: true)
        // The year's badge sits on its card's top edge.
        .padding(.top, 6)
    }

    private var offer: some View {
        VStack(spacing: 0) {
            // The trial, when the server offers it to this account
            // on the plan picked (21.12). Signed out, nothing is known
            // and nothing is promised.
            if let trial = SubscriptionTrial.offerLine(for: plan, status: store.subscription) {
                Text(trial)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 8)
            }
            Button(action: subscribe) {
                HStack(spacing: 8) {
                    if purchase.isWorking { ProgressView().controlSize(.small) }
                    Text(String(localized: "daisySubscription.subscribe", defaultValue: "Subscribe"))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
            }
            .buttonStyle(.daisyPrimary)
            .keyboardShortcut(.defaultAction)
            .disabled(purchase.isWorking)
            .accessibilityHint(Text("The payment page opens in your browser"))
            if let error = purchase.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.daisyWarning)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            // A button, right under the one it declines (Egor 28.11).
            // Never disabled: the window can be left while the page is being made.
            Button { dismiss() } label: {
                Text("Not now")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
            }
            .buttonStyle(.daisySecondary)
            .keyboardShortcut(.cancelAction)
            .padding(.top, 8)
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.daisyTextSecondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.daisyBgElevated))
                .overlay(Circle().strokeBorder(Color.daisyDivider, lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Close"))
        .accessibilityLabel(Text("Close"))
        .padding(16)
    }

    private func planCard(_ card: DaisyAccountStore.Plan) -> some View {
        let selected = plan == card
        let isYear = card == .year
        let name = isYear
            ? String(localized: "whatsNew.plan.year", defaultValue: "Yearly")
            : String(localized: "whatsNew.plan.month", defaultValue: "Monthly")
        let price = DaisyAccountStore.Plan.priceText(card.price)
        let period = isYear
            ? String(localized: "whatsNew.plan.perYear", defaultValue: "per year")
            : String(localized: "whatsNew.plan.perMonth", defaultValue: "per month")
        // Both figures from the two prices, never written out.
        let month = DaisyAccountStore.Plan.month.price
        let perMonth = isYear
            ? String(localized: "\(DaisyAccountStore.Plan.priceText(DaisyPlanMath.perMonth(yearly: card.price))) a month")
            : nil
        let savings = isYear ? DaisyPlanMath.savingsPercent(monthly: month, yearly: card.price) : nil
        let saves = savings.map { String(localized: "Save \($0)%") }
        return Button { plan = card } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(selected ? Color.daisyTextPrimary : Color.daisyTextTertiary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(price)
                        .font(.daisyStat.monospacedDigit())
                    Text(period)
                        .font(.callout)
                        .foregroundStyle(Color.daisyTextSecondary)
                }
                if let perMonth {
                    Text(perMonth)
                        .font(.caption)
                        .foregroundStyle(Color.daisyTextSecondary)
                }
            }
            .foregroundStyle(Color.daisyTextPrimary)
            .padding(Self.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.daisyBgElevated))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Color.daisyTextPrimary : Color.daisyDivider, lineWidth: selected ? 2 : 1))
            // On the card's top edge, its leading edge on the plan's name
            // (Egor 30.11: centred, it hung over nothing in particular).
            .overlay(alignment: .topLeading) {
                if let savings {
                    Text(verbatim: "−\(savings)%")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.daisyAccent))
                        .padding(.leading, Self.cardPadding)
                        .offset(y: -10)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(purchase.isWorking)
        // The price with its period, in one breath. One element of its own
        // words, so the press is named too.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [name, "\(price) \(period)", perMonth, saves].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { plan = card }
    }

    /// A plan card's inset, which the year's badge lines up with.
    private static let cardPadding: CGFloat = 14

    private func subscribe() {
        purchase.subscribe(plan: plan, store: store, openSettings: openSettings)
    }

    // MARK: Subscribed already

    /// Opened by hand by a subscriber, or subscribed already as the
    /// sign-in showed: nothing to sell, only what is so.
    private var activeCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 20))
                .foregroundStyle(Color.daisySuccess)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your subscription is active")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.daisyTextPrimary)
                if let detail = store.subscription?.primary.flatMap(activeDetail) {
                    Text(verbatim: detail)
                        .font(.callout)
                        .foregroundStyle(Color.daisyTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Button("Open Settings") { openSettings() }
                .buttonStyle(.daisySecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.daisyBgElevated))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.daisyDivider, lineWidth: 0.5))
    }

    private var doneButton: some View {
        Button { dismiss() } label: {
            Text("Done")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
        }
        .buttonStyle(.daisyPrimary)
        .keyboardShortcut(.defaultAction)
        // Escape closes this state too; it has one button to show.
        .background {
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    /// What the row of Settings says after «Active» (`activeLine`): until
    /// when, and where it is managed when it was bought on the iPhone.
    private func activeDetail(_ source: DaisySubscriptionStatus.Source) -> String? {
        var parts: [String] = []
        if let date = source.renewsAt?.formatted(date: .long, time: .omitted) {
            parts.append(source.willRenew == false
                ? String(localized: "Until \(date), won't renew")
                : String(localized: "Renews \(date)"))
        }
        if source.kind == .appStore {
            parts.append(String(localized: "Bought on iPhone, managed in the App Store"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }

    // MARK: The links

    /// Where renewal, cancelling and refunds are written down.
    private var footerLinks: some View {
        HStack(spacing: 6) {
            Link(String(localized: "whatsNew.link.terms", defaultValue: "Terms"), destination: Self.terms)
            Text(verbatim: "·").accessibilityHidden(true)
            Link(String(localized: "Privacy"), destination: Self.privacy)
            Text(verbatim: "·").accessibilityHidden(true)
            Link(String(localized: "whatsNew.link.refunds", defaultValue: "Refunds"), destination: Self.refunds)
        }
        .font(.caption)
        .foregroundStyle(Color.daisyTextSecondary)
        .tint(Color.daisyTextSecondary)
    }

    #if DEBUG
    /// The parts that never scroll, for measuring them outside the window.
    var headerForInspection: some View { header.frame(width: Self.width) }
    var fixedPartForInspection: some View { fixedPart.frame(width: Self.width) }
    #endif

    static let terms = URL(string: "https://mydaisy.io/terms")!
    static let privacy = URL(string: "https://mydaisy.io/privacy")!
    static let refunds = URL(string: "https://mydaisy.io/refunds")!
}

// MARK: - Parts the tour draws with

/// The key as keycaps: ⌃ ⌥ for the default, the right ⌘, or the chord
/// the person recorded.
struct WhatsNewKeycaps: View {
    struct Cap: Equatable {
        let glyph: String
        let name: String
    }

    let caps: [Cap]
    let down: Bool

    static func caps(for choice: HotkeyChoice) -> [Cap] {
        if let key = choice.loneModifier { return [Cap(glyph: key.glyph, name: key.capName)] }
        let mods = choice.modifiers ?? 0
        var caps: [Cap] = []
        if mods & UInt32(controlKey) != 0 { caps.append(Cap(glyph: "⌃", name: "control")) }
        if mods & UInt32(optionKey) != 0 { caps.append(Cap(glyph: "⌥", name: "option")) }
        if mods & UInt32(shiftKey) != 0 { caps.append(Cap(glyph: "⇧", name: "shift")) }
        if mods & UInt32(cmdKey) != 0 { caps.append(Cap(glyph: "⌘", name: "command")) }
        if choice.keyCode != HotkeyChoice.modifiersOnlyKeyCode, choice.keyCode != UInt32(kVK_Function) {
            let letter = choice.label.drop { "⌃⌥⇧⌘".contains($0) }
            if !letter.isEmpty { caps.append(Cap(glyph: String(letter), name: "")) }
        } else if choice.isFnOnly {
            caps.append(Cap(glyph: "fn", name: ""))
        }
        return caps
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 7) {
            ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                VStack(spacing: 3) {
                    Text(cap.glyph).font(.system(size: 16))
                    if !cap.name.isEmpty {
                        Text(cap.name).font(.system(size: 8.5)).foregroundStyle(Color.daisyTextTertiary)
                    }
                }
                .frame(minWidth: 46, minHeight: 42)
                .padding(.horizontal, cap.name.count > 8 ? 8 : 0)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.daisyBgPrimary)
                        // The key's edge, gone while it's pressed.
                        .shadow(color: .black.opacity(down ? 0 : 0.22), radius: 0, y: down ? 0 : 3)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(down ? Color.daisyMarkDaisyPetalTo : Color.daisyDivider, lineWidth: down ? 2 : 1)
                )
                .offset(y: down ? 3 : 0)
            }
        }
    }
}
