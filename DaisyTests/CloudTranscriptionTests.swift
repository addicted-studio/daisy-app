// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  CloudTranscriptionTests.swift
//  DaisyTests
//
//  Cloud transcription of the final pass (19.12.2026): what is cleaned out
//  of the server's text, how its lines are laid on this Mac's blocks, who
//  gets the feature, and what is said to the server.
//

import Foundation
import Testing
@testable import Daisy

@Suite("Cloud transcript cleanup")
struct CloudTranscriptCleanupTests {
    @Test func hesitationsGoAndTheSentenceStays() {
        #expect(CloudTranscriptCleanup.clean("Маленький жирафик, э-э, сопровождает свою маму") == "Маленький жирафик, сопровождает свою маму")
        #expect(CloudTranscriptCleanup.clean("потому что настолько, м-м, энергично подавать, э-э, можно либо гимн")
                == "потому что настолько, энергично подавать, можно либо гимн")
        #expect(CloudTranscriptCleanup.clean("Э-э, классно, прикольно.") == "Классно, прикольно.")
        #expect(CloudTranscriptCleanup.clean("So, uh, we ship on, um, Friday.") == "So, we ship on, Friday.")
        #expect(CloudTranscriptCleanup.clean("Ну и всё, э-э. Дальше смотрим.") == "Ну и всё. Дальше смотрим.")
    }

    @Test func aLineOfOnlyHesitationsIsNothing() {
        #expect(CloudTranscriptCleanup.clean("Э-э...") == "")
        #expect(CloudTranscriptCleanup.clean("М-м, э-э.") == "")
        #expect(CloudTranscriptCleanup.clean("") == "")
    }

    @Test func aWordCutOffAndSaidAgainIsSaidOnce() {
        #expect(CloudTranscriptCleanup.clean("Очкую, коне- конечно.") == "Очкую, конечно.")
        // A hyphen inside a word is the word.
        #expect(CloudTranscriptCleanup.clean("Кто-то из них что-то сказал") == "Кто-то из них что-то сказал")
        // Cut off and not said again: it may be all there is of that word.
        #expect(CloudTranscriptCleanup.clean("Это был Вади- ладно, неважно") == "Это был Вади- ладно, неважно")
    }

    @Test func aRunOfWordsSaidTwiceIsSaidOnce() {
        #expect(CloudTranscriptCleanup.clean("Это же, это же невозможно.") == "Это же невозможно.")
        #expect(CloudTranscriptCleanup.clean("я пытаюсь сделать, я пытаюсь сделать вашу жизнь комфортнее") == "я пытаюсь сделать вашу жизнь комфортнее")
        #expect(CloudTranscriptCleanup.clean("Я я думаю, что что это так") == "Я думаю, что это так")
        #expect(CloudTranscriptCleanup.clean("we we need to to go") == "we need to go")
    }

    @Test func whatIsSaidTwiceOnPurposeStays() {
        for line in ["Да, да, конечно.", "Очень, очень хорошо.", "Нет, нет, нет.", "Хорошо. Хорошо, идём дальше.",
                     "Всё, я поняла. Всё.", "Проверь письмо в Pidgo и поставь задачу в Karto.", "Ммм-хм, согласна"] {
            #expect(CloudTranscriptCleanup.clean(line) == line)
        }
    }

    /// The saved answers of the measurement (Egor's own recordings, kept
    /// outside the repository): nothing but hesitations, cut-off words and
    /// stumbles may go. Skipped where the files are not on the Mac.
    @Test func theSavedLectureLosesOnlyWhatCarriesNoMeaning() throws {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Develop/.daisy-bench-cloud/out/lecture-soniox")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        guard !files.isEmpty else { return }
        func keys(_ text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        var before = 0, after = 0
        for file in files {
            guard let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
                  let turns = json["speakers"] as? [[String: Any]] else { continue }
            for turn in turns {
                guard let text = turn["text"] as? String else { continue }
                let cleaned = CloudTranscriptCleanup.clean(text)
                let was = keys(text), now = keys(cleaned)
                before += was.count
                after += now.count
                // What is left is a subsequence of what was said.
                var cursor = 0
                for word in now {
                    while cursor < was.count, was[cursor] != word { cursor += 1 }
                    #expect(cursor < was.count, "a word appeared that was not said: \(word)")
                    cursor += 1
                }
                // No hesitation is left as a word of its own.
                #expect(!cleaned.lowercased().split(separator: " ").contains { ["э-э,", "э-э", "м-м,", "м-м", "э-э."].contains(String($0)) })
            }
        }
        #expect(before > 4_000)
        // Hesitations and stumbles were 2–7% of the words; never a fifth.
        let lost = Double(before - after) / Double(before)
        #expect(lost > 0.01 && lost < 0.12, "lost \(lost)")
    }
}

@Suite("Cloud final pass")
struct CloudFinalPassTests {
    private let rate = 16_000

