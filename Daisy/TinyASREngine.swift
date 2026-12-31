// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  TinyASREngine.swift
//  Daisy
//
//  «Light» — the third dictation model (31.12.2026): TinyASR (Telegram,
//  Apache-2.0), 32–39 MB to download for a language against Parakeet's
//  600 MB and Whisper's 626 MB, and it runs on the processor alone, so
//  Intel Macs have it too. Chosen in Settings → Dictation
//  (`AppSettings.dictationEngine == .tinyasr`); nobody gets it by default.
//
//  What it is for and what it isn't (measured 31.12 on Egor's 50 phrases,
//  ~/Develop/.daisy-bench-tinyasr): after the rules and Bloom its Russian
//  is level with Parakeet's (11.5% word errors against 13.3%, terms 42 of
//  53 against 47), English with terms is weaker than Parakeet's, and a
//  long recording comes out shorter than Whisper writes it. So it takes
//  dictations only: meetings, voice notes and files stay with Whisper.
//
//  How it differs from the other two:
//   • One language per dictation, told to it: it never guesses, and speech
//     in another language comes back empty or as nonsense. The pinned
//     dictation language is used; on Auto, the Mac's first language that
//     has a pack (`language(pinned:preferred:)`). Settings says which.
//   • A pack per language group (`TinyASRPackage`): the one for the
//     language in use is downloaded when Light is chosen or the language
//     changes — from Hugging Face at the pinned commit until the packs are
//     on Daisy's mirror, checked against the manifest like every model.
//   • Whisper is its fallback, as it is Parakeet's: a pack not on disk
//     yet, a load that fails, an empty text.
//   • The person's dictionary goes in as phrases to lean toward
//     (`DictationDictionary.biasTerms`, what Whisper's prompt gets); the
//     library reads the first 64. The rules and Bloom run after, as ever.
//
//  A pack is 60–80 MB in memory and loads in 0.1–0.2 s, so nothing is
//  loaded at launch: the key's press loads it, memory pressure lets it go.
//

import DaisyTinyASR
import Foundation
import Observation
import os

/// TinyASR's files on disk: `~/Library/Application Support/Daisy/Models/tinyasr`.
nonisolated enum TinyASRStore {
    static let repo = "TelegramMessenger/TinyASR"

    static var directory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Daisy/Models/tinyasr", isDirectory: true)
    }

    static func modelURL(_ package: TinyASRPackage, in directory: URL? = directory) -> URL? {
        directory?.appendingPathComponent(package.fileName)
    }

    static func vadURL(in directory: URL? = directory) -> URL? {
        directory?.appendingPathComponent(TinyASRPackage.vadFileName)
    }

    /// The pack and the VAD are unpacked and in place. Each is put there
    /// whole or not at all (`Gunzip.unpack`), from an archive that matched
    /// the manifest.
    static func isInstalled(_ package: TinyASRPackage, in directory: URL? = directory) -> Bool {
        guard let model = modelURL(package, in: directory), let vad = vadURL(in: directory) else { return false }
        return FileManager.default.fileExists(atPath: model.path) && FileManager.default.fileExists(atPath: vad.path)
    }

    static var installedPackages: [TinyASRPackage] {
        TinyASRPackage.allCases.filter { isInstalled($0) }
    }

    /// «en-ru-uk,ja», for a bug report.
    static var installedNames: String {
        installedPackages.map(\.rawValue).joined(separator: ",")
    }

    /// Downloads what `package` still needs, verified, and unpacks it.
    static func install(_ package: TinyASRPackage, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard let directory else { throw MacModelHosting.Failure.notInCatalog }
        if isInstalled(package, in: directory) { return }
        try await MacModelHosting.fetch(.tinyASR(package), progress: progress)
        try unpackFetched(package, in: directory)
    }

    /// The verified archives under `directory/models` become the files the
    /// library reads; the archives then go.
    static func unpackFetched(_ package: TinyASRPackage, in directory: URL) throws {
        let pairs = [(package.archivePath, package.fileName),
                     (TinyASRPackage.vadArchivePath, TinyASRPackage.vadFileName)]
        for (archivePath, name) in pairs {
            let archive = directory.appendingPathComponent(archivePath)
            let target = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: archive.path) {
                try Gunzip.unpack(archive, to: target)
            } else if !FileManager.default.fileExists(atPath: target.path) {
                throw MacModelHosting.Failure.integrity
            }
        }
        // Only now: a pack whose VAD failed to unpack keeps its archive
        // for the next try.
        for (archivePath, _) in pairs {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(archivePath))
        }
    }

    /// Bytes TinyASR's files take (0 when there are none).
    static func bytesOnDisk(in directory: URL? = directory) -> Int64 {
        guard let directory,
              let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true, let size = values?.fileSize { total += Int64(size) }
        }
        return total
    }
}

