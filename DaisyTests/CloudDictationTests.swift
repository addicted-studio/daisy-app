// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudDictationTests.swift
//  DaisyTests
//
//  Cloud dictation (19.12.2026): the samples wait for the connection and
//  none is lost; a text that came in time is the dictation's; a wait that
//  ran out, a missing key or a dropped stream hands the dictation to this
//  Mac, once, and a late text changes nothing; withdrawn consent turns the
//  switch off. A socket of the tests' own; invented data only.
//

import Foundation
import Testing
@testable import Daisy

/// The stream's wire for the tests: remembers what was sent, answers what
/// the test tells it to.
nonisolated private final class FakeSocket: CloudDictationSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var sentTexts: [String] = []
    private var sentAudio: [Data] = []
    private var closedFlag = false
    private let frames: AsyncThrowingStream<String, Error>
    private let incoming: AsyncThrowingStream<String, Error>.Continuation
    var failsToSend = false

    init() { (frames, incoming) = AsyncThrowingStream<String, Error>.makeStream() }

    var texts: [String] { lock.withLock { sentTexts } }
    var audio: Data { lock.withLock { sentAudio.reduce(Data(), +) } }
    var audioFrames: Int { lock.withLock { sentAudio.count } }
    var isClosed: Bool { lock.withLock { closedFlag } }

    func answer(_ frame: String) { incoming.yield(frame) }
    func drop() { incoming.finish(throwing: URLError(.networkConnectionLost)) }

    func send(text: String) async throws {
        if failsToSend { throw URLError(.notConnectedToInternet) }
        lock.withLock { sentTexts.append(text) }
    }
    func send(audio: Data) async throws {
        if failsToSend { throw URLError(.notConnectedToInternet) }
        lock.withLock { sentAudio.append(audio) }
    }
    func receive() async throws -> String {
        for try await frame in frames { return frame }
        throw URLError(.networkConnectionLost)
    }
    func close() { lock.withLock { closedFlag = true }; incoming.finish(throwing: URLError(.cancelled)) }
}

/// A gate a test opens by hand: the key that is still on its way, the
/// wait that hasn't run out yet.
private actor Gate {
    private var open = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func pass() async {
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func release() {
        open = true
        for waiter in waiting { waiter.resume() }
        waiting = []
    }
}

nonisolated private final class Failures: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [CloudDictationTake.Reason] = []
    func add(_ reason: CloudDictationTake.Reason) { lock.withLock { list.append(reason) } }
    var all: [CloudDictationTake.Reason] { lock.withLock { list } }
}

nonisolated private let key = CloudDictationKey(id: "0b6f1c2e-5a4d-4e8f-9b1a-2c3d4e5f6a7b", value: "temp-key", expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
                                    maxSessionSeconds: 180, url: URL(string: "wss://stream.test/ws")!, model: "rt-model")

nonisolated private func until(_ what: @escaping @Sendable () -> Bool) async {
    for _ in 0..<400 where !what() { try? await Task.sleep(for: .milliseconds(5)) }
}

@Suite("Cloud dictation stream")
struct CloudDictationStreamTests {
    @Test func theServicesAnswersBecomeOneText() {
        var transcript = CloudDictationTranscript()
        #expect(transcript.take(#"{"tokens":[{"text":"Про","is_final":false}]}"#) == .more)
        #expect(transcript.take(#"{"tokens":[{"text":"Проверь","is_final":true},{"text":" пись","is_final":false}]}"#) == .more)
        #expect(transcript.take(#"{"tokens":[{"text":" письмо","is_final":true},{"text":"<end>","is_final":true},{"text":" в  Pidgo.","is_final":true}]}"#) == .more)
        #expect(transcript.take("not json") == .more)
        #expect(transcript.take(#"{"tokens":[],"finished":true}"#) == .finished("Проверь письмо в Pidgo."))
        var failing = CloudDictationTranscript()
        #expect(failing.take(#"{"error_code":401,"error_message":"Invalid key temp-key"}"#) == .error("401"))
    }