    @Test func theServersLinesGoToTheBlockTheyStartIn() {
        let cells = [CloudFinalPassGrid.Cell(startSample: 0, sampleCount: 190 * rate),
                     .init(startSample: 190 * rate, sampleCount: 175 * rate),
                     .init(startSample: 365 * rate, sampleCount: 20 * rate)]
        let lines: [CloudTranscriptionResult.Segment] = [
            .init(start: 1.5, end: 4, text: "Привет, э-э, всем."),
            .init(start: 188, end: 193, text: "Через границу блока."),
            .init(start: 190, end: 191, text: "Ровно на границе."),
            .init(start: 200, end: 201, text: "Э-э."),
            .init(start: 384, end: 390, text: "Конец."),
            .init(start: 400, end: 402, text: "После конца."),
        ]
        let blocks = CloudFinalPassGrid.blocks(cells: cells, lines: lines)
        #expect(blocks.map(\.startSample) == cells.map(\.startSample))
        #expect(blocks.map(\.sampleCount) == cells.map(\.sampleCount))
        #expect(blocks[0].segments == [.init(start: 1.5, end: 4, text: "Привет, всем."), .init(start: 188, end: 190, text: "Через границу блока.")])
        #expect(blocks[1].segments == [.init(start: 0, end: 1, text: "Ровно на границе.")])
        #expect(blocks[2].segments == [.init(start: 19, end: 20, text: "Конец."), .init(start: 20, end: 20, text: "После конца.")])
        #expect(CloudFinalPassGrid.blocks(cells: [], lines: lines).isEmpty)
    }

    @Test func theResultFileIsReadWithTimesFromTheStartOfTheTrack() throws {
        let json = """
        {"format":1,"profile":"cloud","sampleRate":16000,"blockSeconds":180,"tracks":{
          "microphone":{"sampleCount":5760000,"language":"ru","blocks":[
            {"startSample":0,"sampleCount":2880000,"segments":[{"start":2.5,"end":4,"text":"Раз.","speaker":"1"}]},
            {"startSample":2880000,"sampleCount":2880000,"segments":[{"start":1,"end":3.25,"text":"Два."}]}]},
          "system":{"sampleCount":16000,"language":null,"blocks":[{"startSample":0,"sampleCount":16000,"segments":[]}]}}}
        """
        let result = try JSONDecoder().decode(CloudTranscriptionResult.self, from: Data(json.utf8))
        #expect(result.lines(of: "microphone").map(\.start) == [2.5, 181])
        #expect(result.lines(of: "microphone").map(\.end) == [4, 183.25])
        #expect(result.lines(of: "system").isEmpty)
        #expect(result.lines(of: "nothing").isEmpty)
    }

    @Test func theVocabularyIsTrimmedAndCapped() {
        let long = String(repeating: "я", count: 65)
        #expect(CloudFinalPass.vocabulary([" Karto ", "", long, "Pidgo"]) == ["Karto", "Pidgo"])
        #expect(CloudFinalPass.vocabulary((0..<300).map { "term\($0)" }).count == 200)
    }

    @Test func aReasonForTheLogCarriesNoText() {
        #expect(CloudFinalPass.reason(CloudTranscriptionError.refused(status: 429, code: "monthly_limit")) == "refused 429 monthly_limit")
        #expect(CloudFinalPass.reason(CloudTranscriptionError.timedOut) == "timed out")
        #expect(CloudFinalPass.reason(CloudTranscriptionError.failed(code: "internal")) == "failed internal")
    }
}

@Suite("Cloud transcription switch")
@MainActor
struct CloudTranscriptionSwitchTests {
    private func defaults() -> UserDefaults {
        let name = "cloud-transcription-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func nothingExistsUntilTheServerSaysThisAccountHasIt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let yes = CloudTranscription.Availability(account: "anna", available: true, at: now)
        #expect(!CloudTranscription.isAvailable(account: "anna", subscribed: true, known: nil))
        #expect(CloudTranscription.isAvailable(account: "anna", subscribed: true, known: yes))
        // Not signed in, no subscription, another account, or a no.
        #expect(!CloudTranscription.isAvailable(account: nil, subscribed: true, known: yes))
        #expect(!CloudTranscription.isAvailable(account: "anna", subscribed: false, known: yes))
        #expect(!CloudTranscription.isAvailable(account: "boris", subscribed: true, known: yes))
        let no = CloudTranscription.Availability(account: "anna", available: false, at: now)
        let afterNo = CloudTranscription.isAvailable(account: "anna", subscribed: true, known: no)
        #expect(afterNo == false)
        // The debug key alone shows nothing.
        let store = defaults()
        store.set(true, forKey: CloudTranscriptionKeys.debug)
        #expect(CloudTranscription(defaults: store).availability == nil)
    }

