// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SummaryProviderBlocksTests.swift
//  DaisyTests
//
//  Settings → AI in two blocks (Egor 27.11): the Daisy Subscription with
//  «Summaries are written by» (a switch until 30.11), and one's own
//  provider, set up whoever writes. The rules behind the choice, held as
//  pure functions and as `SummaryProviderChoice` because `Summarizer`
//  reads the person's defaults.
//

import Foundation
import Testing
@testable import Daisy

@Suite("Settings → AI: the subscription's block and the own provider's")
struct SummaryProviderBlocksTests {
    @Test("the own provider is the one selected; the kept one only while the subscription writes")
    func ownProviderAtLaunch() {
        #expect(Summarizer.ownProvider(stored: .openai, selected: .daisySubscription, default: .anthropic) == .openai)
        // A kept value gone stale (the selection written by another build, or by hand) doesn't win.
        #expect(Summarizer.ownProvider(stored: .openai, selected: .ollama, default: .anthropic) == .ollama)
        #expect(Summarizer.ownProvider(stored: .openai, selected: .daisyLocal, default: .anthropic) == .daisyLocal)
        #expect(Summarizer.ownProvider(stored: nil, selected: .ollama, default: .anthropic) == .ollama)
    }

    @Test("the subscription is never the own provider: a subscriber from 1.0.8.58 gets the default")
    func subscriptionIsNeverTheOwnProvider() {
        #expect(Summarizer.ownProvider(stored: nil, selected: .daisySubscription, default: .anthropic) == .anthropic)
        #expect(Summarizer.ownProvider(stored: .daisySubscription, selected: .daisySubscription, default: .gemini) == .gemini)
        #expect(Summarizer.ownProvider(stored: .daisySubscription, selected: .openai, default: .anthropic) == .openai)
    }

    @Test("the picker offers one's own providers, never the subscription")
    func pickerOffersOwnProviders() {
        for selected in SummaryProviderKind.allCases {
            let offered = Summarizer.offeredProviders(selected: selected)
            #expect(!offered.contains(.daisySubscription))
            #expect(offered.contains(.daisyLocal) == (selected == .daisyLocal))
            #expect(offered.contains(.anthropic) && offered.contains(.openai))
        }
    }

    @Test("switching the subscription off onto the local model doesn't leave Daisy key commands on Daisy's server")
    func subscriptionIsNeverTheInteractiveFallback() {
        #expect(!Summarizer.keepsAsInteractiveFallback(old: .daisySubscription, new: .daisyLocal))
        #expect(Summarizer.keepsAsInteractiveFallback(old: .openai, new: .daisyLocal))
        #expect(!Summarizer.keepsAsInteractiveFallback(old: .daisyLocal, new: .daisyLocal))
        #expect(!Summarizer.keepsAsInteractiveFallback(old: .openai, new: .anthropic))
    }

    @Test("links about the provider land on the block that writes")
    @MainActor
    func linksLandOnTheBlockInUse() {
        #expect(SettingsRow.summaryProvider(for: .daisySubscription) == .daisySubscription)
        for kind in SummaryProviderKind.allCases where kind != .daisySubscription {
            #expect(SettingsRow.summaryProvider(for: kind) == .summaryProvider)
        }
        #expect(SettingsRow.daisySubscription.path == "Settings → Subscription → Daisy Subscription")
        #expect(EndOfDaySummaries.failureText(meetingsFailed: true, row: .daisySubscription).hasSuffix("check Settings → Subscription → Daisy Subscription."))
    }

    // MARK: Across launches (`SummaryProviderChoiceStore`, on defaults of the test's own)

    private let scratch = ScratchDefaults("SummaryProviderBlocks")

