// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  FinalPassCheckpoint.swift
//  Daisy
//
//  Where a stored-audio final pass got to, kept on disk next to the
//  recording (01.12.2026). Egor's 70-minute meeting waited for a
//  charger, then its pass began — and every push-to-talk dictation
//  stopped it and started it over from zero: 4 %, then 3 %, then 0 %.
//  A dictation no longer stops the pass at all (`DecodeSlot.stepAside`);
//  what still does — a new meeting, quitting, a crash — now costs at
//  most the block in flight, not the finished part: each finished block
//  is written here, and the next run takes those blocks as they are.
//
//  The checkpoint is tied to what made it: the audio files (name, size,
//  modification time) and every decode setting that changes what a
//  block yields (model, language, profile, vocabulary, block size). Any
//  difference and it is stale — discarded, the pass starts clean. It is
//  written atomically after every block, holds the blocks' recognized
//  text (the same text transcript.md will hold, in the same folder),
//  and is removed once the transcript is committed or the job is gone.
//
//  The percentage shown for the pass is work done over a total fixed at
//  the start (`PassProgress`): both tracks' audio seconds, from the file
//  headers. The highest value shown is kept here too, so a resumed pass
//  never shows less than the person last saw.
//

import CryptoKit
import Foundation
import os

nonisolated struct FinalPassCheckpoint: Codable, Equatable, Sendable {
    static let filename = ".daisy-final-pass.json"
    /// Bump when what a block yields changes for the same audio and the
    /// same settings (the post-filter, the span merging, the rescue): a
    /// checkpoint from the older logic must not be mixed into a newer pass.
    static let formatVersion = 1

    enum Channel: String, Codable, Sendable, CaseIterable {
        case microphone, system
    }

    struct AudioFile: Codable, Equatable, Sendable {
        var name: String
        var bytes: Int64
        /// Seconds since 1970, whole milliseconds — what the file system
        /// keeps survives an encode and decode unchanged.
        var modifiedMs: Int64
    }

    /// What the checkpoint was made from. Equal keys, or it is stale.
    struct Key: Codable, Equatable, Sendable {
        var format: Int
        var audio: [AudioFile]
        var modelID: String
        var language: String?
        var profile: String
        /// SHA-256 of the vocabulary terms sent to the decoder.
        var biasTermsHash: String
        var blockSeconds: Double
        var cutSearchSeconds: Double
    }

    /// One recognized line, in seconds from the start of its block.
    struct Segment: Codable, Equatable, Sendable {
        var start: Double
        var end: Double
        var text: String
    }

    /// One finished block of one track: where it sat in the track (in
    /// 16 kHz samples, as `ArchiveBlockReader` cut it) and what Whisper
    /// kept from it.
    struct Block: Codable, Equatable, Sendable {
        var startSample: Int
        var sampleCount: Int
        var segments: [Segment]
    }

    var key: Key
    /// Finished blocks per track, in order, contiguous from the start.
    var blocks: [String: [Block]] = [:]
    /// The highest share of the pass the person was shown, 0…1.
    var shownFraction: Double = 0

    init(key: Key) {
        self.key = key
    }

    func finished(_ channel: Channel) -> [Block] {
        blocks[channel.rawValue] ?? []
    }

    /// Samples of audio already done, both tracks.
    var finishedSamples: Int {
        blocks.values.reduce(0) { total, list in total + list.reduce(0) { $0 + $1.sampleCount } }
    }

    /// Block `index` of `channel` is done. A different block at that
    /// place, or any after it, is dropped: the reader cut the track
    /// differently this time, and only a contiguous run from the start
    /// can be taken as it is.
    mutating func record(_ block: Block, at index: Int, of channel: Channel) {
        var list = blocks[channel.rawValue] ?? []
        if index < list.count { list.removeSubrange(index...) }
        guard index == list.count else { return }
        list.append(block)
        blocks[channel.rawValue] = list
    }

    // MARK: - Key

    static func key(
        audio urls: [URL],
        modelID: String,
        language: String?,
        profile: String,
        biasTerms: [String],
        blockSeconds: Double,
        cutSearchSeconds: Double
    ) -> Key {
        // From the file system each time: `URL.resourceValues` caches per
        // URL object and would miss a file rewritten since.
        let files = urls.map { url -> AudioFile in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? -1
            let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return AudioFile(name: url.lastPathComponent, bytes: size,
                             modifiedMs: Int64((modified * 1000).rounded()))
        }
        let terms = Data(biasTerms.joined(separator: "\u{1F}").utf8)
        let hash = SHA256.hash(data: terms).map { String(format: "%02x", $0) }.joined()
        return Key(format: formatVersion, audio: files, modelID: modelID, language: language,
                   profile: profile, biasTermsHash: hash,
                   blockSeconds: blockSeconds, cutSearchSeconds: cutSearchSeconds)
    }

    // MARK: - Disk

    private static let log = Logger(subsystem: "app.essazanov.Daisy", category: "AudioProcessing")

    static func url(in directory: URL) -> URL {
        directory.appendingPathComponent(filename)
    }

    /// The checkpoint in `directory` made with `key`, or nil. One made
    /// with anything else is stale and is removed here, so it can never
    /// be picked up by a later run either.
    static func load(from directory: URL, matching key: Key) -> FinalPassCheckpoint? {
        let file = url(in: directory)
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard let checkpoint = try? JSONDecoder().decode(FinalPassCheckpoint.self, from: data),
              checkpoint.key == key else {
            log.info("Final-pass checkpoint is stale (other audio or settings) — discarded")
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return checkpoint
    }

    /// Written whole to a temporary file and moved over the old one: a
    /// crash mid-write leaves the previous checkpoint, never half of one.
    func save(in directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: Self.url(in: directory), options: .atomic)
    }

    static func remove(from directory: URL) {
        try? FileManager.default.removeItem(at: url(in: directory))
    }
}

