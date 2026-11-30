// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  ResumableFetchTests.swift
//  DaisyTests
//
//  A model file cut short continues across launches (Range + If-Range),
//  starts over when the server refuses the range or the stitched file fails
//  its hash, and no request carries a credential. Also: a Hugging Face
//  token in the environment is removed, and the Whisper tokenizer WhisperKit
//  will load is always the pinned copy. All on a stubbed transport and
//  temporary folders.
//

import CryptoKit
import Foundation
import Testing
@testable import Daisy

/// A fake server: one handler per request, every request kept.
private final class StubServer: @unchecked Sendable {
    struct Reply {
        var status: Int
        var headers: [String: String] = [:]
        var chunks: [Data]
        var then: Error? = nil
        /// No response at all (a connection that couldn't be made).
        var before: Error? = nil
    }

    private let lock = NSLock()
    private var handler: (URLRequest, Int) -> Reply
    private(set) var requests: [URLRequest] = []

    init(_ handler: @escaping (URLRequest, Int) -> Reply) { self.handler = handler }

    var transport: ResumableFetch.Transport {
        { [self] request, response, body in
            let reply = lock.withLock { () -> Reply in
                requests.append(request)
                return handler(request, requests.count)
            }
            if let error = reply.before { throw error }
            try response(HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                         headerFields: reply.headers)!)
            for chunk in reply.chunks { try body(chunk) }
            if let error = reply.then { throw error }
        }
    }

    var all: [URLRequest] { lock.withLock { requests } }
}

@Suite("Resumable model fetch")
struct ResumableFetchTests {
    private let data = Data((0..<100).map { UInt8($0) })
    private let url = URL(string: "https://models.mydaisy.io/FluidInference/x/resolve/main/weight.bin")!

    private var file: MacModelHosting.File {
        MacModelHosting.File(repo: "FluidInference/x", revision: String(repeating: "a", count: 40),
                             path: "weight.bin", size: Int64(data.count), runtime: true,
                             sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("resumable-\(UUID().uuidString)", isDirectory: true)
    }

    private func full() -> StubServer.Reply {
        StubServer.Reply(status: 200, headers: ["ETag": "\"e1\"", "Content-Length": "100"], chunks: [data])
    }

    /// The first 40 bytes, then the connection drops.
    private func cut() -> StubServer.Reply {
        StubServer.Reply(status: 200, headers: ["ETag": "\"e1\""], chunks: [data.prefix(40)],
                         then: URLError(.networkConnectionLost))
    }

    @Test("Quit after a cut: the next launch asks only for the rest, and the file checks out")
    func resumeAfterCut() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = StubServer { request, n in
            if n == 1 { return cut() }
            return StubServer.Reply(status: 206, headers: ["Content-Range": "bytes 40-99/100", "ETag": "\"e1\""],
                                    chunks: [data.suffix(from: 40)])
        }
        // This launch loses the network at the cut…
        let first = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { false }, health: HostHealth())
        await #expect(throws: (any Error).self) { _ = try await first.fetch(file, from: url) { _ in } }
        // …the bytes stay on disk; the next launch continues them.
        let next = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        let done = try await next.fetch(file, from: url) { _ in }
        #expect(try Data(contentsOf: done) == data)
        let requests = server.all
        #expect(requests.count == 2)
        #expect(requests[1].value(forHTTPHeaderField: "Range") == "bytes=40-")
        #expect(requests[1].value(forHTTPHeaderField: "If-Range") == "\"e1\"")
        // Never a credential.
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
        // The meta stays until the file is in place (`completed`).
        #expect(FileManager.default.fileExists(atPath: next.metaURL(for: file, from: url).path))
        next.completed(file)
        #expect(!FileManager.default.fileExists(atPath: next.partialURL(for: file, from: url).path))
    }

    @Test("The server refuses the range (200): the file starts over")
    func rangeRefused() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = StubServer { _, n in n == 1 ? cut() : full() }
        // The network goes at the cut: the partial stays.
        let down = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { false }, health: HostHealth())
        _ = try? await down.fetch(file, from: url) { _ in }
        let fetch = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        let done = try await fetch.fetch(file, from: url) { _ in }
        #expect(try Data(contentsOf: done) == data)
        #expect(server.all.count == 2)
    }

    @Test("A 206 for another range, or a 416: discarded and fetched from the start")
    func rangeMismatch() async throws {
        for wrong in [StubServer.Reply(status: 206, headers: ["Content-Range": "bytes 0-99/100"], chunks: [data]),
                      StubServer.Reply(status: 416, chunks: [])] {
            let dir = folder()
            defer { try? FileManager.default.removeItem(at: dir) }
            let server = StubServer { _, n in
                switch n {
                case 1: cut()
                case 2: wrong
                default: full()
                }
            }
            // The network goes at the cut: the partial stays.
            let down = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { false }, health: HostHealth())
            _ = try? await down.fetch(file, from: url) { _ in }
            let fetch = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { true }, health: HostHealth())
            let done = try await fetch.fetch(file, from: url) { _ in }
            #expect(try Data(contentsOf: done) == data)
            #expect(server.all.last?.value(forHTTPHeaderField: "Range") == nil)
        }
    }

    @Test("The stitched file fails its hash: fetched once more from the start")
    func hashMismatch() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = StubServer { _, n in
            switch n {
            case 1: cut()
            case 2: StubServer.Reply(status: 206, headers: ["Content-Range": "bytes 40-99/100"],
                                     chunks: [Data(repeating: 0xFF, count: 60)])
            default: full()
            }
        }
        // The network goes at the cut: the partial stays.
        let down = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { false }, health: HostHealth())
        _ = try? await down.fetch(file, from: url) { _ in }
        let fetch = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        let done = try await fetch.fetch(file, from: url) { _ in }
        #expect(try Data(contentsOf: done) == data)
        #expect(server.all.count == 3)
        #expect(server.all[2].value(forHTTPHeaderField: "Range") == nil)
    }

    @Test("Wrong from the start, with nothing resumed: an integrity failure, nothing kept")
    func wrongFromStart() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = StubServer { _, _ in
            StubServer.Reply(status: 200, headers: ["ETag": "\"e1\""], chunks: [Data(repeating: 1, count: 100)])
        }
        let fetch = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        await #expect(throws: (any Error).self) { _ = try await fetch.fetch(file, from: url) { _ in } }
        #expect(!FileManager.default.fileExists(atPath: fetch.partialURL(for: file, from: url).path))
    }

    @Test("A partial of another revision, or an old one, is removed")
    func staleRemoved() throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fetch = ResumableFetch(directory: dir, transport: StubServer { _, _ in full() }.transport, networkIsUp: { true }, health: HostHealth())
        let current = dir.appendingPathComponent("aaaa.models.mydaisy.io.part")
        let other = dir.appendingPathComponent("bbbb.huggingface.co.part")
        let old = dir.appendingPathComponent("cccc.models.mydaisy.io.part")
        for item in [current, other, old] { try Data([1]).write(to: item) }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -40 * 24 * 3600)],
                                              ofItemAtPath: old.path)
        fetch.removeStale(keeping: ["aaaa", "cccc"])
        #expect(FileManager.default.fileExists(atPath: current.path))
        #expect(!FileManager.default.fileExists(atPath: other.path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test("Content-Range is read strictly")
    func contentRange() {
        #expect(ResumableFetch.contentRange("bytes 40-99/100")! == (40, 99, 100))
        #expect(ResumableFetch.contentRange("bytes 40-99/*") == nil)
        #expect(ResumableFetch.contentRange(nil) == nil)
    }
}

