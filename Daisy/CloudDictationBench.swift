// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudDictationBench.swift
//  Daisy
//
//  `Daisy --daisy-cloud-dictation-bench <wav folder> <out.jsonl> --base
//  <server>/v1 --token-file <file>`: every 16 kHz mono WAV in the folder is
//  dictated the way the app does it — a take from the key press, the
//  samples at the speed of speech, the key's release at the end, the wait,
//  this Mac's model when the cloud gave no text, then the rules and Bloom —
//  and the time from the release to the text is written down. Against a
//  local server (daisy-api, scripts/local-transcribe-server.ts) with the
//  real speech service.
//
//  `--local-only`: the same phrases through this Mac's model alone.
//  `--wait <ms>`: the wait after the release. `--no-terms`: no vocabulary.
//  `--vocabulary <file>`: terms from a file, one a line. `--unloaded`: this
//  Mac's model is not in memory at the start, as on a Mac short of memory.
//  `--cold-key`: no key kept ready, each press asks for its own.
//  Before DaisyApp sets anything up, as DictationBloom's bench.
//

import DaisyCore
import Foundation

enum CloudDictationBench {
    static let flag = "--daisy-cloud-dictation-bench"

    static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard let index = arguments.firstIndex(of: flag), arguments.count > index + 2 else { return }
        let folder = arguments[index + 1], dst = arguments[index + 2]
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.count > $0 + 1 ? arguments[$0 + 1] : nil }
        }
        let localOnly = arguments.contains("--local-only")
        let wait = value("--wait").flatMap(Double.init).map { $0 / 1000 } ?? CloudDictation.waitSeconds
        // The stream is told what a dictation tells it (`CloudDictation.streamTerms`).
        // `--vocabulary <file>`: more terms, one a line, to measure what a list does.
        let more = value("--vocabulary").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?
            .split(separator: "\n").map(String.init) ?? []
        let terms = arguments.contains("--no-terms") ? [] : CloudDictation.streamTerms + more
        let coldKey = arguments.contains("--cold-key")
        let language = value("--language")
        let token = value("--token-file").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard localOnly || (value("--base").flatMap(URL.init(string:)) != nil && token?.isEmpty == false) else {
            print("needs --base <url> and --token-file <file>, or --local-only")
            exit(64)
        }
        let client = CloudTranscriptionClient(base: value("--base").flatMap(URL.init(string:)) ?? DaisyAccountStore.base,
                                              session: .shared, token: { token })
        Task { @MainActor in
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".wav") }.sorted()
            FileManager.default.createFile(atPath: dst, contents: nil)
            guard !names.isEmpty, let out = FileHandle(forWritingAtPath: dst) else { exit(66) }
            print("\(names.count) phrases, \(terms.count) terms, wait \(Int(wait * 1000)) ms\(localOnly ? ", this Mac only" : "")")
            if DaisyLLMClient.runsOnThisMac, !DictationBloom.isInstalled { try? await MacModelHosting.fetch(.bloomClassifier) }
            if !localOnly {
                do {
                    let consent = try await client.dictationConsent()
                    if !consent.current { try await client.giveDictationConsent(version: consent.version) }
                } catch { print("consent: \(error)"); exit(69) }
            }
            // This Mac's model is in memory unless told otherwise, as on a
            // Mac with memory to spare.
            if !arguments.contains("--unloaded") { await ParakeetEngine.shared.ensureLoaded() }
            var ready: CloudDictationKey?
            var owed: [CloudDictationTake.Usage] = []
            for name in names {
                let id = String(name.dropLast(4))
                guard let samples = wavSamples(URL(fileURLWithPath: folder).appendingPathComponent(name)) else { continue }
                var row: [String: Any] = ["id": id, "audioSec": Double(samples.count) / 16_000]
                var raw = ""
                var take: CloudDictationTake?
                if !localOnly {
                    let kept = ready
                    ready = nil
                    let used = owed
                    owed = []
                    take = CloudDictationTake(
                        config: .init(languageHints: language.map { [$0] } ?? [], terms: terms),
                        key: {
                            if let kept { return kept }
                            let asked = ContinuousClock.now
                            do {
                                guard let key = try await client.dictationKey(used: used) else { throw CloudTranscriptionError.unreachable }
                                return key
                            } catch {
                                print("  no key after \(DictationBloom.ms(since: asked)) ms: \(error)")
                                throw error
                            }
                        })
                    if kept == nil { row["coldKey"] = true }
                    await take?.start()
                }
                // The hold: the microphone's batches, a tenth of a second each.
                let pressed = ContinuousClock.now
                var sent = 0
                while sent < samples.count {
                    let upto = min(samples.count, sent + 1_600)
                    take?.append(Array(samples[sent..<upto]))
                    sent = upto
                    try? await ContinuousClock().sleep(until: pressed + .milliseconds(sent / 16))
                }
                // The release.
                let released = ContinuousClock.now
                var engine = "local"
                if let take {
                    let outcome = await take.finish(within: wait)
                    row["cloudMs"] = DictationBloom.ms(since: released)
                    switch outcome {
                    case .text(let text):
                        raw = text
                        engine = "cloud"
                    case .failed(let reason):
                        row["fallback"] = reason.rawValue
                    }
                    if let usage = await take.usage { owed.append(usage) }
                }
                if engine == "local" {
                    let trim = await DictationSilenceTrim.run(samples)
                    raw = (try? await ParakeetEngine.shared.transcribe(samples: trim.samples)) ?? ""
                }
                row["recognizedMs"] = DictationBloom.ms(since: released)
                let ruled = DictationPaste.shared.correct(raw, counting: false)
                let fixed = await DictationBloom.fix(ruled, force: true)
                row["ms"] = DictationBloom.ms(since: released)
                row["engine"] = engine
                row["raw"] = raw
                row["rules"] = ruled
                row["text"] = fixed
                print("\(id) \(engine) \(row["ms"] ?? 0) ms\(row["fallback"].map { " (\($0))" } ?? "")")
                // As the app: the last key is reported and the next one asked for.
                if !localOnly, !coldKey {
                    let used = owed
                    owed = []
                    let asked = ContinuousClock.now
                    do {
                        ready = try await client.dictationKey(used: used)
                        row["nextKeyMs"] = DictationBloom.ms(since: asked)
                    } catch {
                        owed = used
                        print("  no next key after \(DictationBloom.ms(since: asked)) ms: \(error)")
                    }
                }
                if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
                    out.write(data + Data("\n".utf8))
                }
            }
            if !localOnly {
                if let ready { owed.append(.init(keyID: ready.id, seconds: 0)) }
                _ = try? await client.dictationKey(used: owed, next: false)
            }
            exit(0)
        }
        dispatchMain()
    }

    /// 16-bit PCM from a WAV file's `data` chunk, as samples in -1...1.
    nonisolated static func wavSamples(_ url: URL) -> [Float]? {
        guard let file = try? Data(contentsOf: url), file.count > 44 else { return nil }
        var at = 12
        while at + 8 <= file.count {
            let size = Int(file.subdata(in: at + 4..<at + 8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
            if String(decoding: file.subdata(in: at..<at + 4), as: UTF8.self) == "data" {
                let end = min(file.count, at + 8 + size)
                return file.subdata(in: at + 8..<end).withUnsafeBytes { raw in
                    (0..<raw.count / 2).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32_768 }
                }
            }
            at += 8 + size + size % 2
        }
        return nil
    }
}
