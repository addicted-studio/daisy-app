// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationBloom.swift
//  Daisy
//
//  Bloom: the words Parakeet misheard put right on this Mac. It doesn't
//  rewrite and doesn't remember terms: the dictionary offers the terms
//  that sound like what was heard (`BloomCandidates`), and a small
//  classifier says, for each offer, whether the term belongs in that
//  sentence. Only offers it is sure of (≥ 0.5, the best per span) are
//  put in. A term the person adds to the vocabulary works at once.
//
//  13.12.2026: the classifier replaces Bloom's 2B model with its LoRA. It
//  is multilingual-e5-small fine-tuned as a cross-encoder on Daisy's 12
//  dictation languages (scripts/bloom: Fable-written sentences, voiced by
//  macOS and heard back by Parakeet, or Whisper for ja/ko/zh), word
//  embeddings at 4 bits and the rest at 8 — 77 MB, ~6 ms a phrase. It
//  runs in the DaisyLLM helper beside, not instead of, the local model.
//
//  Measured on phrases it never saw (results-2026-12-13.txt): Egor's 50
//  live phrases 27 → 42 of 53 terms (rules alone 19.2% WER, with Bloom
//  14.8%); English 32 → 79 of 92; Ukrainian 22 → 62 of 71, German 37 →
//  59 of 68, Japanese 37 → 72 of 81, Chinese 15 → 61 of 70. It changes
//  about one plain sentence in twenty.
//
//  On by default on Apple silicon, the classifier fetched from our mirror
//  the first time dictation starts (`prepare`). Nothing leaves the Mac. A
//  dictation never waits on it for long: it is warmed when dictation
//  starts (`warm`), and an answer later than the deadline is dropped. Most
//  dictations have no candidate and never reach it.
//
//  The log carries times and counts only, never a word said.
//

import DaisyCore
import DaisyLLMKit
import Foundation
import os