@Suite("Hugging Face credentials")
struct HubCredentialsTests {
    @Test("A token in the environment is gone after the scrub")
    func scrub() {
        for name in HubCredentials.variables { setenv(name, "hf_secret", 1) }
        #expect(!HubCredentials.present.isEmpty)
        HubCredentials.scrub()
        #expect(HubCredentials.present.isEmpty)
        #expect(ProcessInfo.processInfo.environment["HF_TOKEN"] == nil)
    }
}

@Suite("Whisper tokenizer is the pinned copy")
struct WhisperTokenizerPinnedTests {
    private let tokenizer = Data("{\"pinned\":true}".utf8)
    private let config = Data("{\"cfg\":1}".utf8)

    private func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private var catalog: [MacModelHosting.File] {
        [MacModelHosting.File(repo: MacModelHosting.tokenizerRepo, revision: String(repeating: "b", count: 40),
                              path: "tokenizer.json", size: Int64(tokenizer.count), runtime: true, sha256: sha(tokenizer)),
         MacModelHosting.File(repo: MacModelHosting.tokenizerRepo, revision: String(repeating: "b", count: 40),
                              path: "tokenizer_config.json", size: Int64(config.count), runtime: true, sha256: sha(config))]
    }

    private func fetch(_ asked: Counter) -> MacModelHosting.Fetch {
        { [tokenizer, config] url, _ in
            asked.add()
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try (url.lastPathComponent == "tokenizer.json" ? tokenizer : config).write(to: temp)
            return (temp, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test("An older copy that reads fine is used at once; the pinned one comes in the background and replaces it next time")
    func staleHubCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tok-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("base"), model = root.appendingPathComponent("model")
        let hub = MacModelHosting.whisperTokenizerSearchPaths(modelFolder: model, tokenizerBase: base)[0]
        try FileManager.default.createDirectory(at: hub, withIntermediateDirectories: true)
        try Data("{\"from\":\"main\"}".utf8).write(to: hub.appendingPathComponent("tokenizer.json"))
        let asked = Counter()
        let background = try await MacModelHosting.ensureWhisperTokenizer(modelFolder: model, tokenizerBase: base,
                                                                          fetch: fetch(asked), catalog: catalog,
                                                                          loadsLocally: { _ in true })
        // Used for this load as it is: still there.
        #expect(FileManager.default.fileExists(atPath: hub.appendingPathComponent("tokenizer.json").path))
        let task = try #require(background)
        await task.value
        #expect(try Data(contentsOf: model.appendingPathComponent("tokenizer.json")) == tokenizer)
        #expect(asked.value == 2)
        // Next load: the pinned copy is ready, the older one goes, nothing fetched.
        let next = try await MacModelHosting.ensureWhisperTokenizer(modelFolder: model, tokenizerBase: base,
                                                                    fetch: fetch(asked), catalog: catalog)
        #expect(next == nil)
        #expect(!FileManager.default.fileExists(atPath: hub.appendingPathComponent("tokenizer.json").path))
        #expect(asked.value == 2)
    }

    @Test("An older copy that doesn't read: the pinned one is fetched before the load")
    func unreadableCopyFetchedNow() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tok-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("base"), model = root.appendingPathComponent("model")
        let hub = MacModelHosting.whisperTokenizerSearchPaths(modelFolder: model, tokenizerBase: base)[0]
        try FileManager.default.createDirectory(at: hub, withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: hub.appendingPathComponent("tokenizer.json"))
        let asked = Counter()
        let background = try await MacModelHosting.ensureWhisperTokenizer(modelFolder: model, tokenizerBase: base,
                                                                          fetch: fetch(asked), catalog: catalog)
        #expect(background == nil)
        #expect(try Data(contentsOf: model.appendingPathComponent("tokenizer.json")) == tokenizer)
        #expect(!FileManager.default.fileExists(atPath: hub.appendingPathComponent("tokenizer.json").path))
    }

    @Test("An earlier copy that is the pinned one is used at once, with no network")
    func offlinePinnedEarlierCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tok-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("base"), model = root.appendingPathComponent("model")
        let hub = MacModelHosting.whisperTokenizerSearchPaths(modelFolder: model, tokenizerBase: base)[0]
        try FileManager.default.createDirectory(at: hub, withIntermediateDirectories: true)
        try tokenizer.write(to: hub.appendingPathComponent("tokenizer.json"))
        try config.write(to: hub.appendingPathComponent("tokenizer_config.json"))
        let asked = Counter()
        let counting: MacModelHosting.Fetch = { _, _ in asked.add(); throw URLError(.notConnectedToInternet) }
        let background = try await MacModelHosting.ensureWhisperTokenizer(modelFolder: model, tokenizerBase: base,
                                                                          fetch: counting, catalog: catalog)
        #expect(background == nil)
        #expect(asked.value == 0)
        #expect(FileManager.default.fileExists(atPath: hub.appendingPathComponent("tokenizer.json").path))
    }

