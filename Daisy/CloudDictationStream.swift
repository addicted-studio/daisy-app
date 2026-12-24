// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudDictationStream.swift
//  Daisy
//
//  One dictation, streamed to the speech service while the key is held
//  (Egor, 19.12.2026; daisy-api, src/dictation.ts). Foundation only, on
//  purpose: the same file is driven by the command-line check
//  (`--daisy-cloud-dictation-bench`) and by tests with a socket of their
//  own.
//
//  The shape of a take:
//   • It exists from the key press. The microphone's samples go into it
//     at once and wait in order; the key for the stream and the
//     connection are made beside that (about 0.8 s, measured 19.12), and
//     what waited is sent in one go when the connection is up — the first
//     words are never lost to the connect. The service reads faster than
//     speech, so a hold of a second or more is caught up by its release.
//   • At the release the take is told to finish: the end of audio is sent
//     and the final text is waited for, for a set time. A text that came
//     is the dictation's. Anything else — no key, no network, a dropped
//     stream, the wait running out — is a failure with a reason, and the
//     same captured audio goes to the model on this Mac. A take settles
//     once: a text that arrives after the wait ran out is never used, so
//     nothing is pasted twice.
//

import Foundation

/// A temporary key for one stream, as the server gave it.
nonisolated struct CloudDictationKey: Equatable, Sendable {
    var id: String
    var value: String
    var expiresAt: Date
    var maxSessionSeconds: Int
    var url: URL
    var model: String
}

/// The stream's wire, so a test can stand in for it.
nonisolated protocol CloudDictationSocket: Sendable {
    func send(text: String) async throws
    func send(audio: Data) async throws
    /// The next text frame.
    func receive() async throws -> String
    func close()
}

/// The service's WebSocket. The key goes in the protocol list, as the
/// service's own browser client sends it.
nonisolated final class URLSessionDictationSocket: CloudDictationSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(key: CloudDictationKey, session: URLSession = .shared) {
        task = session.webSocketTask(with: key.url, protocols: ["soniox-api-key", key.value])
        task.resume()
    }

    func send(text: String) async throws { try await task.send(.string(text)) }
    func send(audio: Data) async throws { try await task.send(.data(audio)) }

    func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text): return text
        case .data(let data): return String(decoding: data, as: UTF8.self)
        @unknown default: return ""
        }
    }

    func close() { task.cancel(with: .normalClosure, reason: nil) }
}