@MainActor
@Observable
final class TinyASREngine {
    enum State: Equatable {
        /// Nothing under way; whether the pack is on disk is `isInstalled`.
        case idle
        case downloading(progress: Double)
        case failed(String)
    }

    static let shared = TinyASREngine()

    /// The bounded retry after both model hosts failed (`ModelServerRetry`).
    static let retryID = "tinyasr.prepare"

    /// Light is the dictation model the settings ask for now.
    static func isChosen() -> Bool {
        RecordingSession.current?.settings.dictationEngine == .tinyasr
    }

    private(set) var state: State = .idle
    /// Counts installs and removals, so views that ask `isInstalled` look again.
    private(set) var diskRevision = 0

    @ObservationIgnored private var loaded: (package: TinyASRPackage, model: TinyASRModel)?
    @ObservationIgnored private var installTask: (package: TinyASRPackage, task: Task<Void, Never>)?
    @ObservationIgnored private var transcribing = 0
    @ObservationIgnored private let log = Logger(subsystem: "app.essazanov.Daisy", category: "TinyASR")

    private init() {}

    // MARK: Language

    /// The one language a dictation is heard in: the pinned one when it
    /// has a pack, else the first of the Mac's languages that has
    /// (`preferred`), else English. Two letters, or «zh-Hant» kept whole.
    nonisolated static func language(pinned: String, preferred: [String] = Locale.preferredLanguages) -> String {
        let pinned = pinned.trimmingCharacters(in: .whitespaces)
        if TinyASRPackage.package(for: pinned) != nil { return pinned }
        return TinyASRPackage.firstSupported(of: preferred)
    }

    /// The language the settings give a dictation now.
    static func language(for settings: AppSettings) -> String {
        language(pinned: settings.dictationLocale.isEmpty ? settings.defaultTranscriptionLocale : settings.dictationLocale)
    }

    /// The dictation language is on Auto: Light takes the Mac's language.
    static func usesMacLanguage(for settings: AppSettings) -> Bool {
        let pinned = settings.dictationLocale.isEmpty ? settings.defaultTranscriptionLocale : settings.dictationLocale
        return TinyASRPackage.package(for: pinned) == nil
    }

    func isInstalled(for language: String) -> Bool {
        _ = diskRevision
        guard let package = TinyASRPackage.package(for: language) else { return false }
        return TinyASRStore.isInstalled(package)
    }

    var isDownloading: Bool {
        if case .downloading = state { return true }
        return false
    }

    // MARK: Download

    /// Makes the pack for `language` ready on disk: a 32–39 MB download the
    /// first time. Concurrent callers for the same pack share it. Never
    /// throws: a failure lands in `state`, and a dictation goes to Whisper.
    func prepare(language: String) async {
        guard let package = TinyASRPackage.package(for: language) else { return }
        if TinyASRStore.isInstalled(package) {
            if state != .idle, installTask == nil { state = .idle }
            return
        }
        if let installTask, installTask.package == package {
            await installTask.task.value
            return
        }
        installTask?.task.cancel()
        let task = Task { @MainActor in await self.install(package, language: language) }
        installTask = (package, task)
        await task.value
        if installTask?.package == package { installTask = nil }
    }