    @Test("A config.json the loader would choke on is fetched again, so WhisperKit never falls back to the Hub")
    func brokenConfigRefetched() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tok-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = root.appendingPathComponent("openai_whisper-test")
        try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
        try tokenizer.write(to: model.appendingPathComponent("tokenizer.json"))
        try config.write(to: model.appendingPathComponent("tokenizer_config.json"))
        try Data("{not json".utf8).write(to: model.appendingPathComponent("config.json"))
        let variantConfig = Data("{\"variant\":1}".utf8)
        let files = catalog + [MacModelHosting.File(repo: MacModelHosting.whisperRepo, revision: String(repeating: "c", count: 40),
                                                    path: "openai_whisper-test/config.json", size: Int64(variantConfig.count),
                                                    runtime: true, sha256: sha(variantConfig))]
        let asked = Counter()
        let fetch: MacModelHosting.Fetch = { url, _ in
            asked.add()
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try variantConfig.write(to: temp)
            return (temp, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        try await MacModelHosting.ensureWhisperTokenizer(modelFolder: model, tokenizerBase: nil, fetch: fetch, catalog: files)
        #expect(try Data(contentsOf: model.appendingPathComponent("config.json")) == variantConfig)
        #expect(asked.value == 1)
    }

    @Test("When the pinned copy can't be had, the load stops before WhisperKit")
    func fetchFails() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tok-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let failing: MacModelHosting.Fetch = { _, _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: (any Error).self) {
            try await MacModelHosting.ensureWhisperTokenizer(modelFolder: root.appendingPathComponent("model"),
                                                             tokenizerBase: root.appendingPathComponent("base"),
                                                             fetch: failing, catalog: catalog)
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

// MARK: - Hosts, space, joins, cancels, processes

/// One file of a set the way `MacModelHosting` fetches it, on a stub per host.
@Suite("Model hosting — resuming across hosts and launches")
struct ModelHostingResumeTests {
    private let data = Data((0..<100).map { UInt8(255 - $0) })

    private var file: MacModelHosting.File {
        MacModelHosting.File(repo: "FluidInference/silero-vad-coreml", revision: String(repeating: "e", count: 40),
                             path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/coremldata.bin",
                             size: Int64(data.count), runtime: true,
                             sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    private func folder(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    }

    private func mirror(_ request: URLRequest) -> Bool { request.url?.host() == "models.mydaisy.io" }

    private func cut() -> StubServer.Reply {
        StubServer.Reply(status: 200, headers: ["ETag": "\"m1\""], chunks: [data.prefix(40)],
                         then: URLError(.networkConnectionLost))
    }

    private func rest(from offset: Int) -> StubServer.Reply {
        StubServer.Reply(status: 206, headers: ["Content-Range": "bytes \(offset)-99/100", "ETag": "\"m1\""],
                         chunks: [data.suffix(from: offset)])
    }

    @Test("Wi-Fi drops on the mirror: no fallback to Hugging Face; back online, the mirror continues from the same byte")
    func cutThenReconnect() async throws {
        let partials = folder("partials"), target = folder("model")
        defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
        let server = StubServer { request, n in n == 1 ? cut() : rest(from: 40) }
        let net = Flag(false)
        let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { net.value }, health: HostHealth())
        do {
            try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
            Issue.record("expected the network loss")
        } catch {
            #expect((error as? URLError)?.code == .notConnectedToInternet)
        }
        #expect(server.all.allSatisfy(mirror))       // Hugging Face never asked
        net.value = true
        try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
        #expect(try Data(contentsOf: target.appendingPathComponent(file.path)) == data)
        #expect(server.all.count == 2)
        #expect(server.all[1].value(forHTTPHeaderField: "Range") == "bytes=40-")
        #expect(server.all.allSatisfy(mirror))
        // In place: no partial left.
        #expect((try? FileManager.default.contentsOfDirectory(atPath: partials.path))?.isEmpty ?? true)
    }

    @Test("The mirror lacks the file (404): Hugging Face")
    func mirrorMissingFallsBack() async throws {
        let partials = folder("partials"), target = folder("model")
        defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
        let server = StubServer { request, _ in
            mirror(request) ? StubServer.Reply(status: 404, chunks: [])
                            : StubServer.Reply(status: 200, headers: ["ETag": "\"h1\""], chunks: [data])
        }
        let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
        #expect(try Data(contentsOf: target.appendingPathComponent(file.path)) == data)
        #expect(server.all.map { $0.url?.host() } == ["models.mydaisy.io", "huggingface.co"])
    }

    @Test("Trying the other host keeps the first host's partial until the file is in place")
    func otherHostKeepsPartial() async throws {
        let partials = folder("partials"), target = folder("model")
        defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
        let net = Flag(false)
        let server = StubServer { request, n in
            switch n {
            case 1: return cut()                                              // mirror, cut at 40, network down
            case 2: return StubServer.Reply(status: 503, chunks: [])           // mirror refuses
            case 3:                                                           // Hugging Face, then the path goes
                net.value = false
                return StubServer.Reply(status: 200, headers: ["ETag": "\"h1\""], chunks: [data.prefix(10)],
                                        then: URLError(.notConnectedToInternet))
            default: return rest(from: 40)                                    // mirror again, from 40
            }
        }
        let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { net.value }, health: HostHealth())
        let mirrorURL = try MacModelHosting.url(for: file, source: .mirror)
        _ = try? await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
        net.value = true
        _ = try? await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
        #expect(server.all.count == 3)
        net.value = true
        let mirrorPartial = resumable.partialURL(for: file, from: mirrorURL)
        #expect(Int64((try? mirrorPartial.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) == 40)
        try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
        #expect(try Data(contentsOf: target.appendingPathComponent(file.path)) == data)
        #expect(server.all.last?.value(forHTTPHeaderField: "Range") == "bytes=40-")
        #expect((try? FileManager.default.contentsOfDirectory(atPath: partials.path))?.isEmpty ?? true)
    }

    @Test("A mirror that times out or resets with no progress while the network is up: Hugging Face, at once")
    func stalledMirrorFallsBack() async throws {
        for failure in [URLError(.timedOut), URLError(.networkConnectionLost)] {
            let partials = folder("partials"), target = folder("model")
            defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
            let server = StubServer { request, _ in
                mirror(request) ? StubServer.Reply(status: 200, headers: ["ETag": "\"m1\""], chunks: [], then: failure)
                                : StubServer.Reply(status: 200, headers: ["ETag": "\"h1\""], chunks: [data])
            }
            let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { true }, health: HostHealth())
            try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
            #expect(try Data(contentsOf: target.appendingPathComponent(file.path)) == data)
            #expect(server.all.map { $0.url?.host() } == ["models.mydaisy.io", "models.mydaisy.io", "huggingface.co"])
        }
    }

    @Test("Both hosts stalled with the network up: a plain failure, not «offline», so no reconnect loop")
    func bothStalledEnds() async throws {
        let partials = folder("partials"), target = folder("model")
        defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
        let server = StubServer { _, _ in StubServer.Reply(status: 200, chunks: [], then: URLError(.networkConnectionLost)) }
        let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        do {
            try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
            Issue.record("expected a failure")
        } catch {
            #expect(error as? MacModelHosting.Failure == .serversUnreachable)
            #expect(!NetworkMonitor.isOfflineError(error))
        }
        #expect(server.all.count == 4)   // two tries each, then the end
    }

    @Test("A 200 of another length (a proxy page, a replaced object) is a host failure, never kept as a partial")
    func wrongLengthFallsBack() async throws {
        let shortBodies = [StubServer.Reply(status: 200, headers: ["ETag": "\"m1\"", "Content-Length": "50"], chunks: [data.prefix(50)]),
                           StubServer.Reply(status: 200, headers: ["ETag": "\"m1\""], chunks: [data.prefix(50)])]
        for short in shortBodies {
            let partials = folder("partials"), target = folder("model")
            defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
            let server = StubServer { request, _ in
                mirror(request) ? short : StubServer.Reply(status: 200, headers: ["ETag": "\"h1\""], chunks: [data])
            }
            let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { true }, health: HostHealth())
            // The mirror alone: its short body leaves no partial.
            let mirrorURL = try MacModelHosting.url(for: file, source: .mirror)
            await #expect(throws: ResumableFetch.Failure.wrongSize) {
                _ = try await resumable.fetch(file, from: mirrorURL) { _ in }
            }
            #expect(!FileManager.default.fileExists(atPath: resumable.partialURL(for: file, from: mirrorURL).path))
            try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
            #expect(try Data(contentsOf: target.appendingPathComponent(file.path)) == data)
            #expect(server.all.last?.url?.host() == "huggingface.co")
        }
    }

