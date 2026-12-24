// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudFinalPass.swift
//  Daisy
//
//  The cloud's part of a meeting's final pass (Egor, 19.12.2026).
//
//  It does one thing: before the queue runs the ordinary final pass over
//  a session, it gets the words from the server and writes them into that
//  pass's own checkpoint (`FinalPassCheckpoint`), block by block, on the
//  grid this Mac cuts the tracks by. The ordinary pass then finds every
//  block done, runs no Whisper, and does everything else as always:
//  speakers (on this Mac), the merge of the two tracks, the vocabulary,
//  the echo filter, the polish, the summary.
//
//  So nothing can be lost to it. Whatever goes wrong here — no network, a
//  limit, a refusal, a timeout, a subscription that ended — the checkpoint
//  is simply not written, and the same job goes on to transcribe on the
//  Mac. The recording never leaves the folder: what is sent is a copy.
//
//  On the server the job is deleted as soon as its text is on this disk,
//  and whenever the pass gives up. Turning the switch off deletes every
//  job this Mac still has there, the one a pass is waiting for included:
//  that pass goes on on this Mac. A delete that didn't get through is
//  remembered and tried again until it does, across launches; the server
//  deletes everything by itself within a day.
//

import DaisyCore
import Foundation
import Observation
import os

nonisolated enum CloudFinalPassGrid {
    struct Cell: Equatable, Sendable {
        var startSample: Int
        var sampleCount: Int
    }

    /// The blocks the ordinary pass will cut these files into: the same
    /// reader with the same numbers, read through once.
    static func cells(of urls: [URL], blockSeconds: Double, cutSearchSeconds: Double) -> [Cell] {
        guard !urls.isEmpty else { return [] }
        let reader = ArchiveBlockReader(urls: urls, blockSeconds: blockSeconds, cutSearchSeconds: cutSearchSeconds)
        var cells: [Cell] = []
        while let block = reader.nextBlock() {
            cells.append(Cell(startSample: Int((block.startSec * Double(ArchiveBlockReader.sampleRate)).rounded()),
                              sampleCount: block.samples.count))
        }
        return cells
    }

    /// The server's lines laid on this Mac's grid: each goes to the block
    /// it starts in, with times from that block's start, cleaned of what
    /// Whisper would not have written (`CloudTranscriptCleanup`).
    static func blocks(cells: [Cell], lines: [CloudTranscriptionResult.Segment],
                       sampleRate: Int = ArchiveBlockReader.sampleRate) -> [FinalPassCheckpoint.Block] {
        var blocks = cells.map { FinalPassCheckpoint.Block(startSample: $0.startSample, sampleCount: $0.sampleCount, segments: []) }
        guard !blocks.isEmpty else { return [] }
        let rate = Double(sampleRate)
        for line in lines {
            let text = CloudTranscriptCleanup.clean(line.text)
            guard !text.isEmpty else { continue }
            let at = Int((line.start * rate).rounded())
            // The last block that begins at or before the line.
            let index = max(0, (blocks.lastIndex { $0.startSample <= at }) ?? 0)
            let origin = Double(blocks[index].startSample) / rate
            let length = Double(blocks[index].sampleCount) / rate
            let start = min(max(0, line.start - origin), length)
            let end = min(max(start, line.end - origin), length)
            blocks[index].segments.append(.init(start: (start * 1000).rounded() / 1000, end: (end * 1000).rounded() / 1000, text: text))
        }
        return blocks
    }
}

@MainActor
@Observable
final class CloudFinalPass {
    static let shared = CloudFinalPass()

    /// What the queue's status line shows while the cloud has the meeting;
    /// empty otherwise, and the pass's own steps show as always.
    private(set) var statusText = ""

    enum Outcome: Equatable {
        /// The checkpoint holds the cloud's text: the pass runs no Whisper.
        case prepared
        /// Not asked for, or nothing to do: the pass runs as always.
        case notWanted
        /// Tried and gave up: the pass runs as always. The reason is logged.
        case local(reason: String)
    }

