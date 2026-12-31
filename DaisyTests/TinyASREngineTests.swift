// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  TinyASREngineTests.swift
//  DaisyTests
//
//  «Light» (31.12.2026): which language a dictation is heard in, and how
//  its downloaded archives become the files the library reads. The
//  recognizer itself is tested in Packages/DaisyTinyASR.
//

import DaisyTinyASR
import Foundation
import Testing
import zlib
@testable import Daisy

struct TinyASREngineTests {
    @Test func aPinnedLanguageIsTheOneHeard() {
        #expect(TinyASREngine.language(pinned: "ru", preferred: ["en-US"]) == "ru")
        #expect(TinyASREngine.language(pinned: "zh-Hant", preferred: ["en-US"]) == "zh-Hant")
        #expect(TinyASREngine.language(pinned: "pt", preferred: ["ru-RU"]) == "pt")
    }

    @Test func onAutoTheMacsLanguageIsHeard() {
        #expect(TinyASREngine.language(pinned: "auto", preferred: ["ru-RU", "en-US"]) == "ru")
        #expect(TinyASREngine.language(pinned: "", preferred: ["en-GB", "ru-RU"]) == "en")
        // A Mac in a language with no pack: the next one that has, then English.
        #expect(TinyASREngine.language(pinned: "auto", preferred: ["tr-TR", "de-DE"]) == "de")
        #expect(TinyASREngine.language(pinned: "auto", preferred: ["tr-TR"]) == "en")
    }

    @Test func everyLanguageDaisyOffersHasAPack() {
        for locale in Transcriber.availableLocales where locale.id != "auto" {
            #expect(TinyASRPackage.package(for: locale.id) != nil, "\(locale.id)")
            #expect(TinyASREngine.language(pinned: locale.id, preferred: []) == locale.id, "\(locale.id)")
        }
    }

    @Test func lightsTextSaysNothingAboutTheLanguageSpoken() throws {
        let suite = "tinyasr-memory-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = DictationLanguageMemory(defaults: defaults)
        memory.record(text: "Это длинная русская фраза, сказанная в диктовку вслух", engine: DictationEngine.tinyasr.rawValue)
        #expect(memory.last == nil)
    }

    // MARK: Files

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-store-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("models"), withIntermediateDirectories: true)
        return url
    }

    private func gzip(_ text: String, to url: URL) {
        let file = gzopen(url.path, "wb")
        let data = Data(text.utf8)
        data.withUnsafeBytes { _ = gzwrite(file, $0.baseAddress, UInt32($0.count)) }
        gzclose(file)
    }

    @Test func fetchedArchivesAreUnpackedAndThenGo() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = TinyASRPackage.frDe
        #expect(!TinyASRStore.isInstalled(package, in: folder))
        gzip("model", to: folder.appendingPathComponent(package.archivePath))
        gzip("vad", to: folder.appendingPathComponent(TinyASRPackage.vadArchivePath))
        try TinyASRStore.unpackFetched(package, in: folder)
        #expect(TinyASRStore.isInstalled(package, in: folder))
        #expect(try String(contentsOf: #require(TinyASRStore.modelURL(package, in: folder)), encoding: .utf8) == "model")
        #expect(try String(contentsOf: #require(TinyASRStore.vadURL(in: folder)), encoding: .utf8) == "vad")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(package.archivePath).path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(TinyASRPackage.vadArchivePath).path))
        #expect(TinyASRStore.bytesOnDisk(in: folder) == 8)
        // Another pack isn't there because this one is.
        #expect(!TinyASRStore.isInstalled(.ja, in: folder))
    }

    /// A second language: its pack comes alone, the VAD is already unpacked.
    @Test func aSecondPackReusesTheVAD() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        gzip("model", to: folder.appendingPathComponent(TinyASRPackage.frDe.archivePath))
        gzip("vad", to: folder.appendingPathComponent(TinyASRPackage.vadArchivePath))
        try TinyASRStore.unpackFetched(.frDe, in: folder)
        gzip("ja", to: folder.appendingPathComponent(TinyASRPackage.ja.archivePath))
        try TinyASRStore.unpackFetched(.ja, in: folder)
        #expect(TinyASRStore.isInstalled(.ja, in: folder))
        #expect(TinyASRStore.isInstalled(.frDe, in: folder))
    }

    @Test func aPackWithoutItsArchiveIsNotInstalled() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        gzip("vad", to: folder.appendingPathComponent(TinyASRPackage.vadArchivePath))
        #expect(throws: MacModelHosting.Failure.self) { try TinyASRStore.unpackFetched(.ko, in: folder) }
        #expect(!TinyASRStore.isInstalled(.ko, in: folder))
        // The VAD's archive waits for the next try.
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(TinyASRPackage.vadArchivePath).path))
    }
}