    @Test("A verified file left in the partials (quit before the move) is put in place without fetching")
    func verifiedPartialMovedWithoutRefetch() async throws {
        let partials = folder("partials"), target = folder("model")
        defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
        let mirrorURL = try MacModelHosting.url(for: file, source: .mirror)
        let first = StubServer { _, _ in StubServer.Reply(status: 200, headers: ["ETag": "\"m1\""], chunks: [data]) }
        _ = try await ResumableFetch(directory: partials, transport: first.transport, networkIsUp: { true }, health: HostHealth()).fetch(file, from: mirrorURL) { _ in }
        let none = StubServer { _, _ in StubServer.Reply(status: 500, chunks: []) }
        try await MacModelHosting.prefetch(.sileroVAD, into: target,
                                           resumable: ResumableFetch(directory: partials, transport: none.transport, networkIsUp: { true }, health: HostHealth()),
                                           catalog: [file])
        #expect(try Data(contentsOf: target.appendingPathComponent(file.path)) == data)
        #expect(none.all.isEmpty)
    }

    @Test("Space: bytes a partial holds count as there")
    func spaceCountsPartials() throws {
        let target = folder("model")
        defer { try? FileManager.default.removeItem(at: target) }
        let entry = MacModelHosting.Entry(file: file, localPath: file.path)
        #expect(MacModelHosting.bytesToFetch([entry], in: target, partialBytes: { _ in 0 }) == 100)
        #expect(MacModelHosting.bytesToFetch([entry], in: target, partialBytes: { _ in 90 }) == 10)
        try FileManager.default.createDirectory(at: target.appendingPathComponent(file.path).deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: target.appendingPathComponent(file.path))
        #expect(MacModelHosting.bytesToFetch([entry], in: target, partialBytes: { _ in 0 }) == 0)
    }