    static let workFolder = ".daisy-cloud"
    static let pendingDeletesKey = "daisy.cloudTranscription.pendingDeletes"
    /// The jobs this Mac has on the server now: made, and not yet deleted.
    static let liveJobsKey = "daisy.cloudTranscription.liveJobs"
    static let retryID = "cloud-transcription-deletes"
    /// The switch went off while the server had the meeting.
    nonisolated struct TurnedOff: Error {}
    /// The server's ceiling for one recording, and the vocabulary it takes.
    static let maxSeconds: Double = 4 * 3_600
    static let maxTerms = 200
    static let maxTermCharacters = 64

    @ObservationIgnored private let log = Logger(subsystem: "app.essazanov.Daisy", category: "CloudTranscription")
    @ObservationIgnored private let defaults: UserDefaults
    /// How often the server is asked, and for how long past the upload:
    /// ten minutes and a quarter of the recording's length (a ten-minute
    /// recording took the service 12 s on 19.12.2026).
    @ObservationIgnored var pollInterval: Duration = .seconds(3)
    @ObservationIgnored var patience: (Double) -> Duration = { .seconds(600 + $0 / 4) }
    /// How many times the switch went off: a pass that began before the
    /// last one stops asking the server.
    @ObservationIgnored private var turnOffs = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The vocabulary as the server takes it: trimmed, no empty or overlong
    /// terms, the first `maxTerms`.
    nonisolated static func vocabulary(_ terms: [String]) -> [String] {
        Array(terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= maxTermCharacters }.prefix(maxTerms))
    }

    /// Before the ordinary final pass of `session`. Throws only a
    /// cancellation (a recording began, the person stopped the job): the
    /// job on the server is then left running and picked up next time.
    func prepare(session: StoredSession, options: SessionRetranscriptionOptions,
                 cloud: CloudTranscription = .shared, client: CloudTranscriptionClient? = nil) async throws -> Outcome {
        guard cloud.takesFinalPass, let version = cloud.agreedVersion else { return .notWanted }
        return try await run(directory: session.directoryURL, options: options, version: version,
                             cloud: cloud, client: client ?? cloud.client())
    }

    /// The work itself, for a recording in `directory`, once it is known
    /// that the person wants it (`prepare`).
    func run(directory: URL, options: SessionRetranscriptionOptions, version: String,
             cloud: CloudTranscription, client: CloudTranscriptionClient) async throws -> Outcome {
        let files = SessionAudioFiles.discover(in: directory)
        guard files.hasAny else { return .notWanted }
        await flushPendingDeletes(client)

        let language = SessionAudioProcessing.whisperLanguage(options.language)
        let biasTerms = DictationDictionary.shared.biasTerms()
        let key = FinalPassCheckpoint.key(
            audio: files.all, modelID: options.modelID, language: language, profile: "full", biasTerms: biasTerms,
            blockSeconds: SessionAudioProcessing.passBlockSeconds, cutSearchSeconds: SessionAudioProcessing.passCutSearchSeconds)
        // A pass that already has blocks, the Mac's own or the cloud's from
        // a run that was stopped after this step, goes on from them.
        if let existing = FinalPassCheckpoint.load(from: directory, matching: key), existing.finishedSamples > 0 {
            return .notWanted
        }

        let work = directory.appendingPathComponent(Self.workFolder, isDirectory: true)
        // Shown until this step ends, however it ends: on a failure the
        // line just goes back to the pass's own steps, and the reason is
        // in the log, not in front of the person.
        statusText = CloudCopy.text("Transcribing in the cloud")
        defer { statusText = "" }
        do {
            let result = try await fetch(files: files, work: work, version: version, language: language,
                                         biasTerms: Self.vocabulary(biasTerms), cloud: cloud, client: client)
            let blockSeconds = SessionAudioProcessing.passBlockSeconds
            let cutSearch = SessionAudioProcessing.passCutSearchSeconds
            let checkpoint = await Task.detached(priority: .userInitiated) { () -> FinalPassCheckpoint in
                var checkpoint = FinalPassCheckpoint(key: key)
                for (channel, urls, name) in [(FinalPassCheckpoint.Channel.microphone, files.microphone, "microphone"),
                                              (.system, files.system, "system")] {
                    let cells = CloudFinalPassGrid.cells(of: urls, blockSeconds: blockSeconds, cutSearchSeconds: cutSearch)
                    let blocks = CloudFinalPassGrid.blocks(cells: cells, lines: result.lines(of: name))
                    for (index, block) in blocks.enumerated() { checkpoint.record(block, at: index, of: channel) }
                }
                return checkpoint
            }.value
            try Task.checkCancellation()
            try checkpoint.save(in: directory)
            try? FileManager.default.removeItem(at: work)
            let lines = checkpoint.blocks.values.reduce(0) { $0 + $1.reduce(0) { $0 + $1.segments.count } }
            log.notice("Cloud final pass: the text is in (\(lines, privacy: .public) line(s)); speakers and the rest run on this Mac")
            return .prepared
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: work)
            let reason = Self.reason(error)
            log.notice("Cloud final pass gave up (\(reason, privacy: .public)): transcribing on this Mac")
            if case CloudTranscriptionError.refused(_, let code) = error,
               code == "audio_consent_required" || code == "consent_outdated" {
                // Another policy: asked again in Settings, off until then.
                cloud.noteAgreed(nil)
                cloud.isEnabled = false
            }
            // The trial's limit, said by the server or seen in what is
            // left before asking: this Mac goes on, and says why once.
            let onTrial = DaisyAccountStore.shared.subscription?.trial != nil
            if SubscriptionTrialNotice.isTrialLimit(error)
                || (onTrial && (error as? CloudTranscriptionError) == .notEnoughMinutes) {
                SubscriptionTrialNotice.tell(.transcription)
            }
            return .local(reason: reason)
        }
    }

    /// A short word for the log: never a URL, a term or any text.
    nonisolated static func reason(_ error: Error) -> String {
        switch error {
        case CloudTranscriptionError.refused(let status, let code): return "refused \(status) \(code)"
        case CloudTranscriptionError.unreachable: return "unreachable"
        case CloudTranscriptionError.notSignedIn: return "not signed in"
        case CloudTranscriptionError.uploadFailed(let status): return "upload \(status)"
        case CloudTranscriptionError.failed(let code): return "failed \(code)"
        case CloudTranscriptionError.timedOut: return "timed out"
        case CloudTranscriptionError.noAudio: return "no audio"
        case CloudTranscriptionError.tooLong: return "too long"
        case CloudTranscriptionError.notEnoughMinutes: return "not enough minutes"
        case is TurnedOff: return "turned off"
        default: return "error \((error as NSError).domain) \((error as NSError).code)"
        }
    }

    // MARK: - The job

    private struct Note: Codable {
        var id: String
        var createdAt: Date
    }

    private func fetch(files: SessionAudioFiles, work: URL, version: String, language: String?, biasTerms: [String],
                       cloud: CloudTranscription, client: CloudTranscriptionClient) async throws -> CloudTranscriptionResult {
        let fm = FileManager.default
        let noteURL = work.appendingPathComponent("job.json")
        var jobID: String?
        // The switch going off from here on ends the pass at the server:
        // nothing more is sent, and the job is deleted (the catch below).
        let turnOffs = self.turnOffs
        func stillWanted() throws {
            if self.turnOffs != turnOffs { throw TurnedOff() }
        }
        // A job left by a run that was stopped while the server worked.
        if let data = try? Data(contentsOf: noteURL), let note = try? JSONDecoder().decode(Note.self, from: data) {
            if let job = try? await client.status(id: note.id), ["queued", "starting", "running", "done"].contains(job.state) {
                jobID = note.id
                noteLive(note.id)
            } else {
                await delete(note.id, client)
            }
        }
        let seconds = await Task.detached(priority: .userInitiated) {
            max(ArchiveBlockReader.durationSeconds(of: files.microphone), ArchiveBlockReader.durationSeconds(of: files.system))
        }.value

        do {
            if jobID == nil {
                guard seconds > 0 else { throw CloudTranscriptionError.noAudio }
                guard seconds <= Self.maxSeconds else { throw CloudTranscriptionError.tooLong }
                if let left = cloud.allowance?.remainingSeconds, Double(left) < seconds { throw CloudTranscriptionError.notEnoughMinutes }
                try? fm.removeItem(at: work)
                try fm.createDirectory(at: work, withIntermediateDirectories: true)
                // A copy of each track as the app's own export writes it:
                // AAC, 16 kHz, mono, on the track's own clock.
                let exported = try await Task.detached(priority: .userInitiated) { () -> [(CloudTranscriptionClient.Track, URL)] in
                    var out: [(CloudTranscriptionClient.Track, URL)] = []
                    for (name, urls) in [("microphone", files.microphone), ("system", files.system)] where !urls.isEmpty {
                        try Task.checkCancellation()
                        let duration = ArchiveBlockReader.durationSeconds(of: urls)
                        guard duration > 0 else { continue }
                        let file = work.appendingPathComponent("\(name).m4a")
                        let one = name == "microphone" ? SessionAudioFiles(microphone: urls, system: []) : SessionAudioFiles(microphone: [], system: urls)
                        try SessionM4AExporter.export(files: one, to: file)
                        let bytes = (try fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
                        out.append((.init(name: name, durationSec: duration, bytes: bytes), file))
                    }
                    return out
                }.value
                guard !exported.isEmpty else { throw CloudTranscriptionError.noAudio }
                try stillWanted()
                let job = try await client.create(consentVersion: version, tracks: exported.map(\.0), language: language)
                jobID = job.id
                noteLive(job.id)
                try? JSONEncoder().encode(Note(id: job.id, createdAt: Date())).write(to: noteURL, options: .atomic)
                for (track, file) in exported {
                    guard let upload = job.uploads.first(where: { $0.track == track.name }) else { throw CloudTranscriptionError.unreachable }
                    try stillWanted()
                    try await client.upload(file, to: upload)
                }
                // The copies are on the server; this Mac needs them no more.
                for (_, file) in exported { try? fm.removeItem(at: file) }
                try stillWanted()
                cloud.note(try await client.start(id: job.id, biasTerms: biasTerms).allowance)
            }
            guard let id = jobID else { throw CloudTranscriptionError.unreachable }

            let deadline = ContinuousClock.now + patience(seconds)
            var misses = 0
            while true {
                try Task.checkCancellation()
                try stillWanted()
                do {
                    let job = try await client.status(id: id)
                    misses = 0
                    cloud.note(job.allowance)
                    if job.state == "done" { break }
                    if !["queued", "starting", "running"].contains(job.state) {
                        throw CloudTranscriptionError.failed(code: job.error ?? job.state)
                    }
                } catch CloudTranscriptionError.unreachable {
                    // The network blinked: the server goes on working.
                    misses += 1
                    if misses > 20 { throw CloudTranscriptionError.unreachable }
                }
                if ContinuousClock.now >= deadline { throw CloudTranscriptionError.timedOut }
                try await Task.sleep(for: pollInterval)
            }
            try stillWanted()
            let data = try await client.result(id: id)
            guard let result = try? JSONDecoder().decode(CloudTranscriptionResult.self, from: data) else {
                throw CloudTranscriptionError.failed(code: "unreadable result")
            }
            // The text is here: nothing stays on the server.
            await delete(id, client)
            try? fm.removeItem(at: noteURL)
            return result
        } catch is CancellationError {
            // The note stays: the next run asks the server about this job.
            throw CancellationError()
        } catch {
            if let jobID { await delete(jobID, client) }
            throw error
        }
    }

    // MARK: - Deleting on the server

    private var pendingDeletes: [String] {
        get { defaults.stringArray(forKey: Self.pendingDeletesKey) ?? [] }
        set { defaults.set(Array(newValue.suffix(50)), forKey: Self.pendingDeletesKey) }
    }

    private var liveJobs: [String] {
        get { defaults.stringArray(forKey: Self.liveJobsKey) ?? [] }
        set { defaults.set(Array(newValue.suffix(50)), forKey: Self.liveJobsKey) }
    }

    private func noteLive(_ id: String) {
        if !liveJobs.contains(id) { liveJobs.append(id) }
    }

    private func delete(_ id: String, _ client: CloudTranscriptionClient) async {
        liveJobs.removeAll { $0 == id }
        do {
            try await client.delete(id: id)
        } catch CloudTranscriptionError.refused(404, _) {
            // Gone already.
        } catch {
            if !pendingDeletes.contains(id) { pendingDeletes.append(id) }
            log.info("Cloud final pass: a server job couldn't be deleted now, will be tried again")
        }
    }

    private func flushPendingDeletes(_ client: CloudTranscriptionClient) async {
        let waiting = pendingDeletes
        guard !waiting.isEmpty else { return }
        pendingDeletes = []
        for id in waiting { await delete(id, client) }
    }

    // MARK: - The switch going off

    /// The switch went off: every job this Mac has on the server is
    /// deleted, with its audio — the one a pass is waiting for (that pass
    /// goes on on this Mac) and those of passes that were stopped. What
    /// the server didn't hear is tried again until it does (`settleLater`).
    /// The consent stays: it is the account's, and the iPhone and the
    /// other Macs go by the same one.
    func forgetServerAudio(client: CloudTranscriptionClient) async {
        turnOffs += 1
        let live = liveJobs
        liveJobs = []
        pendingDeletes += live.filter { !pendingDeletes.contains($0) }
        guard !pendingDeletes.isEmpty else { return }
        log.notice("Cloud transcription: turned off, \(self.pendingDeletes.count, privacy: .public) job(s) to delete on the server")
        await settle(client: client)
    }

    /// Deletes what is waiting to be deleted. True when nothing waits.
    @discardableResult
    func settle(client: CloudTranscriptionClient) async -> Bool {
        await flushPendingDeletes(client)
        return pendingDeletes.isEmpty
    }

    /// What is still waiting is tried again: in 5, 15 and 60 s, then each
    /// minute for ten, then whenever the network changes or the app comes
    /// forward (`ModelServerRetry`), and at the next launch (`attach`).
    func settleLater(cloud: CloudTranscription) {
        guard !pendingDeletes.isEmpty else { return }
        ModelServerRetry.shared.schedule(Self.retryID) { [weak self] in
            guard let self else { return true }
            return await self.settle(client: cloud.client())
        }
    }

    /// At launch: the switch is watched, and what an earlier run of the
    /// app couldn't delete is tried again.
    func attach(to cloud: CloudTranscription = .shared) {
        cloud.switchedOff = { [weak self, weak cloud] in
            Task {
                guard let self, let cloud else { return }
                await self.forgetServerAudio(client: cloud.client())
                self.settleLater(cloud: cloud)
            }
        }
        settleLater(cloud: cloud)
    }
}

