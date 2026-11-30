// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  ResumableFetch.swift
//  Daisy
//
//  A model file cut short goes on from where it stopped — on this launch or
//  a later one. With the standard model starting at a fresh install's
//  launch (`LaunchModelDownload`), «launch, look, quit» is common; the
//  in-memory resume data of a URLSession download died with the app, and
//  the 422 MB encoder weights began from zero every time.
//
//  The bytes go to `<sha256>.<host>.part` as they arrive, with
//  `<sha256>.<host>.json` beside it: the file's identity (repo, path,
//  revision, size, hash), the URL and that host's validator (ETag or
//  Last-Modified). A later fetch from the same host asks for the rest with
//  `Range` and `If-Range`; a server that answers 200 instead (it changed the
//  file, or doesn't do ranges) starts the file over, and a 206 or 416 for
//  any other range is not trusted. Each host has its own partial: trying the
//  other host never destroys the first one's bytes, and every partial of a
//  file goes only once the file is in place (`completed`). The finished file
//  must match the manifest's size and SHA-256, as before; a resumed one that
//  doesn't is fetched once more from the start.
//
//  The partials live in this process's own folder (`ModelDownloadFolders`):
//  a second Daisy never touches them while this one runs, and the next
//  launch adopts them once this one is gone.
//
//  No request carries a token or any credential (Hugging Face reads a
//  person's own from the environment — `HubCredentials`).
//
//  FAILOVER — one policy, bounded (reviews 30.11; many people are where a
//  Cloudflare-fronted host is throttled to ~16 KB per connection and then
//  hangs):
//
//   1. «Offline» means only one thing: NWPathMonitor says the path is
//      unsatisfied. Then a transfer stops with its partial kept, nothing
//      fails over, and the same host continues from the same byte once the
//      path is back (the engines' reconnect retry). Any connectivity error
//      while the path is up — a timeout, a reset, -1009 from a content
//      filter, a host that can't be found or reached — is the host's.
//   2. A request gives up after `requestTimeout` (20 s) without a byte.
//      URLSession's default is 60 s; 20 s is still several times the
//      longest normal gap on a live connection (a TLS handshake on a weak
//      mobile link takes a few seconds), and it makes a hung host cost
//      20 s per attempt instead of a minute.
//   3. An attempt made progress only if it brought `meaningfulBytes` (1 MB)
//      or the rest of the file. Two attempts in a row without that: the
//      host stalled — the next host is tried, the partial kept. A slow but
//      steady connection (a hotel Wi-Fi at 30 KB/s) is never «stalled»:
//      it isn't cut, or each cut comes after more than a megabyte.
//   4. Host health is remembered for `HostHealth.memory` (10 minutes), for
//      the rest of the set and the sets after it: a host that stalled is
//      tried after the other one; when both have, the one that last made
//      progress goes first.
//   5. Both hosts failing that way ends in `serversUnreachable` (a plain
//      message, a manual retry) and a bounded automatic retry by the
//      engine (`ModelServerRetry`: 5 s, 15 s, 60 s, then once a minute, for
//      10 minutes of wall time at most, however long each try takes — a
//      hung host's tries count too — and again on the next path change or app
//      activation) — never an unbounded loop under «You're offline».
//   6. A host that refuses (HTTP error) or sends another file (length or
//      hash) fails over at once, without counting against its health.
//

import Foundation
import os