    @Test("coming from a build that didn't keep the own provider: switch on, quit, and it is still there")
    func ownProviderOutlivesARelaunch() {
        let defaults = scratch.make()
        defaults.set(SummaryProviderKind.openai.rawValue, forKey: SummaryProviderChoiceStore.selectedKey)
        let store = SummaryProviderChoiceStore(defaults: defaults)

        // First launch of this build: nothing kept yet.
        let launched = store.load(default: .anthropic)
        #expect(launched == SummaryProviderChoice(selected: .openai, own: .openai, interactiveFallback: nil))
        // The switch on (by hand, or by a payment).
        let onSubscription = launched.usingDaisySubscription(true)
        store.save(onSubscription)
        #expect(onSubscription.selected == .daisySubscription && onSubscription.own == .openai)

        // The next launch.
        let relaunched = SummaryProviderChoiceStore(defaults: defaults).load(default: .anthropic)
        #expect(relaunched == onSubscription)
        // The switch off: back on the provider from before.
        #expect(relaunched.usingDaisySubscription(false).selected == .openai)
    }

    @Test("the own provider is in the defaults from the first launch, before any switch")
    func ownProviderIsWrittenAtLaunch() {
        let defaults = scratch.make()
        defaults.set(SummaryProviderKind.ollama.rawValue, forKey: SummaryProviderChoiceStore.selectedKey)
        _ = SummaryProviderChoiceStore(defaults: defaults).load(default: .anthropic)
        #expect(defaults.string(forKey: SummaryProviderChoiceStore.ownKey) == SummaryProviderKind.ollama.rawValue)

        // Nothing chosen at all: the default, and it is kept too.
        let empty = scratch.make()
        #expect(SummaryProviderChoiceStore(defaults: empty).load(default: .anthropic).own == .anthropic)
        #expect(empty.string(forKey: SummaryProviderChoiceStore.ownKey) == SummaryProviderKind.anthropic.rawValue)
        // The selection is written too, so a default that changes doesn't move the person.
        #expect(empty.string(forKey: SummaryProviderChoiceStore.selectedKey) == SummaryProviderKind.anthropic.rawValue)
    }

