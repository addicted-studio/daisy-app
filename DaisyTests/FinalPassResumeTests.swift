// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  FinalPassResumeTests.swift
//  DaisyTests
//
//  01.12.2026: every push-to-talk dictation stopped a 70-minute meeting's
//  final pass and started it over; its percentage went 4, 3, 0. A pass
//  that is stopped now resumes from its last finished block, the
//  checkpoint beside the recording is thrown away when it no longer fits
//  the audio or the settings, and the percentage never goes down.
//

import AVFoundation
import Foundation
import Testing
@testable import Daisy

@MainActor
@Suite("Final pass: resume after a stop, progress that never drops")
struct FinalPassResumeTests {

    // MARK: - Fixtures

    /// A track of speech-like bursts and pauses, 16 kHz mono, so the
    /// reader has pauses to cut its blocks in.
    private static func writeTrack(seconds: Int, seed: UInt64, to url: URL) throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false))
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        var state = seed
        for second in 0..<seconds {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
            buffer.frameLength = 16_000
            let loud = second % 5 != 4   // one quiet second in five
            for i in 0..<16_000 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let noise = Float(Int64(bitPattern: state >> 11) % 1000) / 1000
                buffer.floatChannelData![0][i] = loud ? noise * 0.3 : noise * 0.001
            }
            try file.write(from: buffer)
        }
    }

    private static func makeFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("final-pass-resume-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Whisper stand-in: one line per block, named by what is in it, so
    /// the same block always yields the same text.
    private static func line(for samples: [Float]) -> WhisperSegment {
        var hash: UInt64 = 1469598103934665603
        for value in samples.prefix(4000) { hash = (hash ^ UInt64(value.bitPattern)) &* 1099511628211 }
        return WhisperSegment(start: 0.1, end: Double(samples.count) / 16_000 - 0.1, text: "block \(samples.count) \(hash)")
    }

    private static let blockSeconds = 8.0
    private static let cutSearchSeconds = 2.0

    /// One run of the channel pass over `urls`, resuming from `writer`'s
    /// checkpoint. `stopAtDecode`: the decode with this number (1-based)
    /// is cut off half-way, as a meeting starting cuts it off.
    private static func run(
        _ urls: [URL], writer: FinalPassCheckpointWriter, stopAtDecode: Int?,
        finishedStarts: inout [Int]
    ) async -> [TranscriptSegment]? {
        var calls = 0
        var finished: [Int] = []
        defer { finishedStarts += finished }
        do {
            let output = try await SessionAudioProcessing.shared.transcribeChannel(
                urls, source: .microphone, language: nil, modelID: "test", diarize: false,
                startedAt: Date(timeIntervalSince1970: 0), biasTerms: [],
                blockSeconds: blockSeconds, cutSearchSeconds: cutSearchSeconds,
                finishedBlocks: writer.checkpoint.finished(.microphone),
                onBlockDecoded: { index, block in
                    finished.append(block.startSample)
                    writer.record(block, at: index, of: .microphone, shown: nil)
                },
                decode: { samples, onProgress in
                    calls += 1
                    onProgress(0.5)
                    // What a stop does to a decode: Stop, a meeting, a quit.
                    if calls == stopAtDecode { throw CancellationError() }
                    onProgress(1)
                    return [line(for: samples)]
                })
            return output.segments
        } catch {
            return nil
        }
    }

    private static func key(_ urls: [URL], model: String = "large-v3-v20240930_626MB") -> FinalPassCheckpoint.Key {
        FinalPassCheckpoint.key(audio: urls, modelID: model, language: nil, profile: "full", biasTerms: [],
                                blockSeconds: blockSeconds, cutSearchSeconds: cutSearchSeconds)
    }

    // MARK: - Resume

    @Test func aPassStoppedManyTimesEndsLikeOneThatWasNeverStoppedAndNeverRedoesAFinishedBlock() async throws {
        let dir = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let track = dir.appendingPathComponent("microphone.caf")
        try Self.writeTrack(seconds: 90, seed: 7, to: track)

        // Uninterrupted.
        var ignoredFinished: [Int] = []
        let cleanWriter = FinalPassCheckpointWriter(FinalPassCheckpoint(key: Self.key([track])), directory: dir)
        let clean = try #require(await Self.run([track], writer: cleanWriter, stopAtDecode: nil,
                                                finishedStarts: &ignoredFinished))
        FinalPassCheckpoint.remove(from: dir)
        #expect(clean.count >= 8)

        // Stopped at the second decode of every run, resumed from disk.
        var finishedStarts: [Int] = []
        var result: [TranscriptSegment]?
        var stops = 0
        while result == nil {
            let checkpoint = FinalPassCheckpoint.load(from: dir, matching: Self.key([track]))
                ?? FinalPassCheckpoint(key: Self.key([track]))
            let writer = FinalPassCheckpointWriter(checkpoint, directory: dir)
            result = await Self.run([track], writer: writer, stopAtDecode: 2,
                                    finishedStarts: &finishedStarts)
            if result == nil { stops += 1 }
            #expect(stops < 50)
            if stops >= 50 { break }
        }
        let resumed = try #require(result)

        #expect(stops >= 3)
        #expect(resumed.map(\.text) == clean.map(\.text))
        #expect(resumed.map(\.startSec) == clean.map(\.startSec))
        #expect(resumed.map(\.endSec) == clean.map(\.endSec))
        // A block that finished is never decoded to the end again.
        #expect(Set(finishedStarts).count == finishedStarts.count)
        #expect(finishedStarts.count == clean.count)
    }

    /// A stop can land while a block's last span decodes, and the decoder
    /// may hand back what it had instead of throwing: that block is not
    /// done and must not reach the checkpoint.
    @Test func aBlockCutShortByAStopIsNeverSaved() async throws {
        let dir = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let track = dir.appendingPathComponent("microphone.caf")
        try Self.writeTrack(seconds: 40, seed: 5, to: track)
        let writer = FinalPassCheckpointWriter(FinalPassCheckpoint(key: Self.key([track])), directory: dir)

        let pass = Task { @MainActor in
            var calls = 0
            return try await SessionAudioProcessing.shared.transcribeChannel(
                [track], source: .microphone, language: nil, modelID: "test", diarize: false,
                startedAt: Date(timeIntervalSince1970: 0), biasTerms: [],
                blockSeconds: Self.blockSeconds, cutSearchSeconds: Self.cutSearchSeconds,
                onBlockDecoded: { index, block in writer.record(block, at: index, of: .microphone, shown: nil) },
                decode: { samples, _ in
                    calls += 1
                    if calls == 2 {
                        withUnsafeCurrentTask { $0?.cancel() }
                        return [WhisperSegment(start: 0, end: 0.5, text: "half")]
                    }
                    return [Self.line(for: samples)]
                })
        }
        await #expect(throws: CancellationError.self) { try await pass.value }
        let saved = writer.checkpoint.finished(.microphone)
        #expect(saved.count == 1)
        #expect(!saved.flatMap(\.segments).contains { $0.text == "half" })
    }

    @Test func aCheckpointFromOtherAudioOrOtherSettingsIsDiscarded() async throws {
        let dir = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let track = dir.appendingPathComponent("microphone.caf")
        try Self.writeTrack(seconds: 30, seed: 3, to: track)

        var checkpoint = FinalPassCheckpoint(key: Self.key([track]))
        checkpoint.record(.init(startSample: 0, sampleCount: 128_000, segments: [.init(start: 0, end: 1, text: "x")]),
                          at: 0, of: .microphone)
        try checkpoint.save(in: dir)

        // Same audio, same settings: taken.
        #expect(FinalPassCheckpoint.load(from: dir, matching: Self.key([track]))?.finished(.microphone).count == 1)
        // Another model: stale, and gone from disk.
        #expect(FinalPassCheckpoint.load(from: dir, matching: Self.key([track], model: "other")) == nil)
        #expect(!FileManager.default.fileExists(atPath: FinalPassCheckpoint.url(in: dir).path))

        // The audio changed after the checkpoint was written: stale.
        try checkpoint.save(in: dir)
        try Self.writeTrack(seconds: 31, seed: 3, to: track)
        #expect(FinalPassCheckpoint.load(from: dir, matching: Self.key([track])) == nil)
        #expect(!FileManager.default.fileExists(atPath: FinalPassCheckpoint.url(in: dir).path))

        // A file that isn't a checkpoint at all: stale too.
        try Data("not json".utf8).write(to: FinalPassCheckpoint.url(in: dir))
        #expect(FinalPassCheckpoint.load(from: dir, matching: Self.key([track])) == nil)
    }

    @Test func storedBlocksThatNoLongerFitAreDecodedAgain() async throws {
        let dir = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let track = dir.appendingPathComponent("microphone.caf")
        try Self.writeTrack(seconds: 40, seed: 11, to: track)

        // A first block of the wrong length, as a checkpoint from a reader
        // that cut differently would have.
        var checkpoint = FinalPassCheckpoint(key: Self.key([track]))
        checkpoint.record(.init(startSample: 0, sampleCount: 12_345, segments: [.init(start: 0, end: 0.5, text: "stale")]),
                          at: 0, of: .microphone)
        let writer = FinalPassCheckpointWriter(checkpoint, directory: dir)
        var finished: [Int] = []
        let segments = try #require(await Self.run([track], writer: writer, stopAtDecode: nil,
                                                   finishedStarts: &finished))
        #expect(!segments.contains { $0.text == "stale" })
        #expect(finished.first == 0)
        #expect(writer.checkpoint.finished(.microphone).first?.sampleCount != 12_345)
    }

    @Test func recordingABlockKeepsTheRunContiguous() {
        let key = FinalPassCheckpoint.key(audio: [], modelID: "m", language: nil, profile: "full", biasTerms: [],
                                          blockSeconds: 1, cutSearchSeconds: 1)
        var checkpoint = FinalPassCheckpoint(key: key)
        let a = FinalPassCheckpoint.Block(startSample: 0, sampleCount: 10, segments: [])
        let b = FinalPassCheckpoint.Block(startSample: 10, sampleCount: 10, segments: [])
        let c = FinalPassCheckpoint.Block(startSample: 20, sampleCount: 10, segments: [])
        checkpoint.record(a, at: 0, of: .system)
        checkpoint.record(b, at: 1, of: .system)
        checkpoint.record(c, at: 2, of: .system)
        #expect(checkpoint.finishedSamples == 30)
        // A different block 1: blocks 1 and 2 go, the new one takes 1.
        let b2 = FinalPassCheckpoint.Block(startSample: 10, sampleCount: 12, segments: [])
        checkpoint.record(b2, at: 1, of: .system)
        #expect(checkpoint.finished(.system) == [a, b2])
        // A gap is never recorded.
        checkpoint.record(c, at: 5, of: .system)
        #expect(checkpoint.finished(.system) == [a, b2])
        #expect(checkpoint.finished(.microphone).isEmpty)
    }

    // MARK: - Progress

    /// The sequence Egor saw: 4 %, a dictation stopped the pass, 3 %,
    /// stopped again, 0 %. Restored from the checkpoint the number starts
    /// where it was and only goes up.
    @Test func theShareShownNeverDropsAcrossStopsAndResumes() {
        let total = 2 * 4223 * 16_000          // two tracks of 70 min
        let block = 180 * 16_000
        var shown: [Int] = []

        var progress = PassProgress(totalSamples: total)
        progress.finish(block: block)          // 2 %
        progress.reach(0.95, ofBlock: block)   // the second block nearly done
        shown.append(progress.percent)
        #expect(progress.percent == 4)
        // Stopped mid-block: only the first block is in the checkpoint,
        // with the share last shown.
        let saved = (finished: block, shown: progress.shown)

        // Resumed: the half-done block is decoded again.
        progress = PassProgress(totalSamples: total, finishedSamples: saved.finished, shown: saved.shown)
        shown.append(progress.percent)
        for step in stride(from: 0.0, through: 1.0, by: 0.1) {
            progress.reach(step, ofBlock: block)
            shown.append(progress.percent)
        }
        progress.finish(block: block)
        shown.append(progress.percent)
        let afterSecond = (finished: progress.finishedSamples, shown: progress.shown)

        // Stopped again before anything new finished; resumed again.
        progress = PassProgress(totalSamples: total, finishedSamples: afterSecond.finished, shown: afterSecond.shown)
        shown.append(progress.percent)
        while progress.finishedSamples < total {
            progress.reach(0.5, ofBlock: block)
            shown.append(progress.percent)
            progress.finish(block: min(block, total - progress.finishedSamples))
            shown.append(progress.percent)
        }

        #expect(shown == shown.sorted())
        #expect(shown.first == 4)
        #expect(shown.last == 100)
    }

    /// Stopped before its first block was done, a pass still comes back
    /// at the number it showed; a pass with other settings starts its own.
    @Test func theNumberShownBeforeTheFirstBlockSurvivesAStopAndOnlyForTheSamePass() throws {
        let dir = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let track = dir.appendingPathComponent("microphone.caf")
        try Self.writeTrack(seconds: 10, seed: 9, to: track)

        let writer = FinalPassCheckpointWriter(FinalPassCheckpoint(key: Self.key([track])), directory: dir)
        writer.keepShown(0.013)
        writer.keepShown(0.01)                 // never lowered
        let same = try #require(FinalPassCheckpoint.load(from: dir, matching: Self.key([track])))
        #expect(same.shownFraction == 0.013)
        #expect(same.finishedSamples == 0)
        #expect(PassProgress(totalSamples: 1000, finishedSamples: same.finishedSamples,
                             shown: same.shownFraction).percent == 1)

        #expect(FinalPassCheckpoint.load(from: dir, matching: Self.key([track], model: "other")) == nil)
    }

    @Test func aStoredBlockThatNoLongerFitsDoesNotPullTheNumberBack() {
        var progress = PassProgress(totalSamples: 1000, finishedSamples: 400, shown: 0.4)
        progress.forget(samples: 200)
        #expect(progress.shown == 0.4)
        progress.reach(0.5, ofBlock: 200)      // 300 of 1000 — still shows 40 %
        #expect(progress.percent == 40)
        progress.finish(block: 200)
        progress.finish(block: 100)
        #expect(progress.percent == 50)
    }

    @Test func aPassWithNoKnownLengthShowsNothingMoving() {
        var progress = PassProgress(totalSamples: 0)
        progress.finish(block: 100)
        #expect(progress.shown == 0)
    }

    // MARK: - Who waits for whom

    @Test func aDictationDoesNotTakeTheMacFromStoredAudio() {
        typealias S = SessionAudioProcessing
        // Dictating, from its start to its paste.
        #expect(!S.recordingHoldsStoredAudio(isStarting: true, startingMode: .dictation, finalizing: false,
                                             status: .idle, mode: .meeting))
        for status: RecordingSession.Status in [.preparing, .recording, .stopping] {
            #expect(!S.recordingHoldsStoredAudio(isStarting: false, startingMode: nil, finalizing: false,
                                                 status: status, mode: .dictation))
        }
        // A meeting or a voice note still does.
        #expect(S.recordingHoldsStoredAudio(isStarting: true, startingMode: nil, finalizing: false,
                                            status: .idle, mode: .dictation))
        #expect(S.recordingHoldsStoredAudio(isStarting: true, startingMode: .voiceNote, finalizing: false,
                                            status: .finished, mode: .dictation))
        #expect(S.recordingHoldsStoredAudio(isStarting: false, startingMode: nil, finalizing: false,
                                            status: .recording, mode: .meeting))
        #expect(S.recordingHoldsStoredAudio(isStarting: false, startingMode: nil, finalizing: false,
                                            status: .paused, mode: .voiceNote))
        // So does a meeting's own pass after Stop, whatever is dictated meanwhile.
        #expect(S.recordingHoldsStoredAudio(isStarting: false, startingMode: nil, finalizing: true,
                                            status: .recording, mode: .dictation))
        #expect(!S.recordingHoldsStoredAudio(isStarting: false, startingMode: nil, finalizing: false,
                                             status: .finished, mode: .meeting))
    }

    // MARK: - Stopped by the person

    private static func job(stopped: Bool?) -> ImportTranscriptionJob {
        ImportTranscriptionJob(
            id: UUID(), sessionID: "2026-11-30T15-00-13Z", directoryPath: "/tmp/x", title: "Weekly",
            modelID: "large-v3-v20240930_626MB", language: "auto", diarize: false, notBefore: nil,
            createdAt: Date(timeIntervalSince1970: 1_000_000), attempts: 0, lastError: nil,
            finishesLiveTranscript: true, waitsForPower: nil, draftBodyHash: nil, finalPassDoneKind: nil,
            shownProgress: 0.13, stoppedByUser: stopped)
    }

    @Test func aStoppedPassStaysStoppedAcrossARelaunch() throws {
        let dir = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("import-queue.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([Self.job(stopped: true), Self.job(stopped: nil)]).write(to: file)

        // The next launch reads the queue file.
        let loaded = ImportTranscriptionQueue.load(from: file)
        #expect(loaded.count == 2)
        #expect(loaded[0].stoppedByUser == true)
        #expect(loaded[0].shownProgress == 0.13)
        #expect(loaded[0].attempts == 0)
        let now = Date()
        #expect(!ImportTranscriptionQueue.isReady(loaded[0], now: now, powerConstrained: false))
        #expect(ImportTranscriptionQueue.isReady(loaded[1], now: now, powerConstrained: false))
    }

    @Test func aQueueFileFromBeforeTheStopStillLoads() throws {
        let dir = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("import-queue.json")
        try Data("""
        [{"id":"DAD7F5DA-22BE-4EC4-9E38-B2E551AD287B","sessionID":"s","directoryPath":"/tmp/s","title":"t",
          "modelID":"m","language":"auto","diarize":false,"createdAt":"2026-11-30T16:10:38Z","attempts":0,
          "finishesLiveTranscript":true,"waitsForPower":true}]
        """.utf8).write(to: file)
        let loaded = ImportTranscriptionQueue.load(from: file)
        #expect(loaded.count == 1)
        #expect(loaded[0].stoppedByUser == nil)
        #expect(loaded[0].shownProgress == nil)
    }

    @Test func aStoppedPassSaysHowFarItGot() {
        #expect(ImportTranscriptionQueue.stoppedLabel(progress: 0.139) == "Stopped at 13%")
        #expect(ImportTranscriptionQueue.stoppedLabel(progress: nil) == "Transcription stopped")
    }

    @Test func aPassOnHoldSaysWhyAndKeepsItsNumber() {
        #expect(ImportTranscriptionQueue.paused(.recording, progress: 0.347) == "Paused for the recording · 34%")
        #expect(ImportTranscriptionQueue.paused(.recording, progress: nil) == "Paused for the recording")
        #expect(ImportTranscriptionQueue.paused(.dictation, progress: 0.04) == "Paused while you dictate · 4%")
    }
}