    @Test func theServerIsAskedOnlyAboutASignedInSubscriberAndNotOften() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func asks(_ account: String? = "anna", subscribed: Bool = true, known: CloudTranscription.Availability? = nil,
                  after: TimeInterval = 0) -> Bool {
            CloudTranscription.shouldAsk(account: account, subscribed: subscribed, known: known, now: now.addingTimeInterval(after))
        }
        #expect(asks())
        #expect(!asks(nil))
        #expect(!asks(subscribed: false))
        let yes = CloudTranscription.Availability(account: "anna", available: true, at: now)
        let no = CloudTranscription.Availability(account: "anna", available: false, at: now)
        #expect(!asks(known: yes, after: 23 * 3600))
        #expect(asks(known: yes, after: 25 * 3600))
        #expect(!asks(known: no, after: 2 * 3600))
        #expect(asks(known: no, after: 4 * 3600))
        // Another account signed in: what was known is not about it.
        #expect(asks("boris", known: yes))
    }

    @Test func whoeverTurnsTheSwitchOffIsHeardOnceAndTurningItOnIsNot() {
        let cloud = CloudTranscription(defaults: defaults())
        var heard = 0
        cloud.switchedOff = { heard += 1 }
        cloud.isEnabled = false
        #expect(heard == 0)
        cloud.isEnabled = true
        #expect(heard == 0)
        cloud.isEnabled = false
        cloud.isEnabled = false
        #expect(heard == 1)
    }

    @Test func itIsOffUntilThePersonTurnsItOn() {
        let cloud = CloudTranscription(defaults: defaults())
        #expect(!cloud.isEnabled)
        #expect(cloud.agreedVersion == nil)
        #expect(cloud.allowance == nil)
    }

    @Test func theFinalPassGoesToTheCloudOnlyWhenEverythingHolds() {
        func takes(available: Bool = true, enabled: Bool = true, agreed: Bool = true, signedIn: Bool = true,
                   subscribed: Bool = true, online: Bool = true) -> Bool {
            CloudTranscription.takesFinalPass(available: available, enabled: enabled, agreed: agreed, signedIn: signedIn,
                                              subscribed: subscribed, online: online)
        }
        #expect(takes())
        #expect(!takes(available: false))
        #expect(!takes(enabled: false))
        #expect(!takes(agreed: false))
        #expect(!takes(signedIn: false))
        #expect(!takes(subscribed: false))
        #expect(!takes(online: false))
    }

    @Test func theMonthIsRememberedForItsOwnMonthOnly() {
        let store = defaults()
        let cloud = CloudTranscription(defaults: store)
        cloud.note(CloudAllowance(limitSeconds: 72_000, remainingSeconds: 68_400))
        #expect(cloud.allowance?.remainingMinutes == 1_140)
        #expect(CloudTranscription(defaults: store).allowance == CloudAllowance(limitSeconds: 72_000, remainingSeconds: 68_400))
        store.set("2001-01", forKey: CloudTranscriptionKeys.allowanceMonth)
        #expect(CloudTranscription(defaults: store).allowance == nil)
        #expect(CloudTranscription.month(of: Date(timeIntervalSince1970: 1_797_638_400)) == "2026-12")
    }

    @Test func theEightGigabyteOfferIsMadeOnceAndNeverTurnsItOn() {
        func offers(memory: UInt64 = 8 << 30, available: Bool = true, subscribed: Bool = true, enabled: Bool = false, dismissed: Bool = false) -> Bool {
            CloudTranscriptionOffer.applies(physicalMemory: memory, available: available, subscribed: subscribed, enabled: enabled, dismissed: dismissed)
        }
        #expect(offers())
        #expect(!offers(memory: 16 << 30))
        #expect(!offers(available: false))
        #expect(!offers(subscribed: false))
        #expect(!offers(enabled: true))
        #expect(!offers(dismissed: true))
        let cloud = CloudTranscription(defaults: defaults())
        cloud.dismissOffer()
        #expect(cloud.offerDismissed)
        #expect(!cloud.isEnabled)
    }

    @Test func theDebugServerIsUsedOnlyWithTheDebugKey() {
        let store = defaults()
        let standard = URL(string: "https://api.mydaisy.io/v1")!
        store.set("http://127.0.0.1:3000/v1", forKey: CloudTranscriptionKeys.debugBaseURL)
        #expect(CloudTranscriptionClient.resolvedBase(defaults: store, standard: standard) == standard)
        store.set(true, forKey: CloudTranscriptionKeys.debug)
        #expect(CloudTranscriptionClient.resolvedBase(defaults: store, standard: standard).absoluteString == "http://127.0.0.1:3000/v1")
        store.set("ftp://example.com", forKey: CloudTranscriptionKeys.debugBaseURL)
        #expect(CloudTranscriptionClient.resolvedBase(defaults: store, standard: standard) == standard)
    }
}

/// Every suite that talks to the stub server below: it is one for the whole
/// process, so they run one after another, never side by side.
@Suite("Cloud transcription against the stub server", .serialized)
enum CloudStubSuites {}