nonisolated struct ResumableFetch: Sendable {
    /// One GET with its body streamed: `response` is called once, before any
    /// body, and may throw to stop the transfer; `body` gets the chunks in
    /// order. Swapped in the tests.
    typealias Transport = @Sendable (
        URLRequest,
        _ response: @escaping @Sendable (HTTPURLResponse) throws -> Void,
        _ body: @escaping @Sendable (Data) throws -> Void
    ) async throws -> Void

    enum Failure: LocalizedError, Equatable {
        /// The body ended before the file did.
        case cutShort
        /// A 206 or 416 for a range Daisy didn't ask for.
        case rangeMismatch
        /// The server answered with this HTTP status instead of the file.
        case status(Int)
        /// The host sent a body of another length than the manifest's: a
        /// proxy's page, an object replaced. Never kept as a partial.
        case wrongSize
        /// The host made no progress while the network was up — black-holed,
        /// throttled, resetting the connection.
        case stalled

        var errorDescription: String? {
            switch self {
            case .cutShort, .rangeMismatch:
                String(localized: "The model download was cut off. Check the connection and try again")
            case .status(let code):
                String(localized: "The model server refused the download (HTTP \(code)). Try again later")
            case .wrongSize:
                String(localized: "The model server sent a different file. Try again later")
            case .stalled:
                String(localized: "The model server isn’t responding. Try again later")
            }
        }
    }

    let directory: URL
    let transport: Transport
    /// Cuts after meaningful progress continued in one fetch before it ends
    /// as `cutShort` (the partial kept) — a bound on a pathological host,
    /// far above any real connection's.
    var resumes = 50
    /// Attempts in a row without meaningful progress that make a host
    /// «stalled» (policy 3).
    var stallAttempts = 2
    /// Whether the network path is up (NWPathMonitor): a cut while it's
    /// down is the network's, not the host's (policy 1).
    var networkIsUp: @Sendable () async -> Bool = { await MainActor.run { NetworkMonitor.shared.pathIsUp } }
    /// What the hosts did lately (policy 4).
    var health: HostHealth = .shared

    /// Policy 2.
    static let requestTimeout: TimeInterval = 20
    /// Policy 3.
    static let meaningfulBytes: Int64 = 1_000_000
    /// A partial untouched this long is removed.
    var maxAge: TimeInterval = 30 * 24 * 3600

    static let live = ResumableFetch(directory: ModelDownloadFolders.processFolder,
                                     transport: StreamingTransfer.transport)

    private static let log = Logger(subsystem: "app.essazanov.Daisy", category: "ModelHosting")

    struct Meta: Codable, Equatable {
        let repo: String
        let path: String
        let revision: String
        let size: Int64
        let sha256: String
        let url: String
        let etag: String?
        let lastModified: String?
        var validator: String? { etag ?? lastModified }

        func belongs(to file: MacModelHosting.File, url: URL) -> Bool {
            repo == file.repo && path == file.path && revision == file.revision
                && size == file.size && sha256 == file.sha256 && self.url == url.absoluteString
        }
    }

    static func host(_ url: URL) -> String {
        let host = url.host() ?? "host"
        return MacModelHosting.safePath(host) ? host : "host"
    }

    func partialURL(for file: MacModelHosting.File, from url: URL) -> URL {
        directory.appendingPathComponent("\(file.sha256).\(Self.host(url)).part")
    }

    func metaURL(for file: MacModelHosting.File, from url: URL) -> URL {
        directory.appendingPathComponent("\(file.sha256).\(Self.host(url)).json")
    }

    /// The request for `url`, continuing `have` bytes when there are any.
    static func request(for url: URL, have: Int64, validator: String?) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "GET"
        // Ranges are of the bytes as stored, never of a re-encoding.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if have > 0, let validator {
            request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range")
            request.setValue(validator, forHTTPHeaderField: "If-Range")
        }
        return request
    }

    /// `Content-Range: bytes <first>-<last>/<total>`.
    static func contentRange(_ value: String?) -> (first: Int64, last: Int64, total: Int64)? {
        guard let value, value.hasPrefix("bytes ") else { return nil }
        let parts = value.dropFirst(6).split(separator: "/")
        guard parts.count == 2, let total = Int64(parts[1]) else { return nil }
        let range = parts[0].split(separator: "-")
        guard range.count == 2, let first = Int64(range[0]), let last = Int64(range[1]) else { return nil }
        return (first, last, total)
    }

    /// A file that matches `file`'s size and SHA-256, at this host's partial
    /// path. The caller moves it into place, then calls `completed` — not
    /// before: a quit or a failed move in between leaves a verified file
    /// that the next run moves without fetching it again.
    func fetch(_ file: MacModelHosting.File, from url: URL,
               written: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var mayResume = true
        var resumed = 0
        var stalls = 0
        var rangeRetried = false
        let host = Self.host(url)
        while true {
            try Task.checkCancellation()
            let continued: Bool
            do {
                continued = try await transfer(file, from: url, mayResume: mayResume, written: written)
            } catch let cut as Interrupted {
                if Task.isCancelled { throw CancellationError() }
                // Policy 1: offline only when the path is down.
                guard await networkIsUp() else {
                    Self.log.notice("\(file.path, privacy: .public): the network path is down — kept for later")
                    throw URLError(.notConnectedToInternet)
                }
                if cut.meaningful {
                    // Policy 3: slow but moving is not a failure.
                    health.markProgress(host)
                    stalls = 0
                    resumed += 1
                    guard resumed <= resumes else { throw Failure.cutShort }
                    Self.log.notice("\(file.path, privacy: .public): cut after progress — continuing (\(resumed, privacy: .public))")
                    continue
                }
                stalls += 1
                guard stalls >= stallAttempts else { continue }
                Self.log.notice("\(file.path, privacy: .public): \(host, privacy: .public) stalled — \(cut.underlying.localizedDescription, privacy: .public)")
                health.markStalled(host)
                throw Failure.stalled
            } catch Failure.rangeMismatch where !rangeRetried {
                // Discarded already: once more, from the start.
                rangeRetried = true
                continue
            }
            let partial = partialURL(for: file, from: url)
            if MacModelHosting.valid(file, at: partial) {
                health.markProgress(host)
                return partial
            }
            discard(file, from: url)
            guard continued, mayResume else { throw MacModelHosting.Failure.integrity }
            // The stitched file is wrong: once more, from the start.
            Self.log.notice("\(file.path, privacy: .public): resumed copy failed its check — from the start")
            mayResume = false
        }
    }

    /// A transfer the transport broke off, with the bytes it had added.
    struct Interrupted: Error {
        let underlying: Error
        let advanced: Int64
        /// It brought `meaningfulBytes`, or the rest of the file (policy 3).
        let meaningful: Bool
    }

    /// One request. True when it continued bytes already on disk.
    private func transfer(_ file: MacModelHosting.File, from url: URL, mayResume: Bool,
                          written: @escaping @Sendable (Int64) -> Void) async throws -> Bool {
        let partial = partialURL(for: file, from: url)
        let metaURL = metaURL(for: file, from: url)
        var have = (try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let meta = (try? Data(contentsOf: metaURL)).flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
        if have > file.size || !mayResume || meta?.belongs(to: file, url: url) != true || meta?.validator == nil {
            if have > 0 { discard(file, from: url) }
            have = 0
        }
        // Complete already (the app quit between the last byte and the
        // move): the caller checks it.
        if have == file.size { return true }
        let request = Self.request(for: url, have: have, validator: have > 0 ? meta?.validator : nil)
        let sink = Sink(partial: partial, expectedSize: file.size)
        let requested = have
        do {
            try await transport(request, { response in
                switch response.statusCode {
                case 206 where requested > 0:
                    guard let range = Self.contentRange(response.value(forHTTPHeaderField: "Content-Range")) else {
                        throw Failure.rangeMismatch
                    }
                    // Another object behind the same URL: not this file.
                    guard range.total == file.size else { throw Failure.wrongSize }
                    guard range.first == requested else { throw Failure.rangeMismatch }
                    try sink.open(at: requested)
                case 200:
                    // A body of another length isn't this file — a proxy's
                    // page, a replaced object: never written as its partial.
                    let length = response.expectedContentLength
                    if length >= 0, length != file.size { throw Failure.wrongSize }
                    // A fresh start: ranges refused, the file changed, or none asked for.
                    try sink.open(at: 0)
                    let meta = Meta(repo: file.repo, path: file.path, revision: file.revision, size: file.size,
                                    sha256: file.sha256, url: url.absoluteString,
                                    etag: response.value(forHTTPHeaderField: "ETag"),
                                    lastModified: response.value(forHTTPHeaderField: "Last-Modified"))
                    try JSONEncoder().encode(meta).write(to: metaURL, options: .atomic)
                case 416 where requested > 0:
                    // The range is refused outright: from the start.
                    throw Failure.rangeMismatch
                default:
                    throw Failure.status(response.statusCode)
                }
            }, { data in
                written(try sink.write(data))
            })
        } catch {
            sink.close()
            switch error {
            case Failure.rangeMismatch, Failure.wrongSize:
                discard(file, from: url)
                throw error
            case is Failure, is CancellationError:
                throw error
            case let urlError as URLError where urlError.code == .cancelled:
                throw error
            case is URLError, _ where (error as NSError).domain == NSPOSIXErrorDomain:
                // A socket error the system didn't wrap as a URLError
                // (ECONNRESET, ETIMEDOUT, ENETUNREACH…): the same as its
                // URLError twin — counted for the stall rule, not raw.
                let advanced = max(0, sink.offset - sink.startedAt)
                let wanted = min(Self.meaningfulBytes, file.size - requested)
                throw Interrupted(underlying: error, advanced: advanced, meaningful: advanced >= wanted && advanced > 0)
            default:
                throw error
            }
        }
        sink.close()
        // The server ended the body early, cleanly: not this file.
        guard sink.offset == file.size else {
            discard(file, from: url)
            throw Failure.wrongSize
        }
        return sink.startedAt > 0
    }

    func discard(_ file: MacModelHosting.File, from url: URL) {
        try? FileManager.default.removeItem(at: partialURL(for: file, from: url))
        try? FileManager.default.removeItem(at: metaURL(for: file, from: url))
    }

    /// The file is in place: every host's partial of it goes.
    func completed(_ file: MacModelHosting.File) {
        discardAll([file])
    }

    /// Every partial of these files in this process's folder — a model
    /// removed in Settings, say.
    func discardAll(_ files: [MacModelHosting.File]) {
        let hashes = Set(files.map(\.sha256))
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for item in items where hashes.contains(Self.hash(of: item)) {
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// Bytes of `file` this host's partial holds in this process's folder.
    func bytesOnDisk(for file: MacModelHosting.File, from url: URL) -> Int64 {
        let size = (try? partialURL(for: file, from: url).resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return min(size, file.size)
    }

    /// Bytes of `file` already on disk in a partial, in any Daisy's folder:
    /// a download that continues needs room only for the rest. Reads only.
    static func bytesOnDisk(for file: MacModelHosting.File, host: String? = nil,
                            root: URL = ModelDownloadFolders.root) -> Int64 {
        let fm = FileManager.default
        let folders = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        var best: Int64 = 0
        for folder in folders {
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            where item.pathExtension == "part" && hash(of: item) == file.sha256
                && (host.map { item.lastPathComponent == "\(file.sha256).\($0).part" } ?? true) {
                let size = Int64((try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                best = max(best, min(size, file.size))
            }
        }
        return best
    }

    private static func hash(of item: URL) -> String {
        String(item.lastPathComponent.prefix { $0 != "." })
    }

    /// Partials of files no longer in the manifest (another revision), and
    /// any untouched for `maxAge`, in this process's folder.
    func removeStale(keeping hashes: Set<String>, now: Date = Date()) {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for item in items {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if !hashes.contains(Self.hash(of: item)) || now.timeIntervalSince(modified) > maxAge {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    /// The system says the network is gone.
    static func isOffline(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive].contains(error.code)
    }

    /// The network went (policy 1 — `fetch` throws -1009 only when the path
    /// is down): the same host is asked again once it's back, from the
    /// partial — never the other host.
    static func isNetworkLoss(_ error: Error) -> Bool { isOffline(error) }

    /// The partial being written.
    private final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private let partial: URL
        private let expectedSize: Int64
        private var handle: FileHandle?
        private(set) var offset: Int64 = 0
        private(set) var startedAt: Int64 = 0

        init(partial: URL, expectedSize: Int64) {
            self.partial = partial
            self.expectedSize = expectedSize
        }

        func open(at start: Int64) throws {
            try lock.withLock {
                if start == 0 {
                    FileManager.default.createFile(atPath: partial.path, contents: nil)
                }
                let handle = try FileHandle(forWritingTo: partial)
                try handle.truncate(atOffset: UInt64(start))
                try handle.seek(toOffset: UInt64(start))
                self.handle = handle
                offset = start
                startedAt = start
            }
        }

        /// The file's bytes on disk after this chunk.
        func write(_ data: Data) throws -> Int64 {
            try lock.withLock {
                guard let handle else { throw MacModelHosting.Failure.integrity }
                // Longer than the file: not this file.
                guard offset + Int64(data.count) <= expectedSize else { throw Failure.wrongSize }
                try handle.write(contentsOf: data)
                offset += Int64(data.count)
                return offset
            }
        }

        func close() {
            lock.withLock {
                try? handle?.synchronize()
                try? handle?.close()
                handle = nil
            }
        }
    }
}

/// What each host did lately (policy 4): when it last stalled, when it last
/// made progress. In memory only — a launch starts trusting both again.
nonisolated final class HostHealth: @unchecked Sendable {
    static let shared = HostHealth()
    /// How long a stall is held against a host.
    static let memory: TimeInterval = 10 * 60

    private let lock = NSLock()
    private let now: @Sendable () -> Date
    private var stalledAt: [String: Date] = [:]
    private var progressAt: [String: Date] = [:]

    init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    func markStalled(_ host: String) { lock.withLock { stalledAt[host] = now() } }
    func markProgress(_ host: String) { lock.withLock { progressAt[host] = now() } }

    func isStalled(_ host: String) -> Bool {
        lock.withLock { stalledAt[host].map { now().timeIntervalSince($0) < Self.memory } ?? false }
    }

    /// `hosts` in the order to try them: the ones not stalled lately in
    /// the order given, then the stalled ones, the latest to make progress
    /// first.
    func order(_ hosts: [String]) -> [String] {
        lock.withLock {
            let moment = now()
            func stalled(_ host: String) -> Bool {
                stalledAt[host].map { moment.timeIntervalSince($0) < Self.memory } ?? false
            }
            let fine = hosts.filter { !stalled($0) }
            let held = hosts.filter(stalled).enumerated().sorted { a, b in
                let pa = progressAt[a.element] ?? .distantPast, pb = progressAt[b.element] ?? .distantPast
                return pa != pb ? pa > pb : a.offset < b.offset
            }.map(\.element)
            return fine + held
        }
    }
}

/// Where partials live: a folder per running Daisy, claimed with a lock
/// held for the process's lifetime — the way `LinkDownloadFolders` keeps
/// link downloads apart. At its claim a launch adopts the partials of every
/// Daisy that is gone (they are continued, not thrown away) and leaves a
/// live one's folder alone, so a second Daisy with another manifest never
/// deletes the first one's download.
nonisolated enum ModelDownloadFolders {
    /// A folder with no lock beside it is left alone until untouched this long.
    static let staleAge: TimeInterval = 24 * 3600

    /// The test host keeps its own, in the temporary folder: it runs on
    /// the real home folder and must not claim or adopt there.
    static var root: URL {
        if TestHost.isActive {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("DaisyTestModelDownloads", isDirectory: true)
        }
        return (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("app.essazanov.Daisy/ModelDownloads", isDirectory: true)
    }

    private static let processOwner = claim(in: root)

    /// This process's folder; without a lock (it couldn't be taken), one
    /// named after the process that others leave for a day.
    static var processFolder: URL {
        processOwner?.folder ?? root.appendingPathComponent("unlocked-\(getpid())", isDirectory: true)
    }

    /// Claims a folder in `root` and moves into it the partials of the
    /// Daisys that are gone.
    static func claim(in root: URL, now: Date = Date()) -> LinkDownloadOwner? {
        guard let owner = LinkDownloadOwner.claim(in: root) else { return nil }
        adoptAbandoned(into: owner.folder, in: root, now: now)
        return owner
    }

    static func adoptAbandoned(into own: URL, in root: URL, now: Date = Date()) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        let suffix = LinkDownloadFolders.lockSuffix
        let owners = Set(names.map { $0.hasSuffix(suffix) ? String($0.dropLast(suffix.count)) : $0 })
        for name in owners where name != own.lastPathComponent {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let lock = root.appendingPathComponent(name + suffix)
            switch LinkDownloadOwner.state(ofLock: lock) {
            case .alive:
                continue
            case .gone(let descriptor):
                // Moved while the lock is held, so no other launch takes
                // the same folder at the same time.
                for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                    let target = own.appendingPathComponent(item.lastPathComponent)
                    if fm.fileExists(atPath: target.path) { try? fm.removeItem(at: item) }
                    else { try? fm.moveItem(at: item, to: target) }
                }
                try? fm.removeItem(at: folder)
                unlink(lock.path)
                close(descriptor)
            case .noLock:
                let touched = (try? fm.attributesOfItem(atPath: folder.path)[.modificationDate]) as? Date
                if touched.map({ now.timeIntervalSince($0) > staleAge }) ?? true {
                    try? fm.removeItem(at: folder)
                }
            }
        }
    }
}

/// The live transport: a data task whose body is handed on as it arrives.
nonisolated final class StreamingTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let transport: ResumableFetch.Transport = { request, response, body in
        try await StreamingTransfer(response: response, body: body).run(request)
    }

    private let onResponse: @Sendable (HTTPURLResponse) throws -> Void
    private let onBody: @Sendable (Data) throws -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var task: URLSessionDataTask?
    private var cancelled = false
    private var failure: Error?

    init(response: @escaping @Sendable (HTTPURLResponse) throws -> Void,
         body: @escaping @Sendable (Data) throws -> Void) {
        onResponse = response
        onBody = body
    }

    func run(_ request: URLRequest) async throws {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let started: Bool = lock.withLock {
                    guard !cancelled else { return false }
                    self.continuation = continuation
                    let task = session.dataTask(with: request)
                    self.task = task
                    task.resume()
                    return true
                }
                if !started { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            lock.withLock { () -> URLSessionDataTask? in
                cancelled = true
                return task
            }?.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw MacModelHosting.Failure.integrity }
            try onResponse(http)
            completionHandler(.allow)
        } catch {
            lock.withLock { failure = error }
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard lock.withLock({ failure == nil }) else { return }
        do {
            try onBody(data)
        } catch {
            lock.withLock { failure = error }
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, failure) = lock.withLock { () -> (CheckedContinuation<Void, Error>?, Error?) in
            defer { self.continuation = nil }
            return (self.continuation, self.failure)
        }
        if let failure {
            continuation?.resume(throwing: failure)
        } else if let error {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
    }
}

/// A person's own Hugging Face token never leaves with Daisy's downloads.
/// FluidAudio's Hub client reads `HF_TOKEN` (and two other names) from the
/// environment and WhisperKit's also `HF_TOKEN_PATH` and `HF_HOME`; Daisy
/// is not sandboxed, so a token set for a developer's shell or by
/// `launchctl setenv` would reach this process. They are removed from its
/// environment at launch, before any library runs, and again before every
/// library download window. WhisperKit's Hub client also reads
/// `~/.cache/huggingface/token`, which can't be switched off: Daisy never
/// lets it download (`WhisperEngine.download`, `ensureWhisperTokenizer`).
nonisolated enum HubCredentials {
    static let variables = ["HF_TOKEN", "HUGGING_FACE_HUB_TOKEN", "HUGGINGFACEHUB_API_TOKEN",
                            "HF_TOKEN_PATH", "HF_HOME"]

    static func scrub() {
        for name in variables where getenv(name) != nil { unsetenv(name) }
    }

    /// The ones still set — none after `scrub`.
    static var present: [String] {
        variables.filter { ProcessInfo.processInfo.environment[$0] != nil }
    }
}