/// One pass's checkpoint, saved after every finished block.
@MainActor
final class FinalPassCheckpointWriter {
    private(set) var checkpoint: FinalPassCheckpoint
    let directory: URL
    private var saveFailed = false
    private let log = Logger(subsystem: "app.essazanov.Daisy", category: "AudioProcessing")

    init(_ checkpoint: FinalPassCheckpoint, directory: URL) {
        self.checkpoint = checkpoint
        self.directory = directory
    }

    fileprivate func replace(with checkpoint: FinalPassCheckpoint) {
        self.checkpoint = checkpoint
    }

    func record(_ block: FinalPassCheckpoint.Block, at index: Int, of channel: FinalPassCheckpoint.Channel, shown: Double?) {
        checkpoint.record(block, at: index, of: channel)
        if let shown { checkpoint.shownFraction = max(checkpoint.shownFraction, shown) }
        do {
            try checkpoint.save(in: directory)
        } catch {
            // Said once: the pass goes on, only its resume is lost.
            guard !saveFailed else { return }
            saveFailed = true
            log.error("Final-pass checkpoint not saved: \(error.localizedDescription, privacy: .public) — an interruption will start this pass over")
        }
    }
}

extension FinalPassCheckpointWriter {
    /// The pass stopped: keep the share it showed, blocks or not.
    func keepShown(_ shown: Double) {
        guard shown > checkpoint.shownFraction else { return }
        var updated = checkpoint
        updated.shownFraction = shown
        do {
            try updated.save(in: directory)
            replace(with: updated)
        } catch {}
    }
}

/// The share of a pass that is done, for its percentage: samples finished
/// over a total fixed when the pass starts. It never goes down — not at a
/// block seam, not between tracks, not when a pass that was stopped
/// starts again (it is restored from the checkpoint, high-water mark and
/// all) — so the number the person watches only ever moves up.
nonisolated struct PassProgress: Equatable, Sendable {
    /// Both tracks' audio, 16 kHz samples, from the file headers.
    let totalSamples: Int
    /// Samples in finished blocks.
    private(set) var finishedSamples: Int
    /// The share shown so far, 0…1.
    private(set) var shown: Double

    init(totalSamples: Int, finishedSamples: Int = 0, shown: Double = 0) {
        self.totalSamples = max(0, totalSamples)
        self.finishedSamples = max(0, finishedSamples)
        self.shown = min(1, max(0, shown))
        self.shown = max(self.shown, share(of: self.finishedSamples))
    }

    private func share(of samples: Int) -> Double {
        guard totalSamples > 0 else { return 0 }
        return min(1, Double(samples) / Double(totalSamples))
    }

    /// Part of the block in flight is done: `fraction` of its samples.
    @discardableResult
    mutating func reach(_ fraction: Double, ofBlock blockSamples: Int) -> Double {
        let inBlock = Double(blockSamples) * min(1, max(0, fraction))
        shown = max(shown, share(of: finishedSamples + Int(inBlock)))
        return shown
    }

    /// The block in flight is done.
    @discardableResult
    mutating func finish(block blockSamples: Int) -> Double {
        finishedSamples += max(0, blockSamples)
        shown = max(shown, share(of: finishedSamples))
        return shown
    }

    /// A block taken from the checkpoint turned out not to fit (the
    /// track was cut differently): its samples are to be done again. The
    /// share shown stays where it was.
    mutating func forget(samples: Int) {
        finishedSamples = max(0, finishedSamples - samples)
    }

    /// Whole percent, for the screen.
    var percent: Int { min(100, Int((shown * 100).rounded(.down))) }
}
