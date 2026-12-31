// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
import Foundation
import Testing
import zlib
@testable import DaisyTinyASR

struct TinyASRPackageTests {
    @Test func everyDaisyLanguageHasAPackage() {
        let expected: [String: TinyASRPackage] = [
            "en": .enRuUk, "ru": .enRuUk, "uk": .enRuUk,
            "es": .enEsItPt, "it": .enEsItPt, "pt": .enEsItPt,
            "fr": .frDe, "de": .frDe, "pl": .plCsSk,
            "ja": .ja, "ko": .ko, "zh": .zh,
        ]
        for (language, package) in expected {
            #expect(TinyASRPackage.package(for: language) == package, "\(language)")
        }
        #expect(Set(expected.keys) == TinyASRPackage.languages)
    }

    @Test func regionsAndScriptsReadAsTheirLanguage() {
        #expect(TinyASRPackage.package(for: "pt-BR") == .enEsItPt)
        #expect(TinyASRPackage.package(for: "ru_RU") == .enRuUk)
        #expect(TinyASRPackage.modelCode(for: "en-GB") == "en")
        #expect(TinyASRPackage.modelCode(for: "zh") == "zh-Hans")
        #expect(TinyASRPackage.modelCode(for: "zh-Hans-CN") == "zh-Hans")
        #expect(TinyASRPackage.modelCode(for: "zh-Hant") == "zh-Hant")
        #expect(TinyASRPackage.modelCode(for: "zh-TW") == "zh-Hant")
    }

    @Test func autoAndUnknownLanguagesHaveNone() {
        #expect(TinyASRPackage.package(for: "auto") == nil)
        #expect(TinyASRPackage.package(for: "") == nil)
        #expect(TinyASRPackage.package(for: "tr") == nil)
        #expect(TinyASRPackage.modelCode(for: "tr") == nil)
    }

    @Test func theMacsFirstLanguageWithAPackageWins() {
        #expect(TinyASRPackage.firstSupported(of: ["tr-TR", "ru-RU", "en-US"]) == "ru")
        #expect(TinyASRPackage.firstSupported(of: ["en-US", "ru-RU"]) == "en")
        #expect(TinyASRPackage.firstSupported(of: ["tr-TR"]) == "en")
        #expect(TinyASRPackage.firstSupported(of: []) == "en")
    }

    @Test func fileNamesFollowTheRepository() {
        #expect(TinyASRPackage.enRuUk.archivePath == "models/en-ru-uk.tzf.gz")
        #expect(TinyASRPackage.enRuUk.fileName == "en-ru-uk.tzf")
        #expect(TinyASRPackage.allCases.count == 7)
    }
}

struct TinyASRWordTests {
    @Test func wordsJoinWithSpacesUnlessToldOtherwise() {
        let json = Data(#"[{"text":"Привет,","start":0.00,"end":0.40},{"text":"Daisy.","start":0.40,"end":0.90}]"#.utf8)
        #expect(TinyASRWord.text(TinyASRWord.decode(json)) == "Привет, Daisy.")
        let joined = Data(#"[{"text":"你","start":0,"end":0.2},{"text":"好","start":0.2,"end":0.4,"join":true}]"#.utf8)
        #expect(TinyASRWord.text(TinyASRWord.decode(joined)) == "你好")
    }

    @Test func aBrokenAnswerIsNoWords() {
        #expect(TinyASRWord.decode(Data("null".utf8)).isEmpty)
        #expect(TinyASRWord.text([]) == "")
    }

    @Test func phrasesAreOnePerLineWithoutRepeatsAndWithinTheLimit() {
        #expect(TinyASRModel.phraseList([" Daisy ", "daisy", "", "Karto\nPidgo"]) == "Daisy\nKarto Pidgo")
        let many = (0..<200).map { "term\($0)" }
        #expect(TinyASRModel.phraseList(many).split(separator: "\n").count == TinyASRModel.phraseLimit)
    }
}

struct TinyASRSecondPassTests {
    @Test func wordsAtOnceAreNotHeardAgain() {
        var leads: [Int] = []
        let text = TinyASRModel.heard { lead in
            leads.append(lead)
            return "Спасибо."
        }
        #expect(text == "Спасибо.")
        #expect(leads == [0])
    }

    @Test func anEmptyAnswerIsHeardOnceMoreBehindSilence() {
        var leads: [Int] = []
        let text = TinyASRModel.heard { lead in
            leads.append(lead)
            return lead == 0 ? "" : "Thank you."
        }
        #expect(text == "Thank you.")
        #expect(leads == [0, TinyASRModel.leadSilence])
        #expect(TinyASRModel.leadSilence == 16_000 * 3 / 10)
    }

    @Test func silenceStaysEmptyAfterTwoPasses() {
        var passes = 0
        let text = TinyASRModel.heard { _ in
            passes += 1
            return ""
        }
        #expect(text.isEmpty)
        #expect(passes == 2)
    }
}

struct GunzipTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-gunzip-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func gzip(_ data: Data, to url: URL) {
        let file = gzopen(url.path, "wb")
        data.withUnsafeBytes { _ = gzwrite(file, $0.baseAddress, UInt32($0.count)) }
        gzclose(file)
    }

    @Test func unpacksWhatWasPacked() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 8)) })
        let archive = folder.appendingPathComponent("a.gz")
        gzip(original, to: archive)
        let out = folder.appendingPathComponent("a")
        try Gunzip.unpack(archive, to: out)
        #expect(try Data(contentsOf: out) == original)
        // Again, over the file already there.
        try Gunzip.unpack(archive, to: out)
        #expect(try Data(contentsOf: out) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["a", "a.gz"])
    }

    @Test func aCutArchiveLeavesNothingBehind() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 8)) })
        let whole = folder.appendingPathComponent("whole.gz")
        gzip(original, to: whole)
        let cut = folder.appendingPathComponent("cut.gz")
        let bytes = try Data(contentsOf: whole)
        try bytes.prefix(bytes.count / 2).write(to: cut)
        let out = folder.appendingPathComponent("out")
        #expect(throws: Gunzip.Failure.damaged) { try Gunzip.unpack(cut, to: out) }
        #expect(!FileManager.default.fileExists(atPath: out.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["cut.gz", "whole.gz"])
    }

    @Test func refusesToUnpackPastTheLimit() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appendingPathComponent("zeros.gz")
        gzip(Data(count: 4 << 20), to: archive)
        let out = folder.appendingPathComponent("zeros")
        #expect(throws: Gunzip.Failure.tooLarge) { try Gunzip.unpack(archive, to: out, limit: 1 << 20) }
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    @Test func aMissingArchiveFails() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: Gunzip.Failure.cannotOpen) {
            try Gunzip.unpack(folder.appendingPathComponent("none.gz"), to: folder.appendingPathComponent("none"))
        }
    }
}