    @Test func theStartMessageCarriesTheVocabularyAndTheSamplesAreSixteenBit() throws {
        let message = CloudDictationTake.startMessage(model: "rt-model", config: .init(languageHints: ["ru"], terms: ["Pidgo", "ОГРНИП"]))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any])
        #expect(json["model"] as? String == "rt-model")
        #expect(json["audio_format"] as? String == "pcm_s16le")
        #expect(json["sample_rate"] as? Int == 16_000)
        #expect(json["language_hints"] as? [String] == ["ru"])
        #expect((json["context"] as? [String: Any])?["terms"] as? [String] == ["Pidgo", "ОГРНИП"])
        let bare = try #require(try JSONSerialization.jsonObject(with: Data(CloudDictationTake.startMessage(model: "m", config: .init()).utf8)) as? [String: Any])
        #expect(bare["context"] == nil && bare["language_hints"] == nil)
        #expect(Array(CloudDictationTake.pcm16([0, 1, -1, 2, 0.5])) == [0, 0, 0xFF, 0x7F, 0x01, 0x80, 0xFF, 0x7F, 0xFF, 0x3F])
    }

    @Test func whatWasSaidBeforeTheConnectionIsSentInOrderAndNothingIsLost() async {
        let socket = FakeSocket()
        let keyGate = Gate()
        let take = CloudDictationTake(config: .init(terms: ["Pidgo"]), key: { await keyGate.pass(); return key }, connect: { _ in socket })
        await take.start()
        // The person is already speaking; the key is still on its way.
        take.append([0.1, 0.2])
        take.append([0.3])
        #expect(socket.texts.isEmpty && socket.audioFrames == 0)
        await keyGate.release()
        await until { socket.audioFrames == 2 }
        take.append([0.4])
        async let outcome = take.finish(within: 5)
        await until { socket.texts.count == 2 }
        // The start message first, every sample in order, then the end of audio.
        #expect(socket.texts.first?.contains("rt-model") == true)
        #expect(socket.texts.last == "")
        #expect(socket.audio == CloudDictationTake.pcm16([0.1, 0.2, 0.3, 0.4]))
        socket.answer(#"{"tokens":[{"text":"Проверь письмо","is_final":true}]}"#)
        socket.answer(#"{"tokens":[],"finished":true}"#)
        #expect(await outcome == .text("Проверь письмо"))
        #expect(socket.isClosed)
        #expect(await take.usage?.keyID == key.id)
    }

    @Test func aWaitThatRanOutHandsTheDictationToThisMacOnceAndALateTextChangesNothing() async {
        let socket = FakeSocket()
        let wait = Gate()
        let failures = Failures()
        let take = CloudDictationTake(config: .init(), key: { key }, connect: { _ in socket },
                                      sleep: { _ in await wait.pass() }, onFailure: { failures.add($0) })
        await take.start()
        take.append([0.1])
        async let first = take.finish(within: 1.5)
        await until { socket.texts.last == "" }
        await wait.release()
        #expect(await first == .failed(.timeout))
        #expect(socket.isClosed)
        // The text arrives after all: the take already answered.
        socket.answer(#"{"tokens":[{"text":"Поздно","is_final":true}],"finished":true}"#)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(await take.finish(within: 1.5) == .failed(.timeout))
        #expect(failures.all == [.timeout])
    }

    @Test func aTextThatCameInTimeStaysTheAnswer() async {
        let socket = FakeSocket()
        let take = CloudDictationTake(config: .init(), key: { key }, connect: { _ in socket }, sleep: { _ in try? await Task.sleep(for: .seconds(30)) })
        await take.start()
        async let first = take.finish(within: 1.5)
        await until { socket.texts.last == "" }
        socket.answer(#"{"tokens":[{"text":"Готово","is_final":true}],"finished":true}"#)
        #expect(await first == .text("Готово"))
        await take.cancel()
        #expect(await take.finish(within: 1.5) == .text("Готово"))
    }

    @Test func withoutAKeyOrAConnectionTheReasonIsKnownWhileTheKeyIsStillHeld() async {
        let failures = Failures()
        struct NoNetwork: Error {}
        let noKey = CloudDictationTake(config: .init(), key: { throw NoNetwork() }, connect: { _ in FakeSocket() }, onFailure: { failures.add($0) })
        await noKey.start()
        noKey.append([0.1])
        await until { failures.all == [.noKey] }
        #expect(await noKey.finish(within: 1.5) == .failed(.noKey))
        #expect(await noKey.usage == nil)

        let dead = FakeSocket()
        dead.failsToSend = true
        let unreachable = CloudDictationTake(config: .init(), key: { key }, connect: { _ in dead }, onFailure: { failures.add($0) })
        await unreachable.start()
        await until { failures.all.count == 2 }
        #expect(await unreachable.finish(within: 1.5) == .failed(.connection))

        let dropped = FakeSocket()
        let midway = CloudDictationTake(config: .init(), key: { key }, connect: { _ in dropped }, onFailure: { failures.add($0) })
        await midway.start()
        midway.append([0.1])
        await until { dropped.audioFrames == 1 }
        dropped.drop()
        await until { failures.all.count == 3 }
        #expect(await midway.finish(within: 1.5) == .failed(.connection))

        let refused = FakeSocket()
        let service = CloudDictationTake(config: .init(), key: { key }, connect: { _ in refused }, onFailure: { failures.add($0) })
        await service.start()
        refused.answer(#"{"error_code":401,"error_message":"Invalid or expired temporary API key"}"#)
        await until { failures.all.count == 4 }
        #expect(await service.finish(within: 1.5) == .failed(.service))
        #expect(failures.all == [.noKey, .connection, .connection, .service])
    }

    @Test func aDiscardedDictationClosesTheStreamAndStillReportsItsKey() async {
        let socket = FakeSocket()
        let failures = Failures()
        let take = CloudDictationTake(config: .init(), key: { key }, connect: { _ in socket }, onFailure: { failures.add($0) })
        await take.start()
        take.append([0.1])
        await until { socket.audioFrames == 1 }
        await take.cancel()
        #expect(socket.isClosed)
        #expect(await take.finish(within: 1.5) == .failed(.cancelled))
        #expect(await take.usage?.keyID == key.id)
        // Thrown away is not a failure to act on: no model is loaded for it.
        #expect(failures.all.isEmpty)
        // Cancelled before the key came: the key is still reported, unused.
        let gate = Gate()
        let early = CloudDictationTake(config: .init(), key: { await gate.pass(); return key }, connect: { _ in Issue.record("no stream after a cancel"); return socket })
        await early.start()
        await early.cancel()
        await gate.release()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(await early.usage == .init(keyID: key.id, seconds: 0))
    }
}

@Suite("Cloud dictation switch")
@MainActor
struct CloudDictationSwitchTests {
    @Test func aDictationGoesToTheCloudOnlyWhenEverythingHolds() {
        #expect(CloudDictation.takesDictation(available: true, enabled: true, agreed: true, signedIn: true, subscribed: true, online: true))
        for index in 0..<6 {
            var flags = [true, true, true, true, true, true]
            flags[index] = false
            #expect(!CloudDictation.takesDictation(available: flags[0], enabled: flags[1], agreed: flags[2], signedIn: flags[3],
                                                   subscribed: flags[4], online: flags[5]))
        }
    }

    @Test func aMacShortOfMemoryLeavesItsModelOutAndKeepsItForAWhileAfterAFallback() {
        #expect(CloudDictation.leavesLocalModelOut(takes: true, physicalMemory: 8 << 30))
        #expect(!CloudDictation.leavesLocalModelOut(takes: true, physicalMemory: 16 << 30))
        #expect(!CloudDictation.leavesLocalModelOut(takes: false, physicalMemory: 8 << 30))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(CloudDictation.releasesLocalModel(leavesOut: true, lastFallbackAt: nil, now: now))
        #expect(!CloudDictation.releasesLocalModel(leavesOut: true, lastFallbackAt: now.addingTimeInterval(-60), now: now))
        #expect(CloudDictation.releasesLocalModel(leavesOut: true, lastFallbackAt: now.addingTimeInterval(-601), now: now))
        #expect(!CloudDictation.releasesLocalModel(leavesOut: false, lastFallbackAt: nil, now: now))
        // Launch and wake don't load Parakeet then; Whisper is not touched.
        #expect(DictationModelGate.launchPreload(engine: .parakeet, hasCompleteParakeet: true, skip: false, held: [], cloudDictates: true) == [.whisper])
        #expect(DictationModelGate.launchPreload(engine: .parakeet, hasCompleteParakeet: true, skip: false, held: []) == [.parakeet, .whisper])
    }

    @Test func theStreamIsToldThePersonsWordsAndTheNamesTheyDictate() {
        let dictated = ["Залей это на GitHub и в Google Docs", "Открой github", "ОГРНИП нужен завтра", "просто слова"]
        let terms = CloudDictation.terms(vocabulary: ["Karto", " figma ", "", "Очень-длинное-" + String(repeating: "слово", count: 20)],
                                         trained: ["ОКВЭД", "Karto", "ОГРНИП", "Google Docs"], dictated: dictated)
        // The person's words first, then «хиро», or the service writes Jira for it (Egor, 23.12).
        #expect(Array(terms.prefix(3)) == ["Karto", "figma", "хиро"])
        // Then what they have dictated, the most used first; a pair of words counts.
        #expect(terms.contains("GitHub") && terms.contains("ОГРНИП") && terms.contains("Google Docs"))
        #expect(terms.firstIndex(of: "GitHub")! < terms.firstIndex(of: "ОГРНИП")!)
        // Never dictated: left to the rules and Bloom.
        #expect(!terms.contains("ОКВЭД") && !terms.contains("Jira"))
        #expect(terms.filter { $0.lowercased() == "figma" }.count == 1)
        #expect(terms.allSatisfy { $0.count <= 64 })
        #expect(CloudDictation.trainedTerms.contains("ОГРНИП") && CloudDictation.trainedTerms.count > 300)
    }

    @Test func theListStaysShortWhateverThePersonDictated() {
        // No history: the vocabulary and the plain words only.
        #expect(CloudDictation.terms(vocabulary: ["Karto"]) == ["Karto", "хиро"])
        // Everything the app knows, dictated: forty terms and 320 characters at most.
        let all = CloudDictation.trainedTerms
        let terms = CloudDictation.terms(vocabulary: ["Karto"], dictated: [all.joined(separator: " ")])
        #expect(terms.count <= 40 && terms.count > 20)
        #expect(terms.reduce(0) { $0 + $1.count } <= 320)
        #expect(CloudDictation.terms(vocabulary: ["Karto"], dictated: [all.joined(separator: " ")], limit: 3).count == 3)
        // A long vocabulary is cut too.
        let many = (0..<200).map { "Слово\($0)" }
        #expect(CloudDictation.terms(vocabulary: many).count <= 40)
    }
}

extension CloudStubSuites {
@Suite("Cloud dictation routes", .serialized)
@MainActor
struct CloudDictationRouteTests {
    private func client() -> CloudTranscriptionClient {
        CloudTranscriptionClient(base: URL(string: "https://cloud.test/v1")!, session: CloudServerStub.session(), token: { "session-token" })
    }

    private func store() -> CloudDictation {
        let name = "cloud-dictation-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return CloudDictation(defaults: defaults, physicalMemory: 8 << 30)
    }

    @Test func aKeyIsAskedForWithWhatTheLastOneWasUsedFor() async throws {
        CloudServerStub.reset(["POST /v1/dictation-keys": (200, #"{"key":{"id":"0b6f1c2e-5a4d-4e8f-9b1a-2c3d4e5f6a7b","value":"temp-key","expiresAt":"2026-12-19T12:10:00.000Z","maxSessionSeconds":180},"stream":{"url":"wss://stream.test/ws","model":"rt-model"}}"#)])
        let key = try #require(try await client().dictationKey(used: [.init(keyID: "7c1d2e3f-4a5b-4c6d-8e9f-0a1b2c3d4e5f", seconds: 7.5)]))
        #expect(key.value == "temp-key" && key.maxSessionSeconds == 180 && key.model == "rt-model")
        #expect(key.url.absoluteString == "wss://stream.test/ws")
        #expect(key.expiresAt == Date(timeIntervalSince1970: 1_797_682_200))
        let asked = try #require(CloudServerStub.requests.first)
        #expect(asked.auth == "Bearer session-token")
        let used = try #require(asked.body?["used"] as? [[String: Any]])
        #expect(used.first?["id"] as? String == "7c1d2e3f-4a5b-4c6d-8e9f-0a1b2c3d4e5f" && used.first?["seconds"] as? Double == 7.5)
        #expect(asked.body?["next"] == nil)
        // A report alone makes no key.
        CloudServerStub.reset(["POST /v1/dictation-keys": (200, "{}")])
        #expect(try await client().dictationKey(used: [], next: false) == nil)
        #expect(CloudServerStub.requests.first?.body?["next"] as? Bool == false)
        // An answer without a stream to open is no key.
        CloudServerStub.reset(["POST /v1/dictation-keys": (200, #"{"key":{"id":"x","value":"temp-key","expiresAt":"2026-12-19T12:10:00Z","maxSessionSeconds":180},"stream":{"url":"http://plain.test","model":"m"}}"#)])
        await #expect(throws: CloudTranscriptionError.unreachable) { _ = try await client().dictationKey(used: []) }
    }

    @Test func theSwitchNeedsTheConsentAndWithdrawingItTurnsItOff() async throws {
        let cloud = store()
        #expect(!cloud.isEnabled && cloud.agreedVersion == nil)
        CloudServerStub.reset(["GET /v1/dictation-consent": (200, #"{"version":"2026-12-20","given":null,"current":false}"#),
                               "PUT /v1/dictation-consent": (200, #"{"version":"2026-12-20"}"#),
                               "DELETE /v1/dictation-consent": (200, #"{"withdrawn":true}"#)])
        let consent = try #require(await cloud.refresh(using: client(), account: "anna"))
        #expect(consent == .init(version: "2026-12-20", current: false))
        #expect(cloud.availability?.available == true && cloud.agreedVersion == nil && !cloud.isEnabled)
        try await cloud.agree(to: consent.version, using: client())
        #expect(cloud.isEnabled && cloud.agreedVersion == "2026-12-20")
        try await cloud.withdraw(using: client())
        #expect(!cloud.isEnabled && cloud.agreedVersion == nil)
        #expect(CloudServerStub.requests.map { "\($0.method) \($0.path)" }.suffix(2) == ["PUT /v1/dictation-consent", "DELETE /v1/dictation-consent"])
    }

    @Test func aConsentTheServerNoLongerHoldsTurnsTheSwitchOffAndARefusalHidesTheRow() async throws {
        let cloud = store()
        CloudServerStub.reset(["GET /v1/dictation-consent": (200, #"{"version":"2026-12-20","current":true}"#)])
        _ = await cloud.refresh(using: client(), account: "anna")
        cloud.isEnabled = true
        #expect(cloud.agreedVersion == "2026-12-20")
        // Another policy, or withdrawn on another Mac.
        CloudServerStub.reset(["GET /v1/dictation-consent": (200, #"{"version":"2027-01-01","current":false}"#)])
        _ = await cloud.refresh(using: client(), account: "anna")
        #expect(!cloud.isEnabled && cloud.agreedVersion == nil)
        // Withdrawn while the server is away: off on this Mac all the same.
        cloud.isEnabled = true
        CloudServerStub.reset(["DELETE /v1/dictation-consent": (503, #"{"error":"unavailable"}"#)])
        await #expect(throws: CloudTranscriptionError.self) { try await cloud.withdraw(using: client()) }
        #expect(!cloud.isEnabled && cloud.agreedVersion == nil)
        CloudServerStub.reset(["GET /v1/dictation-consent": (404, #"{"error":"not_found"}"#)])
        #expect(await cloud.refresh(using: client(), account: "anna") == nil)
        #expect(cloud.availability?.available == false)
        // No answer changes nothing.
        CloudServerStub.reset(["GET /v1/dictation-consent": (503, #"{"error":"unavailable"}"#)])
        _ = await cloud.refresh(using: client(), account: "anna")
        #expect(cloud.availability?.available == false)
    }
}
}
