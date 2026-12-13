// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SummaryProviderChoice.swift
//  Daisy
//
//  The summary provider as kept between launches: the one selected, the
//  person's own one (what the second block of Settings → AI shows, and what
//  summaries go back to when «Your provider» is chosen), and
//  the one kept for the interactive route while the local model is chosen.
//
//  Apart from `Summarizer`, which reads the person's own defaults: a launch,
//  a switch and the next launch are tested here on defaults of a test's own.
//

import Foundation

nonisolated struct SummaryProviderChoice: Equatable, Sendable {
    /// The provider that writes summaries.
    var selected: SummaryProviderKind
    /// One's own provider (a key, an account, a local model). Never the
    /// Daisy Subscription.
    var own: SummaryProviderKind
    /// What the interactive route uses while the local model is selected.
    /// Never the local model, never the Daisy Subscription.
    var interactiveFallback: SummaryProviderKind?

    /// The choice once `new` is selected. An own provider becomes the own
    /// one; the subscription leaves the own one as it was, to come back to.
    func selecting(_ new: SummaryProviderKind) -> SummaryProviderChoice {
        guard new != selected else { return self }
        var next = self
        next.selected = new
        if new != .daisySubscription { next.own = new }
        if Summarizer.keepsAsInteractiveFallback(old: selected, new: new) { next.interactiveFallback = selected }
        return next
    }

    /// «Summaries are written by» in the subscription's block: the
    /// subscription, or the own provider again.
    func usingDaisySubscription(_ on: Bool) -> SummaryProviderChoice {
        selecting(on ? .daisySubscription : own)
    }

    /// The choice once `new` is picked as one's own provider (Egor 30.11:
    /// a subscriber sets up a key or a local model without giving up the
    /// subscription). While the subscription writes, only the own provider
    /// moves and the subscription keeps writing; otherwise it is the
    /// selection, as before. The local model picked as the own one keeps
    /// the own one it replaces for the interactive route, as selecting it
    /// later would — never the subscription. The subscription itself is
    /// never an own provider: asked for, nothing changes.
    func choosingOwn(_ new: SummaryProviderKind) -> SummaryProviderChoice {
        guard new != .daisySubscription else { return self }
        guard selected == .daisySubscription else { return selecting(new) }
        guard new != own else { return self }
        var next = self
        next.own = new
        if Summarizer.keepsAsInteractiveFallback(old: own, new: new) { next.interactiveFallback = own }
        return next
    }
}

nonisolated struct SummaryProviderChoiceStore: @unchecked Sendable {
    static let selectedKey = "daisy.summaryProvider"
    static let ownKey = "daisy.summaryProvider.own"
    static let interactiveKey = "daisy.summaryProvider.interactive"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The choice at launch. The own provider is written back whenever it
    /// isn't the one kept: it has to be in the defaults before the
    /// subscription is selected, because from then on the selection no
    /// longer says what it was. (Review 27.11: kept only in memory, it was
    /// gone after «switch on, quit» for everyone coming from a build that
    /// didn't keep it, and the second block named the default provider.)
    ///
    /// No selection kept means the default was in use, and it was kept as
    /// the own provider at that launch: that one stays, so a default that
    /// changes (Anthropic on macOS 14/15 until 13.12.2026) doesn't move
    /// someone who had it working. A selection that no longer names a
    /// provider — `appleIntelligence`, removed 13.12.2026 — gets
    /// `fallback`, and an own one like it `ownFallback`. Either way the
    /// selection is written then, so the next launch reads the same.
    func load(
        default fallback: SummaryProviderKind, ownDefault ownFallback: SummaryProviderKind? = nil
    ) -> SummaryProviderChoice {
        let kept = kind(Self.ownKey)
        let storedSelection = defaults.string(forKey: Self.selectedKey)
        let selected: SummaryProviderKind
        if let stored = storedSelection.flatMap(SummaryProviderKind.init(rawValue:)) {
            selected = stored
        } else {
            selected = (storedSelection == nil ? kept : nil) ?? fallback
            defaults.set(selected.rawValue, forKey: Self.selectedKey)
        }
        let ownDefault = ownFallback ?? fallback
        let own = Summarizer.ownProvider(stored: kept, selected: selected, default: ownDefault)
        if own != kept { defaults.set(own.rawValue, forKey: Self.ownKey) }
        let interactive = kind(Self.interactiveKey)
        return SummaryProviderChoice(
            selected: selected, own: own,
            interactiveFallback: interactive == .daisyLocal || interactive == .daisySubscription ? nil : interactive)
    }

    func save(_ choice: SummaryProviderChoice) {
        defaults.set(choice.selected.rawValue, forKey: Self.selectedKey)
        defaults.set(choice.own.rawValue, forKey: Self.ownKey)
        defaults.set(choice.interactiveFallback?.rawValue, forKey: Self.interactiveKey)
    }

    private func kind(_ key: String) -> SummaryProviderKind? {
        defaults.string(forKey: key).flatMap(SummaryProviderKind.init(rawValue:))
    }
}
