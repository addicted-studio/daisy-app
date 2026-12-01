// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  FinalPassMeasureTests.swift
//  DaisyTests
//
//  Opt-in measuring run of the stored-audio final pass (01.12.2026), the
//  production path (`SessionAudioProcessing.transcribeChannel`, the real
//  Whisper model and speech detector) over a session folder's two tracks.
//  Normal test runs return at once. Started with
//
//    TEST_RUNNER_DAISY_PASS_MEASURE_DIR=<session folder>
//    TEST_RUNNER_DAISY_PASS_MEASURE_OUT=<json file>
//
//  It reads the audio in place and writes nothing beside it (no
//  checkpoint, no transcript). The JSON holds numbers only — durations,
//  counts, a histogram of speech-span lengths, fallbacks by reason — never
//  a word of what was said.
//

import enum DaisyCore.RepetitionLoop
import WhisperKit
import Foundation
import Testing
@testable import Daisy

@MainActor
@Suite("Final pass: measuring run")
struct FinalPassMeasureTests {
    nonisolated final class FallbackCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var reasons: [String: Int] = [:]
        private var attempts: [Int: Int] = [:]

        /// «Fallback #2 (logProbThreshold)» — the number and the reason.
        func note(_ message: String) {
            guard let hash = message.range(of: "Fallback #") else { return }
            let rest = message[hash.upperBound...]
            let number = Int(rest.prefix { $0.isNumber }) ?? 0
            let reason = rest.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }
            lock.withLock {
                reasons[String(reason), default: 0] += 1
                attempts[number, default: 0] += 1
            }
        }

        var snapshot: (reasons: [String: Int], attempts: [Int: Int]) {
            lock.withLock { (reasons, attempts) }
        }
    }

    struct TrackNumbers: Codable {
        var audioSeconds: Double
        var wallSeconds: Double
        var blocks: Int
        var spans: Int
        var rescuePieces: Int
        var spanSecondsHistogram: [String: Int]
        var spanDecodeSeconds: Double
        var rescueDecodeSeconds: Double
        var spansWithFallback: Int
        var fallbacksBySpanSeconds: [String: Int]
        var fallbackPasses: Int
        var segments: Int
        var characters: Int
        var repeatLoopsKept: Int
        /// Against the shipped pass, per minute of audio (bags of words,
        /// nothing leaves the process): the share of its words this one
        /// also has, the share of this one's words it has, and the minutes
        /// where this one has under half of its words.
        var agreement: Agreement?
    }

    struct Agreement: Codable {
        var recallOfBase: Double
        var precisionAgainstBase: Double
        var baseWords: Int
        var words: Int
        var minutesUnderHalf: Int
        var minutesWithSpeech: Int
    }

    nonisolated static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    nonisolated static func bags(_ segments: [TranscriptSegment]) -> [Int: [String: Int]] {
        var bins: [Int: [String: Int]] = [:]
        for segment in segments {
            let bin = Int(segment.startSec / 60)
            for word in words(segment.text) { bins[bin, default: [:]][word, default: 0] += 1 }
        }
        return bins
    }

    nonisolated static func agreement(base: [TranscriptSegment], other: [TranscriptSegment]) -> Agreement {
        let a = bags(base), b = bags(other)
        var common = 0, baseWords = 0, words = 0, under = 0, minutes = 0
        for bin in Set(a.keys).union(b.keys) {
            let x = a[bin] ?? [:], y = b[bin] ?? [:]
            let nx = x.values.reduce(0, +), ny = y.values.reduce(0, +)
            // A word said at a minute's edge may land in the next bin.
            let neighbours = (b[bin - 1] ?? [:]).merging(b[bin + 1] ?? [:], uniquingKeysWith: +).merging(y, uniquingKeysWith: +)
            let c = x.reduce(0) { $0 + min($1.value, neighbours[$1.key] ?? 0) }
            common += c; baseWords += nx; words += ny
            if nx >= 10 { minutes += 1; if Double(c) < 0.5 * Double(nx) { under += 1 } }
        }
        return Agreement(recallOfBase: baseWords > 0 ? Double(common) / Double(baseWords) : 1,
                         precisionAgainstBase: words > 0 ? Double(min(common, words)) / Double(words) : 1,
                         baseWords: baseWords, words: words, minutesUnderHalf: under, minutesWithSpeech: minutes)
    }

    struct Numbers: Codable {
        var machine: String
        var startedAt: String
        var totalAudioSeconds: Double
        var totalWallSeconds: Double
        var realTimeFactor: Double
        var tracks: [String: TrackNumbers]
        var fallbacksByReason: [String: Int]
        var fallbacksByAttempt: [String: Int]
        var modelLoadSeconds: Double
    }

    nonisolated static func bucket(_ seconds: Double) -> String {
        switch seconds {
        case ..<1: return "0-1"
        case ..<2: return "1-2"
        case ..<3: return "2-3"
        case ..<5: return "3-5"
        case ..<8: return "5-8"
        case ..<14.5: return "8-14"
        case ..<20: return "14-20"
        default: return "20-30"
        }
    }

    @Test("Measure the final pass over a session's two tracks when asked to")
    func measure() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["DAISY_PASS_MEASURE_DIR"], !folder.isEmpty,
              let out = environment["DAISY_PASS_MEASURE_OUT"], !out.isEmpty else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        let files = SessionAudioFiles.discover(in: directory)
        #expect(files.hasAny)

        let modelID = environment["DAISY_PASS_MEASURE_MODEL"] ?? WhisperEngine.defaultModelID
        let loadStarted = Date()
        await WhisperEngine.shared.ensureLoaded()
        _ = await WhisperEngine.shared.prepareSpeechDetection()
        let modelLoadSeconds = Date().timeIntervalSince(loadStarted)

        // «base» = the pass as shipped; «merge:<gap s>:<window s>» joins
        // neighbouring speech spans (`WhisperEngine.spanMerge`).
        let variants = (environment["DAISY_PASS_MEASURE_VARIANTS"] ?? "base")
            .split(separator: ",").map(String.init)
        var results: [String: Numbers] = [:]
        var baseSegments: [String: [TranscriptSegment]] = [:]
        let onlyTracks = environment["DAISY_PASS_MEASURE_TRACKS"].map { Set($0.split(separator: ",").map(String.init)) }
        defer {
            WhisperEngine.spanMerge = nil
            WhisperEngine.shortSpanFallbackCap = nil
        }
        for variant in variants {
            let parts = variant.split(separator: ":").compactMap { Double($0) }
            WhisperEngine.spanMerge = variant.hasPrefix("merge") && parts.count == 2
                ? .init(maxGapSeconds: parts[0], maxWindowSeconds: parts[1]) : nil
            // «cap:<under s>:<count>»
            WhisperEngine.shortSpanFallbackCap = variant.hasPrefix("cap") && parts.count == 2
                ? (underSeconds: parts[0], count: Int(parts[1])) : nil
            var (numbers, segments) = try await measure(files: files, modelID: modelID,
                                                        modelLoadSeconds: modelLoadSeconds, onlyTracks: onlyTracks)
            if variant == "base" {
                baseSegments = segments
            } else {
                for (track, own) in segments {
                    guard let base = baseSegments[track] else { continue }
                    numbers.tracks[track]?.agreement = Self.agreement(base: base, other: own)
                }
            }
            results[variant] = numbers
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(results).write(to: URL(fileURLWithPath: out), options: .atomic)
        }
    }

    private func measure(files: SessionAudioFiles, modelID: String, modelLoadSeconds: Double,
                         onlyTracks: Set<String>?) async throws -> (Numbers, [String: [TranscriptSegment]]) {
        var kept: [String: [TranscriptSegment]] = [:]
        let counter = FallbackCounter()
        Logging.updateCallback { message in counter.note(message) }
        defer { Logging.updateCallback(nil) }
        var tracks: [String: TrackNumbers] = [:]
        let passStarted = Date()
        var totalAudio = 0.0
        for (name, urls, source) in [("microphone", files.microphone, SegmentSource.microphone),
                                     ("system", files.system, SegmentSource.systemAudio)]
        where !urls.isEmpty && (onlyTracks?.contains(name) ?? true) {
            var spans: [WhisperEngine.DecodedSpanStat] = []
            WhisperEngine.shared.spanObserver = { spans.append($0) }
            defer { WhisperEngine.shared.spanObserver = nil }
            let audioSeconds = ArchiveBlockReader.durationSeconds(of: urls)
            totalAudio += audioSeconds
            let started = Date()
            let output = try await SessionAudioProcessing.shared.transcribeChannel(
                urls, source: source, language: nil, modelID: modelID, diarize: false,
                startedAt: Date(timeIntervalSince1970: 0),
                biasTerms: DictationDictionary.shared.biasTerms())
            WhisperEngine.shared.spanObserver = nil
            kept[name] = output.segments
            let decoded = spans.filter { !$0.rescue }
            let rescue = spans.filter(\.rescue)
            tracks[name] = TrackNumbers(
                audioSeconds: audioSeconds,
                wallSeconds: Date().timeIntervalSince(started),
                blocks: output.decodedBlocks,
                spans: decoded.count,
                rescuePieces: rescue.count,
                spanSecondsHistogram: Dictionary(grouping: decoded, by: { Self.bucket($0.seconds) }).mapValues(\.count),
                spanDecodeSeconds: Double(decoded.reduce(0) { $0 + $1.decodeMs }) / 1000,
                rescueDecodeSeconds: Double(rescue.reduce(0) { $0 + $1.decodeMs }) / 1000,
                spansWithFallback: decoded.filter { $0.fallbacks > 0 }.count,
                fallbacksBySpanSeconds: Dictionary(grouping: decoded, by: { Self.bucket($0.seconds) })
                    .mapValues { $0.reduce(0) { $0 + $1.fallbacks } },
                fallbackPasses: decoded.reduce(0) { $0 + $1.fallbacks },
                segments: output.segments.count,
                characters: output.segments.reduce(0) { $0 + $1.text.count },
                repeatLoopsKept: output.segments.filter { RepetitionLoop.isLoop($0.text) }.count)
        }
        let wall = Date().timeIntervalSince(passStarted)
        let snapshot = counter.snapshot
        return (Numbers(
            machine: Self.machine(),
            startedAt: ISO8601DateFormatter().string(from: passStarted),
            totalAudioSeconds: totalAudio,
            totalWallSeconds: wall,
            realTimeFactor: wall > 0 ? totalAudio / wall : 0,
            tracks: tracks,
            fallbacksByReason: snapshot.reasons,
            fallbacksByAttempt: Dictionary(uniqueKeysWithValues: snapshot.attempts.map { ("#\($0.key)", $0.value) }),
            modelLoadSeconds: modelLoadSeconds), kept)
    }

    private static func machine() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return "\(String(cString: model)), \(ProcessInfo.processInfo.activeProcessorCount) cores, \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB"
    }
}