extension CloudFinalPass {
    /// What the queue is asked to do with a meeting that just stopped.
    struct StoppedMeeting: Equatable {
        var sessionID: String
        var directory: URL
        var title: String
        var options: SessionRetranscriptionOptions
    }

    /// A meeting just stopped: hand it to the queue to be finished through
    /// the cloud. False when cloud transcription doesn't take it (`takes`)
    /// or there is no audio to finish from: the caller then runs the
    /// normal finalize. The job keeps the live transcript until its final
    /// pass replaces it, and does not wait for a charger: the heavy part
    /// is not on this Mac.
    static func queueStoppedMeeting(
        sessionID: String, directory: URL, title: String, diarize: Bool, takes: Bool,
        enqueue: ((StoppedMeeting) -> Void)? = nil
    ) -> Bool {
        guard takes, SessionAudioFiles.discover(in: directory).hasAny else { return false }
        let meeting = StoppedMeeting(
            sessionID: sessionID, directory: directory, title: title,
            options: SessionRetranscriptionOptions(modelID: WhisperEngine.defaultModelID, language: "auto", diarize: diarize))
        if let enqueue {
            enqueue(meeting)
        } else {
            ImportTranscriptionQueue.shared.enqueue(
                sessionID: meeting.sessionID, directoryURL: meeting.directory, title: meeting.title,
                options: meeting.options, notBefore: nil, finishesLiveTranscript: true)
        }
        Logger(subsystem: "app.essazanov.Daisy", category: "CloudTranscription")
            .notice("Meeting \(sessionID, privacy: .public) queued for the cloud final pass")
        return true
    }
}

extension RecordingSession {
    /// Queue a just-stopped meeting to be finished through the cloud, if
    /// the person has cloud transcription on.
    func queueForCloud(sessionID: String, directory: URL, title: String) -> Bool {
        CloudFinalPass.queueStoppedMeeting(
            sessionID: sessionID, directory: directory, title: title,
            diarize: settings.diarizeRemoteSpeakers, takes: CloudTranscription.shared.takesFinalPass)
    }
}
