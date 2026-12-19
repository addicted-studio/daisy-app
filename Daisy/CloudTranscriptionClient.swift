// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudTranscriptionClient.swift
//  Daisy
//
//  The server's transcription routes and the file it returns (daisy-api,
//  docs/cloud-stt.md). Foundation only, on purpose: the same file is built
//  into a command-line check against a local server (daisy-api,
//  docs/cloud-stt.md, "Checked end to end").
//

import Foundation

nonisolated enum CloudTranscriptionKeys {
    static let debug = "daisy.debug.cloudTranscription"
    static let debugBaseURL = "daisy.debug.cloudTranscription.baseURL"
    static let availability = "daisy.cloudTranscription.availability"
    static let enabled = "daisy.cloudTranscription.enabled"
    static let consentVersion = "daisy.cloudTranscription.consentVersion"
    static let limitSeconds = "daisy.cloudTranscription.limitSeconds"
    static let remainingSeconds = "daisy.cloudTranscription.remainingSeconds"
    static let allowanceMonth = "daisy.cloudTranscription.allowanceMonth"
    static let offerDismissed = "daisy.cloudTranscription.offerDismissed"
}

/// What is left of the month's minutes, as the server last said.
nonisolated struct CloudAllowance: Equatable, Sendable {
    var limitSeconds: Int
    var remainingSeconds: Int
    var remainingMinutes: Int { remainingSeconds / 60 }
}

nonisolated enum CloudTranscriptionError: Error, Equatable {
    /// The server answered with a refusal: its status and `error` code.
    case refused(status: Int, code: String)
    /// No answer: no network, a timeout, a broken body.
    case unreachable
    case notSignedIn
    /// The storage refused an upload (a URL that ran out, a wrong size).
    case uploadFailed(status: Int)
    /// The job ended without a result.
    case failed(code: String)
    case timedOut
    /// Nothing to send, or longer than a job may be.
    case noAudio
    case tooLong
    case notEnoughMinutes
}

// MARK: - The routes