    @Test("Space: the partial is found in any Daisy's folder")
    func bytesOnDiskAcrossFolders() throws {
        let root = folder("root")
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = root.appendingPathComponent("123-abc", isDirectory: true)
        try FileManager.default.createDirectory(at: owner, withIntermediateDirectories: true)
        try Data(count: 70).write(to: owner.appendingPathComponent("\(file.sha256).models.mydaisy.io.part"))
        #expect(ResumableFetch.bytesOnDisk(for: file, root: root) == 70)
    }
}

@Suite("Model hosting — one fetch per set, cancels")
struct ModelHostingCoalescingTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("coalesce-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("A diarizer load that waited for the tour's fetch loads again instead of keeping its error")
    func repairAfterWaitingLoadsAgain() async throws {
        let dir = folder()
        let gate = AsyncGate()
        let fetch = Task {
            try await MacModelHosting.coalesced(.diarizer, into: dir) { await gate.wait() }
        }
        try await Task.sleep(for: .milliseconds(50))
        let repair = Task { try await MacModelHosting.repairAfterFailedLoad(.diarizer, in: dir, catalog: []) }
        try await Task.sleep(for: .milliseconds(50))
        await gate.open()
        try await fetch.value
        #expect(try await repair.value)
    }

    @Test("Cancel, then ask again before the old fetch has unwound: a new fetch starts")
    func cancelThenAskAgain() async throws {
        let dir = folder()
        let runs = Counter()
        let body: @Sendable () async throws -> Void = {
            runs.add()
            while true { try await Task.sleep(for: .milliseconds(10)) }
        }
        let first = Task { try await MacModelHosting.coalesced(.sileroVAD, into: dir, body) }
        try await Task.sleep(for: .milliseconds(30))
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        let second = Task { try await MacModelHosting.coalesced(.sileroVAD, into: dir, body) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(runs.value == 2)
        second.cancel()
        _ = try? await second.value
    }

    @Test("A cancelled waiter returns at once; the fetch goes on for the other")
    func cancelledWaiterReturnsPromptly() async throws {
        let dir = folder()
        let gate = AsyncGate()
        let owner = Task { try await MacModelHosting.coalesced(.parakeetV3, into: dir) { await gate.wait() } }
        try await Task.sleep(for: .milliseconds(30))
        let joiner = Task { try await MacModelHosting.coalesced(.parakeetV3, into: dir) { Issue.record("a second fetch ran") } }
        try await Task.sleep(for: .milliseconds(30))
        joiner.cancel()
        await #expect(throws: CancellationError.self) { try await joiner.value }   // while the gate is still shut
        await gate.open()
        try await owner.value
    }

    @Test("Removing a model stops its running fetch and waits for it; the next ask starts afresh")
    func cancelFetchForRemoval() async throws {
        let dir = folder()
        let runs = Counter()
        let body: @Sendable () async throws -> Void = {
            runs.add()
            while true { try await Task.sleep(for: .milliseconds(10)) }
        }
        let running = Task { try await MacModelHosting.coalesced(.parakeetV3, into: dir, body) }
        try await Task.sleep(for: .milliseconds(30))
        await MacModelHosting.cancelFetch(.parakeetV3, into: dir)
        await #expect(throws: CancellationError.self) { try await running.value }
        let again = Task { try await MacModelHosting.coalesced(.parakeetV3, into: dir, body) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(runs.value == 2)
        again.cancel()
        _ = try? await again.value
    }

    @Test("A fetcher waiting for the same file returns at once when cancelled")
    func fileGateCancel() async throws {
        let gate = MacModelHosting.FileGate()
        let key = UUID().uuidString
        let held = try await gate.acquire(key)
        #expect(!held.waited)
        let waiter = Task { try await gate.acquire(key) }
        try await Task.sleep(for: .milliseconds(30))
        waiter.cancel()
        await #expect(throws: CancellationError.self) { _ = try await waiter.value }
        gate.release(key, held)
        let next = try await gate.acquire(key)
        #expect(!next.waited)
        gate.release(key, next)
    }
}

@Suite("Model downloads — one folder per Daisy")
struct ModelDownloadFoldersTests {
    @Test("A gone Daisy's partials are adopted; a live one's are left alone")
    func adoptAndSpare() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owners-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        // A live Daisy: its lock is held for as long as `alive` exists.
        let alive = try #require(LinkDownloadOwner.claim(in: root, name: "1-live"))
        try Data([1]).write(to: alive.folder.appendingPathComponent("aaaa.models.mydaisy.io.part"))
        // A gone one: the lock file is there and nobody holds it.
        let gone = root.appendingPathComponent("2-gone", isDirectory: true)
        try fm.createDirectory(at: gone, withIntermediateDirectories: true)
        fm.createFile(atPath: root.appendingPathComponent("2-gone" + LinkDownloadFolders.lockSuffix).path, contents: nil)
        try Data([2, 2]).write(to: gone.appendingPathComponent("bbbb.models.mydaisy.io.part"))

        let mine = try #require(ModelDownloadFolders.claim(in: root))
        #expect(fm.fileExists(atPath: mine.folder.appendingPathComponent("bbbb.models.mydaisy.io.part").path))
        #expect(!fm.fileExists(atPath: gone.path))
        // This Daisy's clean-up keeps only its own manifest's files — and only in its folder.
        ResumableFetch(directory: mine.folder, transport: { _, _, _ in }).removeStale(keeping: [])
        #expect(!fm.fileExists(atPath: mine.folder.appendingPathComponent("bbbb.models.mydaisy.io.part").path))
        #expect(fm.fileExists(atPath: alive.folder.appendingPathComponent("aaaa.models.mydaisy.io.part").path))
        withExtendedLifetime(alive) {}
    }
}

private actor AsyncGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func open() {
        isOpen = true
        for w in waiting { w.resume() }
        waiting.removeAll()
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool
    init(_ value: Bool) { stored = value }
    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

// MARK: - Failover policy (ResumableFetch.swift, top)

@Suite("Model hosting — the failover policy")
struct FailoverPolicyTests {
    private static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private func folder(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    }

    /// The speaker models' set, three files of 64 KB.
    private let blobs: [String: Data] = [
        "pyannote_segmentation.mlmodelc/a.bin": Data((0..<65_536).map { UInt8($0 % 251) }),
        "pyannote_segmentation.mlmodelc/b.bin": Data((0..<65_536).map { UInt8($0 % 241) }),
        "wespeaker_v2.mlmodelc/c.bin": Data((0..<65_536).map { UInt8($0 % 239) }),
    ]

    private var catalog: [MacModelHosting.File] {
        blobs.keys.sorted().map { path in
            MacModelHosting.File(repo: "FluidInference/speaker-diarization-coreml", revision: String(repeating: "f", count: 40),
                                 path: path, size: Int64(blobs[path]!.count), runtime: true, sha256: Self.sha(blobs[path]!))
        }
    }

    private func blob(_ request: URLRequest) -> Data {
        let path = request.url!.path
        return blobs.first { path.hasSuffix("/" + $0.key) }!.value
    }

    @Test("A mirror throttled to 16 KB that then hangs: two tries on the first file, the rest of the set starts on Hugging Face")
    func throttledMirrorAcrossSet() async throws {
        let partials = folder("partials"), target = folder("model")
        defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
        let server = StubServer { request, _ in
            if request.url?.host() == "models.mydaisy.io" {
                return StubServer.Reply(status: 200, headers: ["ETag": "\"m\""], chunks: [blob(request).prefix(16_384)],
                                        then: URLError(.timedOut))
            }
            return StubServer.Reply(status: 200, headers: ["ETag": "\"h\""], chunks: [blob(request)])
        }
        let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        try await MacModelHosting.prefetch(.diarizer, into: target, resumable: resumable, catalog: catalog)
        for (path, data) in blobs { #expect(try Data(contentsOf: target.appendingPathComponent(path)) == data) }
        let hosts = server.all.map { $0.url?.host() ?? "" }
        #expect(hosts.filter { $0 == "models.mydaisy.io" }.count == 2)
        #expect(Array(hosts.suffix(2)) == ["huggingface.co", "huggingface.co"])
        #expect(ResumableFetch.requestTimeout == 20)
        #expect(server.all.allSatisfy { $0.timeoutInterval == 20 })
    }

    @Test("Slow but steady (each cut after more than a megabyte) keeps going on the same host")
    func slowButSteady() async throws {
        let big = Data((0..<3_300_000).map { UInt8($0 % 253) })
        let file = MacModelHosting.File(repo: "FluidInference/silero-vad-coreml", revision: String(repeating: "a", count: 40),
                                        path: "big.bin", size: Int64(big.count), runtime: true, sha256: Self.sha(big))
        let url = try MacModelHosting.url(for: file, source: .mirror)
        let dir = folder("steady")
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = StubServer { request, _ in
            let from = request.value(forHTTPHeaderField: "Range")
                .flatMap { Int($0.dropFirst(6).dropLast()) } ?? 0
            let chunk = big[from..<min(big.count, from + 1_100_000)]
            let done = from + chunk.count == big.count
            return StubServer.Reply(status: from == 0 ? 200 : 206,
                                    headers: ["ETag": "\"s\"", "Content-Range": "bytes \(from)-\(big.count - 1)/\(big.count)"],
                                    chunks: [Data(chunk)], then: done ? nil : URLError(.networkConnectionLost))
        }
        let fetch = ResumableFetch(directory: dir, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        let result = try await fetch.fetch(file, from: url) { _ in }
        #expect(try Data(contentsOf: result) == big)
        #expect(server.all.count == 3)
        #expect(server.all.allSatisfy { $0.url?.host() == "models.mydaisy.io" })
    }

    @Test("-1009 with the path up (a filter blocking one host): Hugging Face")
    func offlineCodeWithPathUpFailsOver() async throws {
        let data = Data((0..<100).map { UInt8($0) })
        let file = MacModelHosting.File(repo: "FluidInference/silero-vad-coreml", revision: String(repeating: "b", count: 40),
                                        path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/coremldata.bin",
                                        size: 100, runtime: true, sha256: Self.sha(data))
        let partials = folder("partials"), target = folder("model")
        defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
        let server = StubServer { request, _ in
            request.url?.host() == "models.mydaisy.io"
                ? StubServer.Reply(status: 200, chunks: [], before: URLError(.notConnectedToInternet))
                : StubServer.Reply(status: 200, headers: ["ETag": "\"h\""], chunks: [data])
        }
        let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
        #expect(server.all.last?.url?.host() == "huggingface.co")
    }

    @Test("Host health: a stalled host goes last for ten minutes; with both stalled, the last to progress goes first")
    func hostHealthOrder() {
        let clock = Clock()
        let health = HostHealth(now: { clock.now })
        let hosts = ["models.mydaisy.io", "huggingface.co"]
        #expect(health.order(hosts) == hosts)
        health.markStalled("models.mydaisy.io")
        #expect(health.order(hosts) == ["huggingface.co", "models.mydaisy.io"])
        clock.now += 11 * 60
        #expect(health.order(hosts) == hosts)
        health.markStalled("models.mydaisy.io")
        health.markProgress("huggingface.co")
        clock.now += 1
        health.markStalled("huggingface.co")
        #expect(health.order(hosts) == ["huggingface.co", "models.mydaisy.io"])
    }

    @Test("Both hosts unreachable with the path up: retried at 5 s, 15 s, 60 s, then a minute apart, and it stops")
    @MainActor
    func backoffStops() async throws {
        #expect(ModelServerRetry.delays() == [5, 15] + Array(repeating: 60, count: 9))
        let waited = Waits()
        let clock = Clock()
        let retry = ModelServerRetry(sleep: { waited.add($0); clock.now += $0 }, now: { clock.now }, observe: false)
        let tries = Counter()
        retry.schedule("test") { tries.add(); return false }
        // A failure inside the chain asks again: no second chain.
        retry.schedule("test") { tries.add(); return false }
        for _ in 0..<200 where retry.isRunning { await Task.yield() }
        #expect(!retry.isRunning)
        #expect(waited.all == ModelServerRetry.delays())
        #expect(tries.value == ModelServerRetry.delays().count)
        // Still pending: a path change or an activation tries once more.
        #expect(retry.isPending("test"))
        retry.tryAllOnce()
        for _ in 0..<50 where retry.isRunning { await Task.yield() }
        #expect(tries.value == ModelServerRetry.delays().count + 1)
        retry.cancel("test")
    }

    @Test("A folder whose tokenizer has no config isn't usable locally, isn't complete, and is fetched before WhisperKit")
    func incompleteTokenizerFolder() async throws {
        let root = folder("tok")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = root.appendingPathComponent("openai_whisper-test")
        for bundle in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            for name in ["coremldata.bin", "model.mil", "weights/weight.bin"] {
                let url = model.appendingPathComponent("\(bundle).mlmodelc/\(name)")
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("x".utf8).write(to: url)
            }
        }
        #expect(ModelPreparationPolicy.isCompleteWhisperFolder(model))
        let tokenizer = Data("{\"model\":{}}".utf8), config = Data("{\"c\":1}".utf8)
        try tokenizer.write(to: model.appendingPathComponent("tokenizer.json"))
        #expect(!ModelPreparationPolicy.isCompleteWhisperFolder(model))
        #expect(await !MacModelHosting.readsLocally(model))
        let catalog = [
            MacModelHosting.File(repo: MacModelHosting.tokenizerRepo, revision: String(repeating: "b", count: 40),
                                 path: "tokenizer.json", size: Int64(tokenizer.count), runtime: true, sha256: Self.sha(tokenizer)),
            MacModelHosting.File(repo: MacModelHosting.tokenizerRepo, revision: String(repeating: "b", count: 40),
                                 path: "tokenizer_config.json", size: Int64(config.count), runtime: true, sha256: Self.sha(config)),
        ]
        let asked = Counter()
        let fetch: MacModelHosting.Fetch = { url, _ in
            asked.add()
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try config.write(to: temp)
            return (temp, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let background = try await MacModelHosting.ensureWhisperTokenizer(modelFolder: model, tokenizerBase: nil,
                                                                          fetch: fetch, catalog: catalog)
        #expect(background == nil)              // fetched now, not in the background
        #expect(asked.value == 1)
        #expect(ModelPreparationPolicy.isCompleteWhisperFolder(model))
    }

    @Test("A waiter that leaves neither cancels nor orphans the fetch")
    func waiterLeaving() async throws {
        let dir = folder("waiter")
        let gate = AsyncGate()
        let runs = Counter()
        let owner = Task { try await MacModelHosting.coalesced(.diarizer, into: dir) { runs.add(); await gate.wait() } }
        try await Task.sleep(for: .milliseconds(30))
        let waiter = Task { await MacModelHosting.waitForFetchInFlight(.diarizer, into: dir) }
        try await Task.sleep(for: .milliseconds(30))
        waiter.cancel()
        #expect(await waiter.value == false)
        // Still the one fetch: a new ask joins it.
        let joiner = Task { try await MacModelHosting.coalesced(.diarizer, into: dir) { runs.add() } }
        try await Task.sleep(for: .milliseconds(30))
        await gate.open()
        try await owner.value
        try await joiner.value
        #expect(runs.value == 1)
    }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = Date(timeIntervalSince1970: 1_000_000)
    var now: Date {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

private final class Waits: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [TimeInterval] = []
    func add(_ value: TimeInterval) { lock.withLock { list.append(value) } }
    var all: [TimeInterval] { lock.withLock { list } }
}

@Suite("Model hosting — the server retry ends when it should")
@MainActor
struct ModelServerRetryEndsTests {
    @Test("Ten minutes of wall time at most, the tries' own time included (hung hosts)")
    func wallTimeBound() async {
        let clock = Clock()
        let tries = Counter()
        let retry = ModelServerRetry(sleep: { clock.now += $0 }, now: { clock.now }, observe: false)
        retry.schedule("hung") {
            tries.add()
            clock.now += 120          // two hosts × two 20 s timeouts, and more
            return false
        }
        for _ in 0..<200 where retry.isRunning { await Task.yield() }
        #expect(!retry.isRunning)
        #expect(tries.value == 4)     // at 5 s, 140 s, 320 s, 500 s; the next would pass 600 s
    }

    @Test("A model no longer wanted, or ready already: the action does nothing and ends")
    func actionChecksWanted() async {
        let loads = Counter()
        let unwanted = ModelServerRetry.action(wanted: { false }, ready: { false }, load: { loads.add() })
        #expect(await unwanted())
        let ready = ModelServerRetry.action(wanted: { true }, ready: { true }, load: { loads.add() })
        #expect(await ready())
        #expect(loads.value == 0)
        let wanted = ModelServerRetry.action(wanted: { true }, ready: { false }, load: { loads.add() })
        #expect(await !wanted())
        #expect(loads.value == 1)
    }

    @Test("Cancel ends a waiting chain at once")
    func cancelEndsChain() async {
        let retry = ModelServerRetry(sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, observe: false)
        retry.schedule("x") { true }
        #expect(retry.isRunning("x"))
        retry.cancel("x")
        #expect(!retry.isRunning("x"))
        #expect(!retry.isPending("x"))
        retry.tryAllOnce()
        #expect(!retry.isRunning("x"))
    }

    @Test("Stop in Whisper or Faster, and removing Faster, end their scheduled retry")
    func stopAndRemovalEndRetry() async {
        let shared = ModelServerRetry.shared
        shared.schedule(WhisperEngine.retryID) { true }
        WhisperEngine.shared.cancelDownload()
        #expect(!shared.isPending(WhisperEngine.retryID) && !shared.isRunning(WhisperEngine.retryID))
        shared.schedule(ParakeetEngine.retryID) { true }
        ParakeetEngine.shared.cancelDownload()
        #expect(!shared.isPending(ParakeetEngine.retryID) && !shared.isRunning(ParakeetEngine.retryID))
        shared.schedule(ParakeetEngine.retryID) { true }
        _ = await ParakeetEngine.removeCachedModel(dirs: [])
        #expect(!shared.isPending(ParakeetEngine.retryID) && !shared.isRunning(ParakeetEngine.retryID))
    }

    @Test("The models step follows the engines: ready when they are, however they got there")
    func enginesReadyRule() {
        #expect(ModelPreparation.enginesReady(dictationEngine: .whisper, usesNemotronLive: false, runsWhisper: true,
                                              whisperReady: true, parakeetReady: false, nemotronReady: false))
        #expect(!ModelPreparation.enginesReady(dictationEngine: .whisper, usesNemotronLive: false, runsWhisper: true,
                                               whisperReady: false, parakeetReady: false, nemotronReady: false))
        #expect(ModelPreparation.enginesReady(dictationEngine: .parakeet, usesNemotronLive: false, runsWhisper: false,
                                              whisperReady: false, parakeetReady: true, nemotronReady: false))
        #expect(!ModelPreparation.enginesReady(dictationEngine: .parakeet, usesNemotronLive: false, runsWhisper: true,
                                               whisperReady: true, parakeetReady: false, nemotronReady: false))
    }
}