nonisolated enum DictationBloom {
    static let enabledKey = "daisy.dictationBloom.enabled"
    /// On unless the person turned it off.
    static let enabledByDefault = true
    private static let log = Logger(subsystem: "app.essazanov.Daisy", category: "DictationBloom")

    /// How long a dictation may wait for the classifier once it is loaded:
    /// ~10 ms a phrase; the rest is the helper waking up.
    static let deadline: Duration = .milliseconds(1500)
    /// What the classifier must be sure of, as measured.
    static let threshold = 0.5

    /// The 12 languages it was trained on.
    static let languages: Set<String> = ["ru", "en", "uk", "de", "es", "fr", "it", "pt", "pl", "ja", "ko", "zh"]

    /// Its name on our mirror (models.mydaisy.io/daisy/…). The second
    /// classifier (18.12.2026, names of people and pets left alone) has its
    /// own name: the mirror keeps one copy under a name, and the releases
    /// that pinned the first one still fetch it.
    static let repo = "daisy/bloom-classifier-2"
    static let files = ["config.json", "model.safetensors", "tokenizer.json", "tokenizer_config.json"]

    /// `.../Daisy/Models/llm/daisy/bloom-classifier-2`, beside the polish adapter.
    static var directory: URL? {
        LocalPolishAdapter.directory?.deletingLastPathComponent()
            .appendingPathComponent("bloom-classifier-2", isDirectory: true)
    }

    static var isInstalled: Bool {
        guard let directory else { return false }
        return files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    static var isAvailable: Bool { DaisyLLMClient.runsOnThisMac && isInstalled }

    static var isSwitchedOn: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? enabledByDefault
    }

    static var isEnabled: Bool { isSwitchedOn && isAvailable }

    // MARK: - The dictionary

    /// The trained dictionary of the language (bloom-dict[-xx].tsv in the
    /// app), the brand layer and the person's vocabulary. Built per
    /// dictation: it is small, and the vocabulary may have changed.
    @MainActor
    static func dictionary(language: String) -> BloomCandidates {
        var entries: [(spoken: String, written: String)] = []
        let name = language == "ru" ? "bloom-dict" : "bloom-dict-\(language)"
        if let url = Bundle.main.url(forResource: name, withExtension: "tsv"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                if parts.count == 2 { entries.append((String(parts[0]), String(parts[1]))) }
            }
        }
        for brand in BrandCorrections.entries {
            if language == "ru" {
                for stem in brand.stems { entries.append((stem, brand.latin)) }
            } else if brand.latin.unicodeScalars.allSatisfy({ $0.isASCII }) {
                entries.append((brand.latin, brand.latin))
            }
        }
        for rule in DictationDictionary.shared.replacements {
            let to = rule.to.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !to.isEmpty else { continue }
            let from = rule.from.trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append((from.isEmpty ? to : from, to))
        }
        return BloomCandidates(entries: entries, script: .init(language: language))
    }

    /// Bloom's 2B model and its LoRA, which the classifier replaced
    /// (Egor, 13.12.2026: «модель Qwen 2B для диктовки не нужна»). Only
    /// test Macs had them; ~1.3 GB that nothing reads any more.
    static func removeOldModel() {
        guard let old = LocalSummaryModel.directory?.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("bloom", isDirectory: true),
              FileManager.default.fileExists(atPath: old.path) else { return }
        try? FileManager.default.removeItem(at: old)
        log.notice("Bloom's old 2B model removed")
    }

    /// The first classifier (13.12.2026), 94 MB the second one replaced.
    static func removeFirstClassifier() {
        guard let old = directory?.deletingLastPathComponent()
            .appendingPathComponent("bloom-classifier", isDirectory: true),
              FileManager.default.fileExists(atPath: old.path) else { return }
        try? FileManager.default.removeItem(at: old)
        log.notice("Bloom's first classifier removed")
    }

    // MARK: - Running it

    private static let fetching = OSAllocatedUnfairLock(initialState: false)

    /// Fetches the classifier when it is switched on and not here yet, once
    /// at a time; a failure is tried again at the next dictation.
    static func prepare() {
        guard DaisyLLMClient.runsOnThisMac, isSwitchedOn, !isInstalled else { return }
        guard fetching.withLock({ busy in
            if busy { return false }
            busy = true
            return true
        }) else { return }
        Task.detached(priority: .utility) {
            defer { fetching.withLock { $0 = false } }
            do {
                try await MacModelHosting.fetch(.bloomClassifier)
                log.notice("Bloom classifier fetched")
            } catch {
                log.notice("Bloom classifier not fetched: \(String(describing: type(of: error)), privacy: .public)")
            }
        }
    }

    /// Loads the classifier in the helper while the person is still
    /// speaking, so the dictation's own request finds it ready.
    static func warm() {
        prepare()
        guard isEnabled, let request = request(pairs: [["Daisy", "Daisy"]]) else { return }
        Task.detached(priority: .utility) {
            _ = try? await DaisyLLMClient.shared.generate(request, timeout: .seconds(60))
        }
    }

    private static func request(pairs: [[String]]) -> DaisyLLMRequest? {
        guard isInstalled, let directory else { return nil }
        return DaisyLLMRequest(
            modelDirectory: directory.path, systemPrompt: "", userPrompt: "",
            limits: DaisyLLMLimits(maxOutputTokens: 1), classifierPairs: pairs)
    }

    /// How near the classifier's answers for one span count as a tie: it
    /// is sure of almost every term it takes (0.96–0.99), and then how
    /// alike they sound decides (15.12: «Кипиай» was Кипиани at 0.992
    /// over KPI at 0.985, though it is KPI said).
    static let closeCall = 0.05

    /// What to put in: for each span, its most likely term over the
    /// threshold — of terms about as likely, the one that sounds most
    /// like the span — in the order the spans were first picked.
    static func picks(_ candidates: [BloomCandidates.Candidate], scores: [Double],
                      threshold: Double = threshold) -> [(span: String, term: String)] {
        var order: [String] = []
        var over: [String: [(term: String, p: Double, sound: Double)]] = [:]
        for (c, p) in zip(candidates, scores) where p >= threshold {
            if over[c.span] == nil { order.append(c.span) }
            over[c.span, default: []].append((c.term, p, c.score))
        }
        return order.compactMap { span in
            guard let offers = over[span], let top = offers.map(\.p).max() else { return nil }
            let best = offers.filter { $0.p >= top - closeCall }.max { ($0.sound, $0.p) < ($1.sound, $1.p) }
            return best.map { (span, $0.term) }
        }
    }

    /// `text` with the terms Bloom found, or `text` itself.
    static func fix(_ text: String, force: Bool = false) async -> String {
        guard force ? isAvailable : isEnabled, text.count <= 600 else { return text }
        guard let language = language(of: text) else { return text }
        let dictionary = await dictionary(language: language)
        // A swear word is never a misheard term (14.12: «блять» → Claude),
        // nor is «футер» or «бейджи» (15.12: Flutter, Pidgo).
        let candidates = dictionary.sensibleCandidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }
        if ProcessInfo.processInfo.environment["DAISY_BLOOM_DEBUG"] != nil {
            print(language, candidates.map { "\($0.span) → \($0.term)" })
        }
        guard !candidates.isEmpty,
              let request = request(pairs: candidates.map { [BloomCandidates.mark(text, span: $0.span), $0.term] })
        else { return text }
        let started = ContinuousClock.now
        let scores: [Double]
        do {
            scores = try await DaisyLLMClient.shared.generate(request, timeout: deadline).scores ?? []
        } catch {
            log.notice("Bloom skipped after \(Self.ms(since: started), privacy: .public) ms: \(String(describing: type(of: error)), privacy: .public)")
            return text
        }
        guard scores.count == candidates.count else { return text }
        let picked = picks(candidates, scores: scores)
        let fixed = BloomCandidates.apply(picked, to: text, script: .init(language: language))
        log.notice("Bloom \(Self.ms(since: started), privacy: .public) ms, \(candidates.count, privacy: .public) candidates, \(picked.count, privacy: .public) put in")
        return fixed.isEmpty ? text : fixed
    }

    /// One of the 12, or nil. The language detector first; a text too
    /// short for it goes by its letters.
    static func language(of text: String) -> String? {
        if let code = LanguageDetector.detect(text) { return languages.contains(code) ? code : nil }
        let scalars = text.unicodeScalars
        if scalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja" }
        if scalars.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "ko" }
        if scalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) { return "zh" }
        let letters = scalars.filter(\.properties.isAlphabetic)
        let cyrillic = letters.filter { (0x0400...0x04FF).contains($0.value) }.count
        let latin = letters.filter { $0.isASCII }.count
        if cyrillic > latin {
            if text.contains(where: { "іїєґІЇЄҐ".contains($0) }) { return "uk" }
            return SpokenAbbreviations.looksRussian(text) ? "ru" : nil
        }
        return latin > 0 && latin == letters.count ? "en" : nil
    }

    static func ms(since start: ContinuousClock.Instant) -> Int {
        let d = ContinuousClock.now - start
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }

    // MARK: - Bench

    /// `Daisy --daisy-bloom-bench <in.jsonl> <out.jsonl>`: each `{"id","text"}`
    /// line (text after Daisy's rules) goes through `fix` as a dictation
    /// does, the switch aside; out gets `{"id","text","ms"}`. Before
    /// DaisyApp sets anything up, as DictationCleanupBench.
    static let benchFlag = "--daisy-bloom-bench"

    static func runBenchIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard let index = arguments.firstIndex(of: benchFlag), arguments.count > index + 2 else { return }
        let src = arguments[index + 1], dst = arguments[index + 2]
        Task.detached {
            if DaisyLLMClient.runsOnThisMac, !isInstalled {
                print("Fetching the classifier from the mirror…")
                do { try await MacModelHosting.fetch(.bloomClassifier) } catch { print("Fetch failed: \(error)"); exit(69) }
            }
            guard isAvailable else { print("Bloom is not available: its classifier is missing"); exit(78) }
            guard let text = try? String(contentsOfFile: src, encoding: .utf8) else { exit(66) }
            FileManager.default.createFile(atPath: dst, contents: nil)
            guard let out = FileHandle(forWritingAtPath: dst) else { exit(73) }
            for line in text.split(separator: "\n") {
                guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let id = row["id"] as? String, let input = row["text"] as? String else { continue }
                let started = ContinuousClock.now
                let fixed = await fix(input, force: true)
                let ms = Self.ms(since: started)
                if let data = try? JSONSerialization.data(withJSONObject: ["id": id, "text": fixed, "ms": ms]) {
                    out.write(data + Data("\n".utf8))
                }
                print("\(id) \(ms) ms")
            }
            exit(0)
        }
        dispatchMain()
    }
}