/// With the real files — only when `TINYASR_TEST_MODELS` names a folder
/// holding `en-ru-uk.tzf` and `silero_vad.onnx`, and `TINYASR_TEST_WAV` a
/// 16 kHz mono 16-bit WAV of Russian speech. Not part of an ordinary run:
/// the files are a download.
struct TinyASRRealModelTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TINYASR_TEST_MODELS"] != nil
                   && ProcessInfo.processInfo.environment["TINYASR_TEST_WAV"] != nil))
    func transcribesARussianClip() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try #require(environment["TINYASR_TEST_MODELS"]))
        let model = try TinyASRModel(model: folder.appendingPathComponent("en-ru-uk.tzf"),
                                     vad: folder.appendingPathComponent("silero_vad.onnx"), threads: 4)
        #expect(Set(model.languages).isSuperset(of: ["en", "ru", "uk"]))
        let wav = try Data(contentsOf: URL(fileURLWithPath: try #require(environment["TINYASR_TEST_WAV"])))
        let samples: [Float] = wav.dropFirst(44).withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 }
        }
        let text = try model.transcribe(samples, language: "ru")
        #expect(text.count > 10)
        #expect(text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }, "\(text)")
        // The same clip with a list of phrases still comes back as text.
        #expect(try !model.transcribe(samples, language: "ru", phrases: ["Daisy", "Karto"]).isEmpty)
        #expect(throws: TinyASRError.language("tr")) { try model.transcribe(samples, language: "tr") }
    }

    /// `TINYASR_TEST_HOT_WAV`: a short Russian word that starts at the
    /// clip's first sample (macOS `say`, the header cut to 44 bytes) — the
    /// library alone returns nothing for it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TINYASR_TEST_MODELS"] != nil
                   && ProcessInfo.processInfo.environment["TINYASR_TEST_HOT_WAV"] != nil))
    func aWordFromTheFirstSampleIsHeard() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try #require(environment["TINYASR_TEST_MODELS"]))
        let model = try TinyASRModel(model: folder.appendingPathComponent("en-ru-uk.tzf"),
                                     vad: folder.appendingPathComponent("silero_vad.onnx"), threads: 4)
        let wav = try Data(contentsOf: URL(fileURLWithPath: try #require(environment["TINYASR_TEST_HOT_WAV"])))
        let samples: [Float] = wav.dropFirst(44).withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 }
        }
        let text = try model.transcribe(samples, language: "ru")
        #expect(text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }, "\(text)")
    }

    @Test func aMissingModelSaysWhy() {
        let nowhere = URL(fileURLWithPath: "/nonexistent/none.tzf")
        #expect(throws: TinyASRError.self) { _ = try TinyASRModel(model: nowhere, vad: nowhere) }
    }
}