@Suite("Model hosting — socket errors and file order")
struct SocketErrorAndOrderTests {
    private static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    @Test("A POSIX socket error on both hosts with the path up ends as «servers unreachable», which is retried")
    func posixErrorsCount() async throws {
        let data = Data((0..<100).map { UInt8($0) })
        let file = MacModelHosting.File(repo: "FluidInference/silero-vad-coreml", revision: String(repeating: "c", count: 40),
                                        path: "silero-vad-unified-256ms-v6.2.1.mlmodelc/coremldata.bin",
                                        size: 100, runtime: true, sha256: Self.sha(data))
        let partials = FileManager.default.temporaryDirectory.appendingPathComponent("posix-\(UUID().uuidString)")
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("posix-model-\(UUID().uuidString)")
        defer { for f in [partials, target] { try? FileManager.default.removeItem(at: f) } }
        let server = StubServer { _, _ in
            StubServer.Reply(status: 200, chunks: [], before: NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNRESET)))
        }
        let resumable = ResumableFetch(directory: partials, transport: server.transport, networkIsUp: { true }, health: HostHealth())
        do {
            try await MacModelHosting.prefetch(.sileroVAD, into: target, resumable: resumable, catalog: [file])
            Issue.record("expected a failure")
        } catch {
            #expect(error as? MacModelHosting.Failure == .serversUnreachable)
        }
        #expect(server.all.count == 4)
    }

    @Test("The tokenizer's config comes before tokenizer.json, so a stop between them leaves no half folder to pick")
    func tokenizerLast() async throws {
        let tokenizer = Data("{\"t\":1}".utf8), config = Data("{\"c\":1}".utf8)
        let catalog = [
            MacModelHosting.File(repo: MacModelHosting.tokenizerRepo, revision: String(repeating: "b", count: 40),
                                 path: "tokenizer.json", size: Int64(tokenizer.count), runtime: true, sha256: Self.sha(tokenizer)),
            MacModelHosting.File(repo: MacModelHosting.tokenizerRepo, revision: String(repeating: "b", count: 40),
                                 path: "tokenizer_config.json", size: Int64(config.count), runtime: true, sha256: Self.sha(config)),
        ]
        let model = FileManager.default.temporaryDirectory.appendingPathComponent("order-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: model) }
        let order = Waits()
        let fetch: MacModelHosting.Fetch = { url, _ in
            let isTokenizer = url.lastPathComponent == "tokenizer.json"
            order.add(isTokenizer ? 1 : 0)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try (isTokenizer ? tokenizer : config).write(to: temp)
            return (temp, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        try await MacModelHosting.ensureWhisperTokenizer(modelFolder: model, tokenizerBase: nil, fetch: fetch, catalog: catalog)
        #expect(order.all == [0, 1])
    }
}