    private func install(_ package: TinyASRPackage, language: String) async {
        state = .downloading(progress: 0)
        log.notice("TinyASR: downloading \(package.rawValue, privacy: .public)")
        do {
            try await TinyASRStore.install(package) { fraction in
                Task { @MainActor in
                    if case .downloading = self.state { self.state = .downloading(progress: fraction) }
                }
            }
            state = .idle
            diskRevision += 1
            log.notice("TinyASR: \(package.rawValue, privacy: .public) is in place")
        } catch {
            if error is CancellationError || Task.isCancelled {
                state = .idle
                return
            }
            if case MacModelHosting.Failure.serversUnreachable = error {
                state = .failed(error.localizedDescription)
                log.error("TinyASR download: no model host answered — retrying on a schedule")
                ModelServerRetry.shared.schedule(Self.retryID, ModelServerRetry.action(
                    wanted: { Self.isChosen() },
                    ready: { TinyASREngine.shared.isInstalled(for: language) },
                    load: { await TinyASREngine.shared.prepare(language: language) }))
                return
            }
            if NetworkMonitor.isOfflineError(error) {
                state = .failed(String(localized: "You’re offline — Daisy will finish downloading the dictation model automatically when you reconnect."))
                NetworkMonitor.shared.runWhenOnline(id: "tinyasr.prepare") {
                    Task { @MainActor in
                        guard Self.isChosen() else { return }
                        await TinyASREngine.shared.prepare(language: language)
                    }
                }
                return
            }
            state = .failed(error.localizedDescription)
            log.error("TinyASR download failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Stops a download under way (Settings → «Stop»).
    func cancelDownload() {
        ModelServerRetry.shared.cancel(Self.retryID)
        guard case .downloading = state else { return }
        installTask?.task.cancel()
        installTask = nil
        state = .idle
    }

    // MARK: Transcribing

    /// The pack for `language` in memory, so the key's release doesn't pay
    /// for the load. Only a pack already on disk.
    func warm(language: String) {
        guard let package = TinyASRPackage.package(for: language), loaded?.package != package,
              TinyASRStore.isInstalled(package) else { return }
        Task { _ = try? await model(for: package) }
    }

    /// 16 kHz mono samples → text in `language`. `phrases`: words and names
    /// to lean toward. Throws when the pack isn't on disk or won't load.
    func transcribe(samples: [Float], language: String, phrases: [String] = []) async throws -> String {
        guard let package = TinyASRPackage.package(for: language),
              let code = TinyASRPackage.modelCode(for: language) else { throw TinyASREngineError.notReady }
        let model = try await model(for: package)
        transcribing += 1
        defer { transcribing -= 1 }
        return try await Task.detached(priority: .userInitiated) {
            try model.transcribe(samples, language: code, phrases: phrases)
        }.value
    }

    private func model(for package: TinyASRPackage) async throws -> TinyASRModel {
        if let loaded, loaded.package == package { return loaded.model }
        guard TinyASRStore.isInstalled(package),
              let modelURL = TinyASRStore.modelURL(package), let vadURL = TinyASRStore.vadURL() else {
            throw TinyASREngineError.notReady
        }
        let threads = Self.threads
        let started = Date()
        let model = try await Task.detached(priority: .userInitiated) {
            try TinyASRModel(model: modelURL, vad: vadURL, threads: threads)
        }.value
        // One pack in memory: another language's replaces it.
        loaded = (package, model)
        log.notice("TinyASR \(package.rawValue, privacy: .public) loaded in \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) ms, \(threads, privacy: .public) threads")
        return model
    }

    /// The performance cores, four at most: past that a dictation gains
    /// nothing (31.12: 221 s of speech in 2.8 s on four).
    nonisolated static var threads: Int {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) != 0 || cores < 1 {
            cores = Int32(ProcessInfo.processInfo.activeProcessorCount / 2)
        }
        return min(4, max(1, Int(cores)))
    }

    /// The pack's 60–80 MB go back to the system when it is short
    /// (`MemoryPressureWatch`); the next dictation loads it again in a
    /// fraction of a second.
    func releaseUnderMemoryPressure() {
        guard loaded != nil, transcribing == 0 else { return }
        loaded = nil
        log.notice("Memory pressure: released TinyASR")
    }

    // MARK: Storage (Settings → Transcription → Storage)

    /// Deletes every pack and stops a download. Returns the bytes freed.
    static func removeCachedModels() async -> Int64 {
        ModelServerRetry.shared.cancel(retryID)
        shared.installTask?.task.cancel()
        shared.installTask = nil
        for package in TinyASRPackage.allCases {
            await MacModelHosting.removePartials(of: .tinyASR(package))
        }
        let freed = TinyASRStore.bytesOnDisk()
        if let directory = TinyASRStore.directory { try? FileManager.default.removeItem(at: directory) }
        shared.loaded = nil
        shared.state = .idle
        shared.diskRevision += 1
        return freed
    }
}

nonisolated enum TinyASREngineError: LocalizedError {
    case notReady
    var errorDescription: String? {
        switch self {
        case .notReady: String(localized: "The Light dictation model isn’t downloaded yet.")
        }
    }
}