/// The service's answers, read into one text. Final words are kept as
/// they come; the stream's last message says it is finished.
nonisolated struct CloudDictationTranscript: Sendable {
    enum Step: Equatable, Sendable {
        case more
        case finished(String)
        case error(String)
    }

    private var final = ""
    private var pending = ""

    mutating func take(_ frame: String) -> Step {
        guard let data = frame.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .more }
        if let code = json["error_code"] { return .error("\(code)") }
        var tail = ""
        for token in json["tokens"] as? [[String: Any]] ?? [] {
            guard let text = token["text"] as? String, !Self.isMarker(text) else { continue }
            if token["is_final"] as? Bool == true { final += text } else { tail += text }
        }
        pending = tail
        if json["finished"] as? Bool == true { return .finished(Self.tidy(final + pending)) }
        return .more
    }

    /// `<end>`, `<fin>`: the service's own marks, not words.
    static func isMarker(_ text: String) -> Bool {
        text.hasPrefix("<") && text.hasSuffix(">") && text.count > 2 && !text.contains(" ")
    }

    static func tidy(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

actor CloudDictationTake {
    enum Outcome: Equatable, Sendable {
        case text(String)
        case failed(Reason)
    }

    enum Reason: String, Sendable {
        /// The server gave no key: no network, a limit, consent withdrawn.
        case noKey
        /// The connection didn't open, or dropped.
        case connection
        /// The service answered with an error.
        case service
        /// The final text didn't come in time after the release.
        case timeout
        /// Thrown away: the dictation was cancelled.
        case cancelled
    }

    struct Config: Equatable, Sendable {
        var languageHints: [String] = []
        /// Words the stream is told to expect, as context. Paid for with
        /// every dictation: `CloudDictation.streamTerms`.
        var terms: [String] = []
    }

    /// What the stream cost: the key it used (to report), and how long
    /// the connection was open — the service bills the stream's length.
    struct Usage: Equatable, Sendable {
        var keyID: String
        var seconds: Double
    }

    private enum Input: Sendable {
        case audio(Data)
        case end
    }

    private let config: Config
    private let keySource: @Sendable () async throws -> CloudDictationKey
    private let connect: @Sendable (CloudDictationKey) -> CloudDictationSocket
    private let sleep: @Sendable (Double) async -> Void
    private let now: @Sendable () -> Date
    private let onFailure: (@Sendable (Reason) -> Void)?

    private let inputs: AsyncStream<Input>
    private nonisolated let feed: AsyncStream<Input>.Continuation

    private var pump: Task<Void, Never>?
    private var receiver: Task<Void, Never>?
    private var socket: CloudDictationSocket?
    private var key: CloudDictationKey?
    private var openedAt: Date?
    private var closedAt: Date?
    private var outcome: Outcome?
    private var waiters: [CheckedContinuation<Outcome, Never>] = []

    init(config: Config,
         key: @escaping @Sendable () async throws -> CloudDictationKey,
         connect: @escaping @Sendable (CloudDictationKey) -> CloudDictationSocket = { URLSessionDictationSocket(key: $0) },
         sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
         now: @escaping @Sendable () -> Date = { Date() },
         onFailure: (@Sendable (Reason) -> Void)? = nil) {
        self.config = config
        keySource = key
        self.connect = connect
        self.sleep = sleep
        self.now = now
        self.onFailure = onFailure
        (inputs, feed) = AsyncStream<Input>.makeStream(bufferingPolicy: .unbounded)
    }

    /// Microphone samples, 16 kHz mono. Kept in order from the first one,
    /// whether or not the connection is up yet.
    nonisolated func append(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        feed.yield(.audio(Self.pcm16(samples)))
    }

    /// Gets the key and opens the stream. Called once, at the key press.
    func start() {
        guard pump == nil, outcome == nil else { return }
        pump = Task { await self.run() }
    }

    /// The key came up: the end of audio is sent, and the final text is
    /// waited for at most `seconds`. Always answers, and always the same
    /// from then on.
    func finish(within seconds: Double) async -> Outcome {
        if let outcome { return outcome }
        feed.yield(.end)
        let timer = Task { [sleep] in
            await sleep(seconds)
            guard !Task.isCancelled else { return }
            self.settle(.failed(.timeout))
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { waiters.append($0) }
    }

    /// The dictation was thrown away.
    func cancel() { settle(.failed(.cancelled)) }

    /// Nil when no key was ever given: nothing to report.
    var usage: Usage? {
        guard let key else { return nil }
        let seconds = openedAt.map { max(0, (closedAt ?? now()).timeIntervalSince($0)) } ?? 0
        return Usage(keyID: key.id, seconds: seconds)
    }

    private func run() async {
        let key: CloudDictationKey
        do {
            key = try await keySource()
        } catch {
            settle(.failed(.noKey))
            return
        }
        self.key = key
        // Cancelled while the key was on its way: it is reported unused.
        guard outcome == nil else { return }
        let socket = connect(key)
        self.socket = socket
        openedAt = now()
        receiver = Task { await self.receive(from: socket) }
        do {
            try await socket.send(text: Self.startMessage(model: key.model, config: config))
            for await input in inputs {
                switch input {
                case .audio(let data):
                    try await socket.send(audio: data)
                case .end:
                    // An empty text frame is the service's end of audio. The
                    // service's "finalize" message before it was tried on
                    // the 50 phrases (20.12): no faster, a little less exact.
                    try await socket.send(text: "")
                    return
                }
            }
        } catch {
            settle(.failed(.connection))
        }
    }

    private func receive(from socket: CloudDictationSocket) async {
        var transcript = CloudDictationTranscript()
        while outcome == nil {
            let frame: String
            do {
                frame = try await socket.receive()
            } catch {
                settle(.failed(.connection))
                return
            }
            switch transcript.take(frame) {
            case .more:
                continue
            case .finished(let text):
                settle(.text(text))
                return
            case .error:
                settle(.failed(.service))
                return
            }
        }
    }

    private func settle(_ result: Outcome) {
        guard outcome == nil else { return }
        outcome = result
        closedAt = now()
        feed.finish()
        socket?.close()
        receiver?.cancel()
        pump?.cancel()
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume(returning: result) }
        if case .failed(let reason) = result, reason != .cancelled { onFailure?(reason) }
    }

    // MARK: The wire

    static func pcm16(_ samples: [Float]) -> Data {
        var data = Data(count: samples.count * 2)
        data.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: Int16.self)
            for (index, sample) in samples.enumerated() {
                out[index] = Int16(max(-1, min(1, sample)) * 32_767).littleEndian
            }
        }
        return data
    }

    static func startMessage(model: String, config: Config) -> String {
        var message: [String: Any] = [
            "model": model,
            "audio_format": "pcm_s16le",
            "sample_rate": 16_000,
            "num_channels": 1,
        ]
        if !config.languageHints.isEmpty { message["language_hints"] = config.languageHints }
        if !config.terms.isEmpty { message["context"] = ["terms": config.terms] }
        let data = (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