/// The server, for these tests only: answers by path, remembers what was asked.
final class CloudServerStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: (status: Int, body: String)] = [:]
    nonisolated(unsafe) private static var asked: [(method: String, path: String, auth: String?, body: [String: Any]?)] = []

    static func reset(_ table: [String: (status: Int, body: String)]) {
        lock.withLock { answers = table; asked = [] }
    }
    static var requests: [(method: String, path: String, auth: String?, body: [String: Any]?)] { lock.withLock { asked } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CloudServerStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "cloud.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            var collected = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                collected.append(buffer, count: read)
            }
            stream.close()
            data = collected
        }
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? ""
        let body = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let answer = Self.lock.withLock { () -> (status: Int, body: String) in
            Self.asked.append((method, path, request.value(forHTTPHeaderField: "Authorization"), body))
            return Self.answers["\(method) \(path)"] ?? (404, #"{"error":"not_found"}"#)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension CloudStubSuites {
@Suite("Cloud transcription routes", .serialized)
struct CloudTranscriptionClientTests {
    private func client(token: String? = "session-token") -> CloudTranscriptionClient {
        CloudTranscriptionClient(base: URL(string: "https://cloud.test/v1")!, session: CloudServerStub.session(), token: { token })
    }

    @Test func theConsentAnswerCarriesTheVersionAndTheMonth() async throws {
        CloudServerStub.reset(["GET /v1/audio-consent": (200, #"{"version":"2026-12-19","given":null,"current":false,"month":{"limitSeconds":72000,"remainingSeconds":68400}}"#)])
        let consent = try await client().consent()
        #expect(consent == .init(version: "2026-12-19", current: false, allowance: .init(limitSeconds: 72_000, remainingSeconds: 68_400)))
        #expect(CloudServerStub.requests.first?.auth == "Bearer session-token")
    }

    @MainActor @Test func theConsentAnswerIsHowTheAppLearnsTheAccountHasIt() async throws {
        let name = "cloud-availability-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let cloud = CloudTranscription(defaults: store)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // Off on the server, or this account is not on its list.
        CloudServerStub.reset(["GET /v1/audio-consent": (404, #"{"error":"not_found"}"#)])
        #expect(await cloud.refresh(using: client(), account: "anna", now: now) == nil)
        #expect(cloud.availability == .init(account: "anna", available: false, at: now))

        CloudServerStub.reset(["GET /v1/audio-consent": (200, #"{"version":"2026-12-19","given":null,"current":false}"#)])
        #expect(await cloud.refresh(using: client(), account: "anna", now: now) != nil)
        #expect(cloud.availability == .init(account: "anna", available: true, at: now))
        // Having it turns nothing on.
        #expect(!cloud.isEnabled)
        #expect(cloud.agreedVersion == nil)
        // Remembered across launches.
        #expect(CloudTranscription(defaults: store).availability == cloud.availability)

        // A server that can't answer says nothing either way.
        CloudServerStub.reset(["GET /v1/audio-consent": (503, #"{"error":"unavailable"}"#)])
        #expect(await cloud.refresh(using: client(), account: "anna", now: now.addingTimeInterval(60)) == nil)
        #expect(cloud.availability?.available == true)

        // The subscription lapsed.
        CloudServerStub.reset(["GET /v1/audio-consent": (402, #"{"error":"subscription_required"}"#)])
        #expect(await cloud.refresh(using: client(), account: "anna", now: now) == nil)
        #expect(cloud.availability?.available == false)
    }

    @Test func aJobIsMadeStartedAskedAboutAndDeleted() async throws {
        let job = #"{"id":"11111111-1111-4111-8111-111111111111","state":"awaiting_upload","uploads":[{"track":"microphone","method":"PUT","url":"https://cloud.test/put/microphone","headers":{"content-type":"audio/mp4","content-length":"4"}}],"month":{"limitSeconds":72000,"remainingSeconds":72000}}"#
        let id = "11111111-1111-4111-8111-111111111111"
        CloudServerStub.reset([
            "POST /v1/transcriptions": (201, job),
            "PUT /put/microphone": (200, ""),
            "POST /v1/transcriptions/\(id)/start": (202, #"{"id":"\#(id)","state":"queued","month":{"limitSeconds":72000,"remainingSeconds":71940}}"#),
            "GET /v1/transcriptions/\(id)": (200, #"{"id":"\#(id)","state":"done"}"#),
            "GET /v1/transcriptions/\(id)/result": (200, #"{"url":"https://cloud.test/get/result","bytes":2}"#),
            "GET /get/result": (200, #"{"tracks":{}}"#),
            "DELETE /v1/transcriptions/\(id)": (200, #"{"deleted":true}"#),
        ])
        let api = client()
        let made = try await api.create(consentVersion: "2026-12-19", tracks: [.init(name: "microphone", durationSec: 60, bytes: 4)], language: nil)
        #expect(made.id == id)
        #expect(made.uploads == [.init(track: "microphone", url: URL(string: "https://cloud.test/put/microphone")!,
                                       headers: ["content-type": "audio/mp4", "content-length": "4"])])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-\(UUID().uuidString).m4a")
        try Data([1, 2, 3, 4]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try await api.upload(file, to: made.uploads[0])
        #expect(try await api.start(id: id, biasTerms: ["Karto"]).allowance?.remainingSeconds == 71_940)
        #expect(try await api.status(id: id).state == "done")
        #expect(try await api.result(id: id) == Data(#"{"tracks":{}}"#.utf8))
        try await api.delete(id: id)

        let asked = CloudServerStub.requests
        #expect(asked.map { "\($0.method) \($0.path)" } == [
            "POST /v1/transcriptions", "PUT /put/microphone", "POST /v1/transcriptions/\(id)/start",
            "GET /v1/transcriptions/\(id)", "GET /v1/transcriptions/\(id)/result", "GET /get/result", "DELETE /v1/transcriptions/\(id)"])
        let body = try #require(asked[0].body)
        #expect(body["consentVersion"] as? String == "2026-12-19")
        #expect(body["language"] == nil)
        let track = try #require((body["tracks"] as? [[String: Any]])?.first)
        #expect(track["name"] as? String == "microphone")
        #expect(track["bytes"] as? Int == 4)
        #expect(asked[2].body?["biasTerms"] as? [String] == ["Karto"])
        // The storage is not ours: the session is never shown to it.
        #expect(asked[1].auth == nil)
        #expect(asked[5].auth == nil)
    }

    @Test func aRefusalKeepsTheServersCode() async {
        CloudServerStub.reset([
            "POST /v1/transcriptions": (429, #"{"error":"monthly_limit","remainingSeconds":120}"#),
            "GET /v1/audio-consent": (402, #"{"error":"subscription_required"}"#),
            "PUT /put/gone": (403, ""),
        ])
        await #expect(throws: CloudTranscriptionError.refused(status: 429, code: "monthly_limit")) {
            _ = try await client().create(consentVersion: "v", tracks: [], language: "ru")
        }
        await #expect(throws: CloudTranscriptionError.refused(status: 402, code: "subscription_required")) {
            _ = try await client().consent()
        }
        await #expect(throws: CloudTranscriptionError.notSignedIn) {
            _ = try await client(token: nil).consent()
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-\(UUID().uuidString).m4a")
        try? Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await #expect(throws: CloudTranscriptionError.uploadFailed(status: 403)) {
            try await client().upload(file, to: .init(track: "microphone", url: URL(string: "https://cloud.test/put/gone")!, headers: [:]))
        }
    }
}
}

/// The whole of the cloud's part over a recording on disk: against the
/// stub server here, and against a real one when the environment names it.
extension CloudStubSuites {
@Suite("Cloud final pass over a recording", .serialized)
@MainActor
struct CloudFinalPassRunTests {
    private let id = "22222222-2222-4222-8222-222222222222"
    private let options = SessionRetranscriptionOptions(modelID: WhisperEngine.defaultModelID, language: "auto", diarize: false)

    private func defaults() -> UserDefaults {
        let name = "cloud-final-pass-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A folder with a microphone track of `seconds` of quiet noise.
    private func recording(seconds: Int) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-pass-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let count = seconds * 16_000
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + count * 2)); data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(16_000)); put(UInt32(32_000)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(UInt32(count * 2))
        var seed: UInt32 = 7
        var samples = [Int16](repeating: 0, count: count)
        for index in 0..<count {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            samples[index] = Int16(truncatingIfNeeded: Int32(bitPattern: seed >> 16) % 600 - 300)
        }
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: folder.appendingPathComponent("microphone.wav"))
        return folder
    }

    private func key(_ folder: URL) -> FinalPassCheckpoint.Key {
        FinalPassCheckpoint.key(
            audio: SessionAudioFiles.discover(in: folder).all, modelID: options.modelID, language: nil, profile: "full",
            biasTerms: DictationDictionary.shared.biasTerms(),
            blockSeconds: SessionAudioProcessing.passBlockSeconds, cutSearchSeconds: SessionAudioProcessing.passCutSearchSeconds)
    }

    private func server(status: String, result: String = #"{"tracks":{}}"#) -> [String: (status: Int, body: String)] {
        [
            "POST /v1/transcriptions": (201, #"{"id":"\#(id)","state":"awaiting_upload","uploads":[{"track":"microphone","method":"PUT","url":"https://cloud.test/put/microphone","headers":{"content-type":"audio/mp4"}}],"month":{"limitSeconds":72000,"remainingSeconds":72000}}"#),
            "PUT /put/microphone": (200, ""),
            "POST /v1/transcriptions/\(id)/start": (202, #"{"id":"\#(id)","state":"queued","month":{"limitSeconds":72000,"remainingSeconds":71750}}"#),
            "GET /v1/transcriptions/\(id)": (200, status),
            "GET /v1/transcriptions/\(id)/result": (200, #"{"url":"https://cloud.test/get/result","bytes":2}"#),
            "GET /get/result": (200, result),
            "DELETE /v1/transcriptions/\(id)": (200, #"{"deleted":true}"#),
        ]
    }

    private func client() -> CloudTranscriptionClient {
        CloudTranscriptionClient(base: URL(string: "https://cloud.test/v1")!, session: CloudServerStub.session(), token: { "session-token" })
    }

    @Test func theServersTextBecomesTheCheckpointThePassResumesFrom() async throws {
        let folder = try recording(seconds: 250)
        defer { try? FileManager.default.removeItem(at: folder) }
        CloudServerStub.reset(server(
            status: #"{"id":"\#(id)","state":"done","month":{"limitSeconds":72000,"remainingSeconds":71750}}"#,
            result: #"{"sampleRate":16000,"tracks":{"microphone":{"sampleCount":4000000,"blocks":[{"startSample":0,"sampleCount":4000000,"segments":[{"start":5,"end":8,"text":"Привет, э-э, всем."},{"start":240,"end":244,"text":"И это, и это конец."}]}]}}}"#))
        let store = defaults()
        let cloud = CloudTranscription(defaults: store)
        let pass = CloudFinalPass(defaults: store)
        pass.pollInterval = .milliseconds(5)

        let outcome = try await pass.run(directory: folder, options: options, version: "2026-12-19", cloud: cloud, client: client())
        #expect(outcome == .prepared)

        // The blocks are the ones the pass itself will cut, so it takes them.
        let urls = SessionAudioFiles.discover(in: folder).microphone
        let cells = CloudFinalPassGrid.cells(of: urls, blockSeconds: SessionAudioProcessing.passBlockSeconds,
                                             cutSearchSeconds: SessionAudioProcessing.passCutSearchSeconds)
        #expect(cells.count == 2)
        let checkpoint = try #require(FinalPassCheckpoint.load(from: folder, matching: key(folder)))
        let blocks = checkpoint.finished(.microphone)
        #expect(blocks.map(\.startSample) == cells.map(\.startSample))
        #expect(blocks.map(\.sampleCount) == cells.map(\.sampleCount))
        #expect(blocks.flatMap { $0.segments.map(\.text) } == ["Привет, всем.", "И это конец."])
        #expect(blocks[0].segments.first?.start == 5)
        let second = try #require(blocks[1].segments.first)
        #expect(abs(second.start - (240 - Double(cells[1].startSample) / 16_000)) < 0.002)
        #expect(checkpoint.finished(.system).isEmpty)

        // Nothing is left: the copy sent, the note, the job on the server.
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(CloudFinalPass.workFolder).path))
        let asked = CloudServerStub.requests.map { "\($0.method) \($0.path)" }
        #expect(asked.contains("PUT /put/microphone"))
        #expect(asked.last == "DELETE /v1/transcriptions/\(id)")
        #expect(cloud.allowance?.remainingSeconds == 71_750)
        let create = try #require(CloudServerStub.requests.first?.body)
        let track = try #require((create["tracks"] as? [[String: Any]])?.first)
        #expect(track["name"] as? String == "microphone")
        #expect(abs((track["durationSec"] as? Double ?? 0) - 250) < 1)
        #expect((track["bytes"] as? Int ?? 0) > 1_000)

        // A second run finds the pass already has its blocks and sends nothing.
        CloudServerStub.reset(server(status: "{}"))
        #expect(try await pass.run(directory: folder, options: options, version: "2026-12-19", cloud: cloud, client: client()) == .notWanted)
        #expect(CloudServerStub.requests.isEmpty)
    }

    @Test func aFailureOnTheServerLeavesThePassToTheMac() async throws {
        let folder = try recording(seconds: 20)
        defer { try? FileManager.default.removeItem(at: folder) }
        CloudServerStub.reset(server(status: #"{"id":"\#(id)","state":"failed","error":"provider_error"}"#))
        let store = defaults()
        let pass = CloudFinalPass(defaults: store)
        pass.pollInterval = .milliseconds(5)
        let outcome = try await pass.run(directory: folder, options: options, version: "v", cloud: CloudTranscription(defaults: store), client: client())
        #expect(outcome == .local(reason: "failed provider_error"))
        #expect(FinalPassCheckpoint.load(from: folder, matching: key(folder)) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(CloudFinalPass.workFolder).path))
        #expect(CloudServerStub.requests.map { "\($0.method) \($0.path)" }.last == "DELETE /v1/transcriptions/\(id)")
        // The recording is where it was.
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("microphone.wav").path))
    }

    @Test func aRefusalALimitOrSilenceFromTheServerLeavesThePassToTheMac() async throws {
        let folder = try recording(seconds: 20)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = defaults()
        let cloud = CloudTranscription(defaults: store)
        let pass = CloudFinalPass(defaults: store)
        pass.pollInterval = .milliseconds(5)

        CloudServerStub.reset(["POST /v1/transcriptions": (429, #"{"error":"monthly_limit","remainingSeconds":5}"#)])
        #expect(try await pass.run(directory: folder, options: options, version: "v", cloud: cloud, client: client()) == .local(reason: "refused 429 monthly_limit"))
        CloudServerStub.reset(["POST /v1/transcriptions": (402, #"{"error":"subscription_required"}"#)])
        #expect(try await pass.run(directory: folder, options: options, version: "v", cloud: cloud, client: client()) == .local(reason: "refused 402 subscription_required"))

        // The server never finishes: the pass stops waiting.
        CloudServerStub.reset(server(status: #"{"id":"\#(id)","state":"running"}"#))
        pass.patience = { _ in .milliseconds(40) }
        #expect(try await pass.run(directory: folder, options: options, version: "v", cloud: cloud, client: client()) == .local(reason: "timed out"))
        #expect(CloudServerStub.requests.map { "\($0.method) \($0.path)" }.last == "DELETE /v1/transcriptions/\(id)")

        // The month the Mac knows of is too short: nothing is sent at all.
        cloud.note(CloudAllowance(limitSeconds: 72_000, remainingSeconds: 5))
        CloudServerStub.reset(server(status: "{}"))
        #expect(try await pass.run(directory: folder, options: options, version: "v", cloud: cloud, client: client()) == .local(reason: "not enough minutes"))
        #expect(CloudServerStub.requests.isEmpty)
        #expect(FinalPassCheckpoint.load(from: folder, matching: key(folder)) == nil)
    }

    @Test func anotherPolicyTurnsTheSwitchOffUntilThePersonAgreesAgain() async throws {
        let folder = try recording(seconds: 20)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = defaults()
        let cloud = CloudTranscription(defaults: store)
        cloud.noteAgreed("2026-12-19")
        cloud.isEnabled = true
        CloudServerStub.reset(["POST /v1/transcriptions": (409, #"{"error":"consent_outdated","version":"2027-02-01"}"#)])
        let outcome = try await CloudFinalPass(defaults: store).run(directory: folder, options: options, version: "2026-12-19", cloud: cloud, client: client())
        #expect(outcome == .local(reason: "refused 409 consent_outdated"))
        #expect(!cloud.isEnabled)
        #expect(cloud.agreedVersion == nil)
    }

    @Test func aStoppedPassLeavesANoteAndTheNextOnePicksTheJobUp() async throws {
        let folder = try recording(seconds: 20)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = defaults()
        let cloud = CloudTranscription(defaults: store)
        let pass = CloudFinalPass(defaults: store)
        pass.pollInterval = .milliseconds(20)
        CloudServerStub.reset(server(status: #"{"id":"\#(id)","state":"running"}"#))
        let api = client()
        let running = Task { try await pass.run(directory: folder, options: options, version: "v", cloud: cloud, client: api) }
        for _ in 0..<400 where !CloudServerStub.requests.contains(where: { $0.path.hasSuffix("/start") }) { try await Task.sleep(for: .milliseconds(10)) }
        running.cancel()
        await #expect(throws: CancellationError.self) { _ = try await running.value }
        // Not deleted, and remembered beside the recording.
        #expect(!CloudServerStub.requests.contains { $0.method == "DELETE" })
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(CloudFinalPass.workFolder).appendingPathComponent("job.json").path))

        CloudServerStub.reset(server(
            status: #"{"id":"\#(id)","state":"done"}"#,
            result: #"{"tracks":{"microphone":{"sampleCount":320000,"blocks":[{"startSample":0,"sampleCount":320000,"segments":[{"start":1,"end":2,"text":"Готово."}]}]}}}"#))
        #expect(try await pass.run(directory: folder, options: options, version: "v", cloud: cloud, client: api) == .prepared)
        let asked = CloudServerStub.requests.map { "\($0.method) \($0.path)" }
        #expect(!asked.contains("POST /v1/transcriptions"))
        #expect(!asked.contains("PUT /put/microphone"))
        #expect(FinalPassCheckpoint.load(from: folder, matching: key(folder))?.finished(.microphone).first?.segments.map(\.text) == ["Готово."])
    }

    @Test func turningTheSwitchOffEndsThePassAtTheServerAndDeletesItsJob() async throws {
        let folder = try recording(seconds: 20)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = defaults()
        let cloud = CloudTranscription(defaults: store)
        let pass = CloudFinalPass(defaults: store)
        pass.pollInterval = .milliseconds(20)
        CloudServerStub.reset(server(status: #"{"id":"\#(id)","state":"running"}"#))
        let api = client()
        let running = Task { try await pass.run(directory: folder, options: options, version: "v", cloud: cloud, client: api) }
        for _ in 0..<400 where !CloudServerStub.requests.contains(where: { $0.path.hasSuffix("/start") }) { try await Task.sleep(for: .milliseconds(10)) }
        await pass.forgetServerAudio(client: api)
        // The meeting is not lost: the pass goes on on this Mac.
        #expect(try await running.value == .local(reason: "turned off"))
        let asked = CloudServerStub.requests.map { "\($0.method) \($0.path)" }
        #expect(asked.contains("DELETE /v1/transcriptions/\(id)"))
        #expect(!asked.contains("GET /v1/transcriptions/\(id)/result"))
        #expect(FinalPassCheckpoint.load(from: folder, matching: key(folder)) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(CloudFinalPass.workFolder).path))
        #expect(store.stringArray(forKey: CloudFinalPass.liveJobsKey) ?? [] == [])
        #expect(store.stringArray(forKey: CloudFinalPass.pendingDeletesKey) ?? [] == [])
    }

    @Test func turningTheSwitchOffDeletesTheJobAStoppedPassLeft() async throws {
        let folder = try recording(seconds: 20)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = defaults()
        let cloud = CloudTranscription(defaults: store)
        let pass = CloudFinalPass(defaults: store)
        pass.pollInterval = .milliseconds(20)
        CloudServerStub.reset(server(status: #"{"id":"\#(id)","state":"running"}"#))
        let api = client()
        let running = Task { try await pass.run(directory: folder, options: options, version: "v", cloud: cloud, client: api) }
        for _ in 0..<400 where !CloudServerStub.requests.contains(where: { $0.path.hasSuffix("/start") }) { try await Task.sleep(for: .milliseconds(10)) }
        running.cancel()
        await #expect(throws: CancellationError.self) { _ = try await running.value }
        #expect(store.stringArray(forKey: CloudFinalPass.liveJobsKey) == [id])

        // The server is away when the switch goes off: remembered, also
        // by the app that is launched next, and deleted once it answers.
        CloudServerStub.reset(["DELETE /v1/transcriptions/\(id)": (503, #"{"error":"unavailable"}"#)])
        await pass.forgetServerAudio(client: api)
        #expect(store.stringArray(forKey: CloudFinalPass.liveJobsKey) ?? [] == [])
        #expect(store.stringArray(forKey: CloudFinalPass.pendingDeletesKey) == [id])
        let relaunched = CloudFinalPass(defaults: store)
        #expect(await relaunched.settle(client: api) == false)
        #expect(store.stringArray(forKey: CloudFinalPass.pendingDeletesKey) == [id])
        CloudServerStub.reset(["DELETE /v1/transcriptions/\(id)": (200, #"{"deleted":true}"#)])
        #expect(await relaunched.settle(client: api))
        #expect(store.stringArray(forKey: CloudFinalPass.pendingDeletesKey) ?? [] == [])
        #expect(CloudServerStub.requests.map { "\($0.method) \($0.path)" } == ["DELETE /v1/transcriptions/\(id)"])
        // With nothing on the server the switch going off asks nothing.
        CloudServerStub.reset([:])
        await relaunched.forgetServerAudio(client: api)
        #expect(CloudServerStub.requests.isEmpty)
    }

    /// Against a real server, when the environment names one (daisy-api,
    /// scripts/local-transcribe-server.ts): DAISY_CLOUD_E2E_URL, _TOKEN and
    /// _DIR, a folder with microphone and system_audio tracks of speech.
    @Test func aRealServerTranscribesARecordingAndKeepsNothing() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["DAISY_CLOUD_E2E_URL"], let base = URL(string: address),
              let token = environment["DAISY_CLOUD_E2E_TOKEN"], let path = environment["DAISY_CLOUD_E2E_DIR"] else { return }
        let source = URL(fileURLWithPath: path, isDirectory: true)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: source, to: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let api = CloudTranscriptionClient(base: base, session: .shared, token: { token })
        let store = defaults()
        let cloud = CloudTranscription(defaults: store)

        let consent = try #require(await cloud.refresh(using: api))
        if !consent.current { try await cloud.agree(to: consent.version, using: api) }
        let before = try #require(cloud.allowance?.remainingSeconds)

        let started = Date()
        let outcome = try await CloudFinalPass(defaults: store).run(directory: folder, options: options, version: consent.version, cloud: cloud, client: api)
        #expect(outcome == .prepared)
        let checkpoint = try #require(FinalPassCheckpoint.load(from: folder, matching: key(folder)))
        let microphone = checkpoint.finished(.microphone).flatMap { $0.segments.map(\.text) }.joined(separator: " ")
        let system = checkpoint.finished(.system).flatMap { $0.segments.map(\.text) }.joined(separator: " ")
        print("CLOUD-E2E seconds: \(Int(Date().timeIntervalSince(started)))")
        print("CLOUD-E2E microphone: \(microphone)")
        print("CLOUD-E2E system: \(system)")
        #expect(microphone.split(separator: " ").count > 5)
        #expect(system.split(separator: " ").count > 5)
        let after = try #require(await cloud.refresh(using: api)?.allowance?.remainingSeconds)
        print("CLOUD-E2E month: \(before) → \(after) s")
        #expect(after < before)
    }
}
}

/// From Stop to the cloud: the meeting that just stopped is handed to the
/// queue, and what the queue then does with it reaches the server.
extension CloudStubSuites {
@Suite("Cloud final pass from Stop", .serialized)
@MainActor
struct CloudFinalPassFromStopTests {
    private let id = "33333333-3333-4333-8333-333333333333"

    private func folder(withAudio: Bool) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-stop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if withAudio {
            let count = 10 * 16_000
            var data = Data()
            func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
            data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + count * 2)); data.append(contentsOf: Array("WAVEfmt ".utf8))
            put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(16_000)); put(UInt32(32_000)); put(UInt16(2)); put(UInt16(16))
            data.append(contentsOf: Array("data".utf8)); put(UInt32(count * 2))
            data.append(contentsOf: (0..<count * 2).map { UInt8(truncatingIfNeeded: $0 &* 31) % 5 })
            try data.write(to: folder.appendingPathComponent("microphone.wav"))
        }
        return folder
    }

    @Test func aStoppedMeetingGoesToTheQueueOnlyWhenTheCloudTakesIt() throws {
        let recorded = try folder(withAudio: true)
        let empty = try folder(withAudio: false)
        defer { try? FileManager.default.removeItem(at: recorded); try? FileManager.default.removeItem(at: empty) }
        var queued: [CloudFinalPass.StoppedMeeting] = []

        // Off, not agreed, no subscription, offline: the normal finalize runs.
        #expect(!CloudFinalPass.queueStoppedMeeting(sessionID: "s1", directory: recorded, title: "Sync", diarize: true, takes: false) { queued.append($0) })
        // Nothing to finish from: the same.
        #expect(!CloudFinalPass.queueStoppedMeeting(sessionID: "s2", directory: empty, title: "Sync", diarize: true, takes: true) { queued.append($0) })
        #expect(queued.isEmpty)

        #expect(CloudFinalPass.queueStoppedMeeting(sessionID: "s3", directory: recorded, title: "Sync", diarize: true, takes: true) { queued.append($0) })
        #expect(queued == [.init(sessionID: "s3", directory: recorded, title: "Sync",
                                 options: .init(modelID: WhisperEngine.defaultModelID, language: "auto", diarize: true))])
    }

    @Test func theQueuedMeetingReachesTheServerAndShowsItsOwnStatusMeanwhile() async throws {
        let recorded = try folder(withAudio: true)
        defer { try? FileManager.default.removeItem(at: recorded) }
        var queued: [CloudFinalPass.StoppedMeeting] = []
        #expect(CloudFinalPass.queueStoppedMeeting(sessionID: "s4", directory: recorded, title: "Sync", diarize: false, takes: true) { queued.append($0) })
        let meeting = try #require(queued.first)

        CloudServerStub.reset([
            "POST /v1/transcriptions": (201, #"{"id":"\#(id)","state":"awaiting_upload","uploads":[{"track":"microphone","method":"PUT","url":"https://cloud.test/put/microphone","headers":{}}]}"#),
            "PUT /put/microphone": (200, ""),
            "POST /v1/transcriptions/\(id)/start": (202, #"{"id":"\#(id)","state":"queued"}"#),
            "GET /v1/transcriptions/\(id)": (200, #"{"id":"\#(id)","state":"running"}"#),
            "DELETE /v1/transcriptions/\(id)": (200, #"{"deleted":true}"#),
        ])
        let name = "cloud-stop-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        let pass = CloudFinalPass(defaults: store)
        pass.pollInterval = .milliseconds(20)
        pass.patience = { _ in .milliseconds(1_500) }
        #expect(pass.statusText.isEmpty)
        let api = CloudTranscriptionClient(base: URL(string: "https://cloud.test/v1")!, session: CloudServerStub.session(), token: { "session-token" })
        let running = Task { try await pass.run(directory: meeting.directory, options: meeting.options, version: "v", cloud: CloudTranscription(defaults: store), client: api) }
        for _ in 0..<300 where !CloudServerStub.requests.contains(where: { $0.path.hasSuffix("/start") }) { try await Task.sleep(for: .milliseconds(10)) }
        // The server has the meeting: the person sees that, in plain words.
        #expect(pass.statusText == "Transcribing in the cloud")
        #expect(CloudServerStub.requests.map { "\($0.method) \($0.path)" }.prefix(3) == ["POST /v1/transcriptions", "PUT /put/microphone", "POST /v1/transcriptions/\(id)/start"])
        // It never finishes: the pass goes back to the Mac, and the line with it.
        #expect(try await running.value == .local(reason: "timed out"))
        #expect(pass.statusText.isEmpty)
    }
}
}