    @Test("Apple Intelligence kept from before 13.12 loads as the Daisy Subscription, and stays so")
    func appleIntelligenceLoadsAsTheDefault() {
        // Chosen, or the macOS 26 default kept as the own provider at a launch.
        for selected in ["appleIntelligence", nil] {
            let defaults = scratch.make()
            if let selected { defaults.set(selected, forKey: SummaryProviderChoiceStore.selectedKey) }
            defaults.set("appleIntelligence", forKey: SummaryProviderChoiceStore.ownKey)
            defaults.set("appleIntelligence", forKey: SummaryProviderChoiceStore.interactiveKey)
            let expected = SummaryProviderChoice(selected: .daisySubscription, own: .anthropic, interactiveFallback: nil)
            #expect(SummaryProviderChoiceStore(defaults: defaults)
                .load(default: Summarizer.defaultProviderKind, ownDefault: Summarizer.defaultOwnProviderKind) == expected)
            #expect(SummaryProviderChoiceStore(defaults: defaults)
                .load(default: Summarizer.defaultProviderKind, ownDefault: Summarizer.defaultOwnProviderKind) == expected)
        }
        #expect(Summarizer.defaultProviderKind == .daisySubscription)
        #expect(SummaryProviderKind(rawValue: "appleIntelligence") == nil)
    }

    @Test("someone on the old default of macOS 14/15 keeps Anthropic, not the new default")
    func oldDefaultStays() {
        let defaults = scratch.make()
        defaults.set(SummaryProviderKind.anthropic.rawValue, forKey: SummaryProviderChoiceStore.ownKey)
        let choice = SummaryProviderChoiceStore(defaults: defaults)
            .load(default: Summarizer.defaultProviderKind, ownDefault: Summarizer.defaultOwnProviderKind)
        #expect(choice == SummaryProviderChoice(selected: .anthropic, own: .anthropic, interactiveFallback: nil))
    }

    @Test("a Summarizer on defaults that say Apple Intelligence picks the subscription, not an empty picker")
    @MainActor
    func summarizerMigratesAppleIntelligence() {
        let defaults = scratch.make()
        defaults.set("appleIntelligence", forKey: SummaryProviderChoiceStore.selectedKey)
        defaults.set("appleIntelligence", forKey: SummaryProviderChoiceStore.ownKey)
        let summarizer = Summarizer(readinessOverride: { .ready }, recheckDelays: [], defaults: defaults)
        #expect(summarizer.providerKind == .daisySubscription)
        #expect(summarizer.ownProviderKind == .anthropic)
        #expect(Summarizer.offeredProviders(selected: summarizer.ownProviderKind).contains(summarizer.ownProviderKind))
    }

    @Test("a kept own provider gone stale is put right on disk, not only in memory")
    func staleOwnProviderIsRewritten() {
        let defaults = scratch.make()
        // The selection changed by another build after the own one was kept.
        defaults.set(SummaryProviderKind.gemini.rawValue, forKey: SummaryProviderChoiceStore.selectedKey)
        defaults.set(SummaryProviderKind.openai.rawValue, forKey: SummaryProviderChoiceStore.ownKey)
        let store = SummaryProviderChoiceStore(defaults: defaults)
        let launched = store.load(default: .anthropic)
        #expect(launched.own == .gemini)
        #expect(defaults.string(forKey: SummaryProviderChoiceStore.ownKey) == SummaryProviderKind.gemini.rawValue)

        store.save(launched.usingDaisySubscription(true))
        let relaunched = SummaryProviderChoiceStore(defaults: defaults).load(default: .anthropic)
        #expect(relaunched.own == .gemini)
        #expect(relaunched.usingDaisySubscription(false).selected == .gemini)
    }

    @Test("a round trip of the switch changes nothing else; choosing a provider while off moves the own one")
    func switchRoundTrip() {
        let start = SummaryProviderChoice(selected: .daisyLocal, own: .daisyLocal, interactiveFallback: .anthropic)
        let on = start.usingDaisySubscription(true)
        #expect(on == SummaryProviderChoice(selected: .daisySubscription, own: .daisyLocal, interactiveFallback: .anthropic))
        // Back onto the local model: the subscription isn't kept for Daisy key commands.
        #expect(on.usingDaisySubscription(false) == start)
        // On twice, off twice: the same.
        #expect(on.usingDaisySubscription(true) == on)
        #expect(start.usingDaisySubscription(false) == start)

        let moved = start.selecting(.openai)
        #expect(moved == SummaryProviderChoice(selected: .openai, own: .openai, interactiveFallback: .anthropic))
        // The local model after a cloud provider keeps that provider for the interactive route.
        #expect(moved.selecting(.daisyLocal).interactiveFallback == .openai)
    }

    // MARK: Picking one's own provider while the subscription writes (Egor 30.11)

    @Test("while the subscription writes, picking a provider moves only the own one")
    func choosingOwnWhileSubscriptionWrites() {
        let on = SummaryProviderChoice(selected: .daisySubscription, own: .openai, interactiveFallback: nil)
        let picked = on.choosingOwn(.ollama)
        #expect(picked == SummaryProviderChoice(selected: .daisySubscription, own: .ollama, interactiveFallback: nil))
        // «Your provider» then writes with the one just picked.
        #expect(picked.usingDaisySubscription(false).selected == .ollama)
        #expect(picked.usingDaisySubscription(false).own == .ollama)
        // The same one again changes nothing.
        #expect(picked.choosingOwn(.ollama) == picked)
    }

    @Test("the subscription is never picked as the own provider")
    func subscriptionIsNeverChosenAsOwn() {
        let on = SummaryProviderChoice(selected: .daisySubscription, own: .anthropic, interactiveFallback: .openai)
        #expect(on.choosingOwn(.daisySubscription) == on)
        let off = SummaryProviderChoice(selected: .gemini, own: .gemini, interactiveFallback: nil)
        #expect(off.choosingOwn(.daisySubscription) == off)
    }

    @Test("with one's own provider writing, picking one selects it, as before")
    func choosingOwnWhileOwnWrites() {
        let off = SummaryProviderChoice(selected: .openai, own: .openai, interactiveFallback: nil)
        #expect(off.choosingOwn(.anthropic) == off.selecting(.anthropic))
        #expect(off.choosingOwn(.anthropic) == SummaryProviderChoice(selected: .anthropic, own: .anthropic, interactiveFallback: nil))
        #expect(off.choosingOwn(.daisyLocal).interactiveFallback == .openai)
    }

    @Test("the local model picked while the subscription writes keeps the own provider it replaces, never the subscription")
    func localModelChosenAsOwnKeepsItsFallback() {
        let on = SummaryProviderChoice(selected: .daisySubscription, own: .openai, interactiveFallback: nil)
        let local = on.choosingOwn(.daisyLocal)
        #expect(local == SummaryProviderChoice(selected: .daisySubscription, own: .daisyLocal, interactiveFallback: .openai))
        // «Your provider»: the local model writes, Daisy key commands go to
        // the provider chosen before it, not to Daisy's server.
        let back = local.usingDaisySubscription(false)
        #expect(back == SummaryProviderChoice(selected: .daisyLocal, own: .daisyLocal, interactiveFallback: .openai))
        #expect(Summarizer.provider(for: .interactive, chosen: back.selected, interactiveFallback: back.interactiveFallback) == .openai)
        // Leaving the local model for another own one keeps the fallback as it was.
        #expect(local.choosingOwn(.gemini) == SummaryProviderChoice(selected: .daisySubscription, own: .gemini, interactiveFallback: .openai))
    }

    @Test("an own provider picked while the subscription writes is there after a relaunch")
    func ownProviderPickedUnderSubscriptionOutlivesARelaunch() {
        let defaults = scratch.make()
        let store = SummaryProviderChoiceStore(defaults: defaults)
        store.save(SummaryProviderChoice(selected: .daisySubscription, own: .anthropic, interactiveFallback: nil))
        store.save(store.load(default: .anthropic).choosingOwn(.lmStudio))

        let relaunched = SummaryProviderChoiceStore(defaults: defaults).load(default: .anthropic)
        #expect(relaunched == SummaryProviderChoice(selected: .daisySubscription, own: .lmStudio, interactiveFallback: nil))
        #expect(defaults.string(forKey: SummaryProviderChoiceStore.selectedKey) == SummaryProviderKind.daisySubscription.rawValue)
        #expect(relaunched.usingDaisySubscription(false).selected == .lmStudio)
    }

    @Test("the choice's strings are in the catalog, and the hidden own block's are gone")
    @MainActor
    func ownBlockCaption() throws {
        #expect(SummaryWriterCopy.subscriptionNotWriting(ownProvider: "Ollama").contains("Ollama"))

        // Every string of the choice is in the catalog, in Russian.
        let catalog = try Self.catalogRU()
        for key in [
            "Summaries, commands and fixes", "In the cloud", "On this Mac", "Daisy Subscription",
            "The subscription is active, but summaries are written by %@. Choose “Daisy Subscription” in Settings → Meetings to write them on the subscription",
        ] {
            let ru = try #require(catalog[key], "\(key) is not in the catalog")
            #expect(!(ru ?? "").isEmpty, "\(key) has no Russian")
        }
        // The own provider's block is not drawn while the subscription
        // writes (Egor 22.12), so what it said then is gone.
        #expect(catalog["With this provider"] == nil)
        #expect(catalog["Summaries are written on the Daisy Subscription now. Choose “Your provider” above to write them with this one"] == nil)
        // Daisy's local model is not named for what it is underneath.
        #expect(!catalog.keys.contains { $0.contains("Daisy’s own model, %@") })
        #expect(TokenLedger.friendlyModelName("Qwen 3.5 4B", provider: .daisyLocal) == SummaryProviderKind.daisyLocal.shortName)
        // One menu chooses who writes (02.01.2027): the choice of two is gone.
        #expect(catalog["Your provider"] == nil)
        // The switch's strings are gone with it.
        #expect(catalog["Write summaries on the Daisy Subscription"] == nil)
    }

    /// key → RU value, read from the catalog as SettingsWordsTests does.
    private static func catalogRU() throws -> [String: String?] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Daisy/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: [String: Any]])
        return strings.mapValues { entry in
            (((entry["localizations"] as? [String: Any])?["ru"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        }
    }

    // MARK: `Summarizer.chooseOwnProvider`, on scratch defaults

    @MainActor
    private func summarizer(selected: SummaryProviderKind, own: SummaryProviderKind) -> (Summarizer, UserDefaults) {
        let defaults = scratch.make()
        SummaryProviderChoiceStore(defaults: defaults)
            .save(SummaryProviderChoice(selected: selected, own: own, interactiveFallback: nil))
        return (Summarizer(readinessOverride: { .ready }, recheckDelays: [], defaults: defaults), defaults)
    }

    @Test("while the subscription writes, the model's pick moves the own provider only, and is kept")
    @MainActor
    func chooseOwnProviderWhileSubscriptionWrites() {
        let (summarizer, defaults) = summarizer(selected: .daisySubscription, own: .openai)
        // A yes to send voice notes to the provider in use.
        let voiceNotes = VoiceNoteCloudSwitch(defaults: defaults)
        voiceNotes.set(true, provider: summarizer.voiceNoteDestination)

        summarizer.chooseOwnProvider(.anthropic)
        #expect(summarizer.providerKind == .daisySubscription)
        #expect(summarizer.usesDaisySubscription)
        #expect(summarizer.ownProviderKind == .anthropic)
        #expect(SummaryProviderChoiceStore(defaults: defaults).load(default: .gemini)
                == SummaryProviderChoice(selected: .daisySubscription, own: .anthropic, interactiveFallback: nil))
        #expect(voiceNotes.isOn(for: summarizer.voiceNoteDestination))

        // Never the subscription as the own provider.
        summarizer.chooseOwnProvider(.daisySubscription)
        #expect(summarizer.ownProviderKind == .anthropic)

        // «Your provider»: the one just picked writes.
        summarizer.usesDaisySubscription = false
        #expect(summarizer.providerKind == .anthropic)
    }

    @Test("with the own provider writing, the model's pick selects it, as before")
    @MainActor
    func chooseOwnProviderWhileOwnWrites() {
        let (summarizer, defaults) = summarizer(selected: .openai, own: .openai)
        let voiceNotes = VoiceNoteCloudSwitch(defaults: defaults)
        voiceNotes.set(true, provider: summarizer.voiceNoteDestination)

        summarizer.chooseOwnProvider(.gemini)
        #expect(summarizer.providerKind == .gemini)
        #expect(summarizer.ownProviderKind == .gemini)
        #expect(SummaryProviderChoiceStore(defaults: defaults).load(default: .anthropic).selected == .gemini)
        // As selecting always did: the yes given to the old provider goes.
        #expect(voiceNotes.grant == nil)
    }

    @Test("a kept interactive provider that can't be one is dropped at launch")
    func interactiveFallbackAtLaunch() {
        for (kept, expected) in [(SummaryProviderKind.daisySubscription, SummaryProviderKind?.none), (.daisyLocal, nil), (.openai, .openai)] {
            let defaults = scratch.make()
            defaults.set(SummaryProviderKind.daisyLocal.rawValue, forKey: SummaryProviderChoiceStore.selectedKey)
            defaults.set(kept.rawValue, forKey: SummaryProviderChoiceStore.interactiveKey)
            #expect(SummaryProviderChoiceStore(defaults: defaults).load(default: .anthropic).interactiveFallback == expected)
        }
    }
}