/// The server's transcription routes. Value type over a URLSession, so a
/// test gives it a stubbed one.
nonisolated struct CloudTranscriptionClient: Sendable {
    var base: URL
    var session: URLSession
    var token: @Sendable () async -> String?

    static let policyURL = URL(string: "https://mydaisy.io/privacy")!

    /// The server the build talks to: the account's, or the debug one.
    static func resolvedBase(defaults: UserDefaults = .standard, standard: URL) -> URL {
        guard defaults.bool(forKey: CloudTranscriptionKeys.debug),
              let text = defaults.string(forKey: CloudTranscriptionKeys.debugBaseURL),
              let url = URL(string: text), let scheme = url.scheme, scheme == "https" || scheme == "http",
              url.host != nil else { return standard }
        return url
    }

    struct Consent: Equatable, Sendable {
        var version: String
        var current: Bool
        var allowance: CloudAllowance?
    }

    struct Upload: Equatable, Sendable {
        var track: String
        var url: URL
        var headers: [String: String]
    }

    struct Job: Equatable, Sendable {
        var id: String
        var state: String
        var error: String?
        var uploads: [Upload]
        var allowance: CloudAllowance?
    }

    struct Track: Equatable, Sendable {
        var name: String
        var durationSec: Double
        var bytes: Int
    }

    func consent() async throws -> Consent {
        let json = try await call("audio-consent", method: "GET")
        guard let version = json["version"] as? String else { throw CloudTranscriptionError.unreachable }
        return Consent(version: version, current: json["current"] as? Bool ?? false, allowance: Self.allowance(json))
    }

    func giveConsent(version: String) async throws {
        _ = try await call("audio-consent", method: "PUT", body: ["version": version])
    }

    /// Withdrawn: the server deletes the record and every job of the account.
    func withdrawConsent() async throws {
        _ = try await call("audio-consent", method: "DELETE")
    }

    func create(consentVersion: String, tracks: [Track], language: String?) async throws -> Job {
        var body: [String: Any] = [
            "consentVersion": consentVersion,
            "tracks": tracks.map { ["name": $0.name, "durationSec": $0.durationSec, "bytes": $0.bytes, "contentType": "audio/mp4"] as [String: Any] },
        ]
        if let language { body["language"] = language }
        return try Self.job(try await call("transcriptions", method: "POST", body: body))
    }

    func start(id: String, biasTerms: [String]) async throws -> Job {
        try Self.job(try await call("transcriptions/\(id)/start", method: "POST", body: ["biasTerms": biasTerms]))
    }

    func status(id: String) async throws -> Job {
        try Self.job(try await call("transcriptions/\(id)", method: "GET"))
    }

    /// The result file, fetched from the short-lived link the server gives.
    func result(id: String) async throws -> Data {
        let json = try await call("transcriptions/\(id)/result", method: "GET")
        guard let text = json["url"] as? String, let url = URL(string: text) else { throw CloudTranscriptionError.unreachable }
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CloudTranscriptionError.unreachable }
            return data
        } catch let error as CloudTranscriptionError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Self.transport(error)
        }
    }

    func delete(id: String) async throws {
        _ = try await call("transcriptions/\(id)", method: "DELETE")
    }

    /// One file to the storage, by the URL signed for exactly it.
    func upload(_ file: URL, to upload: Upload) async throws {
        var request = URLRequest(url: upload.url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 600
        for (name, value) in upload.headers where name.lowercased() != "content-length" {
            request.setValue(value, forHTTPHeaderField: name)
        }
        do {
            let (_, response) = try await session.upload(for: request, fromFile: file)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw CloudTranscriptionError.uploadFailed(status: status) }
        } catch let error as CloudTranscriptionError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Self.transport(error)
        }
    }

    // MARK: Plumbing

    private static func transport(_ error: Error) -> Error {
        (error as? URLError)?.code == .cancelled ? CancellationError() : CloudTranscriptionError.unreachable
    }

    private static func allowance(_ json: [String: Any]) -> CloudAllowance? {
        guard let month = json["month"] as? [String: Any],
              let limit = (month["limitSeconds"] as? NSNumber)?.intValue,
              let left = (month["remainingSeconds"] as? NSNumber)?.intValue else { return nil }
        return CloudAllowance(limitSeconds: limit, remainingSeconds: left)
    }

    private static func job(_ json: [String: Any]) throws -> Job {
        guard let id = json["id"] as? String, let state = json["state"] as? String else { throw CloudTranscriptionError.unreachable }
        let uploads = (json["uploads"] as? [[String: Any]] ?? []).compactMap { item -> Upload? in
            guard let track = item["track"] as? String, let text = item["url"] as? String, let url = URL(string: text) else { return nil }
            return Upload(track: track, url: url, headers: item["headers"] as? [String: String] ?? [:])
        }
        return Job(id: id, state: state, error: json["error"] as? String, uploads: uploads, allowance: allowance(json))
    }

    /// Not private: the dictation routes (CloudDictation.swift) go through it too.
    func call(_ path: String, method: String, body: [String: Any]? = nil, timeout: TimeInterval = 30) async throws -> [String: Any] {
        guard let token = await token() else { throw CloudTranscriptionError.notSignedIn }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Self.transport(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            throw CloudTranscriptionError.refused(status: status, code: json["error"] as? String ?? "unknown")
        }
        return json
    }
}

// MARK: - The result file

nonisolated struct CloudTranscriptionResult: Decodable, Sendable {
    struct Segment: Decodable, Sendable {
        var start: Double
        var end: Double
        var text: String
    }
    struct Block: Decodable, Sendable {
        var startSample: Int
        var sampleCount: Int
        var segments: [Segment]
    }
    struct Track: Decodable, Sendable {
        var sampleCount: Int
        var blocks: [Block]
    }
    var sampleRate: Int?
    var tracks: [String: Track]

    /// A track's lines with times from the start of the track, in order.
    func lines(of track: String) -> [Segment] {
        let rate = Double(sampleRate ?? 16_000)
        return (tracks[track]?.blocks ?? []).flatMap { block in
            block.segments.map { Segment(start: Double(block.startSample) / rate + $0.start,
                                         end: Double(block.startSample) / rate + $0.end, text: $0.text) }
        }.sorted { $0.start < $1.start }
    }
}
