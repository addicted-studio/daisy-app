// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationBloom.swift
//  Daisy
//
//  Bloom (09.12.2026): the words Parakeet misheard put right on this Mac,
//  by Daisy's local model with a small LoRA adapter on it
//  (scripts/bloom). It doesn't rewrite and doesn't remember terms: the
//  dictionary offers the terms that sound like what was heard
//  (`BloomCandidates`), the model picks the ones that fit the sentence,
//  and only those changes are kept (`BloomCandidates.merge`). A term the
//  person adds to the vocabulary works at once.
//
//  Bloom runs on its own small model, Qwen 3.5 2B (4-bit), with one LoRA
//  adapter for Russian and English (12.12: rank 16, all 24 layers, lr
//  3e-5, step 1300, on the Qwen- and Fable-written sentences plus English).
//  The 4B local model was a little more accurate (48 of 53 terms against
//  44) but twice as slow, and a dictation feels the wait more than a term.
//
//  Off by default, and only with the model and the adapter in
//  `~/Library/Application Support/Daisy/Models/llm/bloom/{model,adapter}`.
//  Nothing leaves the Mac. A dictation never waits on it for long: the
//  model is warmed when dictation starts (`warm`), and an answer later
//  than the deadline is dropped. Most dictations have no candidate and
//  never reach the model. The helper holds one model at a time, so a
//  meeting summary on the 4B in between costs the next dictation a reload.
//
//  Live voice, Egor's 50 phrases: rules alone 19.2% WER and 27 of 53
//  terms; with Bloom 2B 11.5% and 44 of 53 (scripts/bloom, 12.12).
//
//  The log carries times and counts only, never a word said.
//

import DaisyCore
import DaisyLLMKit
import Foundation
import os

nonisolated enum DictationBloom {
    static let enabledKey = "daisy.dictationBloom.enabled"
    private static let log = Logger(subsystem: "app.essazanov.Daisy", category: "DictationBloom")

    /// How long a dictation may wait for the model once it is loaded:
    /// ~0.3–0.6 s a phrase on an M-series Mac.
    static let deadline: Duration = .milliseconds(2500)

    /// `.../Daisy/Models/llm/bloom`: `model` (Qwen3.5-2B-MLX-4bit, as on
    /// Hugging Face) and `adapter` (adapter_config.json and
    /// adapters.safetensors, as mlx_lm writes them).
    static var directory: URL? {
        LocalSummaryModel.directory?.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("bloom", isDirectory: true)
    }

    static var modelDirectory: URL? { directory?.appendingPathComponent("model", isDirectory: true) }
    static var adapterDirectory: URL? { directory?.appendingPathComponent("adapter", isDirectory: true) }

    static var isInstalled: Bool {
        guard let model = modelDirectory, let adapter = adapterDirectory else { return false }
        let fm = FileManager.default
        return fm.fileExists(atPath: model.appendingPathComponent("model.safetensors").path)
            && fm.fileExists(atPath: model.appendingPathComponent("tokenizer.json").path)
            && fm.fileExists(atPath: adapter.appendingPathComponent("adapter_config.json").path)
            && fm.fileExists(atPath: adapter.appendingPathComponent("adapters.safetensors").path)
    }

    static var isAvailable: Bool { DaisyLLMClient.runsOnThisMac && isInstalled }

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey) && isAvailable
    }

    // MARK: - The prompt, as the adapter was trained

    static func prompt(_ text: String, _ candidates: [BloomCandidates.Candidate]) -> String {
        let offers = candidates.map { "\($0.span) → \($0.term)" }.joined(separator: "; ")
        return "Исправь ошибки распознавания речи. Меняй слово только на кандидата из списка, и только если "
            + "он подходит по смыслу. Иначе оставь как есть.\n"
            + "Кандидаты: \(offers.isEmpty ? "нет" : offers)\nТекст: \(text)\nИсправлено:"
    }

    // MARK: - The dictionary

    /// The trained dictionary (bloom-dict.tsv in the app), the brand layer
    /// and the person's vocabulary. Built per dictation: it is small, and
    /// the vocabulary may have changed.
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
        return BloomCandidates(entries: entries)
    }

    // MARK: - Running it

    /// Loads the model and the adapter in the helper while the person is
    /// still speaking, so the dictation's own request finds them ready.
    static func warm() {
        guard isEnabled, let request = request(prompt: "Текст:", language: "ru", maxTokens: 1) else { return }
        Task.detached(priority: .utility) {
            _ = try? await DaisyLLMClient.shared.generate(request, timeout: .seconds(120))
        }
    }

    private static func request(prompt: String, language: String, maxTokens: Int) -> DaisyLLMRequest? {
        guard isInstalled, let model = modelDirectory, let adapter = adapterDirectory else { return nil }
        return DaisyLLMRequest(
            modelDirectory: model.path, systemPrompt: "", userPrompt: prompt, language: language,
            limits: DaisyLLMLimits(maxOutputTokens: maxTokens, maxPromptTokens: 2048, prefillStepSize: 512),
            adapterDirectory: adapter.path, completion: true)
    }

    /// `text` with the terms Bloom found, or `text` itself.
    static func fix(_ text: String, force: Bool = false) async -> String {
        guard force ? isAvailable : isEnabled, text.count <= 600 else { return text }
        guard let language = language(of: text) else { return text }
        let dictionary = await dictionary(language: language)
        let candidates = dictionary.candidates(in: text)
        if ProcessInfo.processInfo.environment["DAISY_BLOOM_DEBUG"] != nil {
            print(language, candidates.map { "\($0.span) → \($0.term)" })
        }
        guard !candidates.isEmpty,
              let request = request(prompt: prompt(text, candidates), language: language, maxTokens: 160) else { return text }
        let started = ContinuousClock.now
        let answer: String
        do {
            answer = try await DaisyLLMClient.shared.generate(request, timeout: deadline).text
        } catch {
            log.notice("Bloom skipped after \(Self.ms(since: started), privacy: .public) ms: \(String(describing: type(of: error)), privacy: .public)")
            return text
        }
        let kept = BloomCandidates.merge(input: text, answer: answer, candidates: candidates)
        log.notice("Bloom \(Self.ms(since: started), privacy: .public) ms, \(candidates.count, privacy: .public) candidates, \(kept == text ? "unchanged" : "fixed", privacy: .public)")
        return kept.isEmpty ? text : kept
    }

    /// "ru" for a text mostly in Cyrillic that is Russian («Скинь в Figma»),
    /// "en" for one in Latin letters only, nil for anything else.
    static func language(of text: String) -> String? {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        let cyrillic = letters.filter { (0x0400...0x04FF).contains($0.value) }.count
        let latin = letters.filter { $0.isASCII }.count
        if cyrillic > latin { return SpokenAbbreviations.looksRussian(text) ? "ru" : nil }
        return latin > 0 && latin == letters.count ? "en" : nil
    }

    private static func ms(since start: ContinuousClock.Instant) -> Int {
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
            guard isAvailable else { print("Bloom is not available: its model or adapter is missing"); exit(78) }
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
