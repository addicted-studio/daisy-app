// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  BloomCandidatesTests.swift
//  DaisyCoreTests
//
//  Bloom was trained on the offers scripts/bloom/candidates.py makes; the
//  app must make the same ones. scripts/bloom/fixtures/candidates.jsonl
//  holds what the Python offered for 135 phrases (the two synthetic
//  benches after Daisy's rules, Egor's 50 live phrases of 09.12, and a few
//  made for the case endings) over scripts/bloom/bloom-dict.tsv.
//

import Foundation
import Testing
@testable import DaisyCore

@Suite("Bloom candidates")
struct BloomCandidatesTests {

    private static let bloom = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts/bloom")

    private static func dictionary(_ file: String = "bloom-dict.tsv") throws -> BloomCandidates {
        let text = try String(contentsOf: bloom.appendingPathComponent(file), encoding: .utf8)
        let entries = text.split(separator: "\n").compactMap { line -> (spoken: String, written: String)? in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
        }
        return BloomCandidates(entries: entries)
    }

    @Test("Same offers as the Python Bloom was trained with")
    func matchesPython() throws {
        let d = try Self.dictionary()
        let lines = try String(contentsOf: Self.bloom.appendingPathComponent("fixtures/candidates.jsonl"), encoding: .utf8)
            .split(separator: "\n")
        #expect(lines.count == 135)
        var mismatches: [String] = []
        for line in lines {
            let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let text = row["text"] as! String
            let want = (row["cands"] as! [[Any]]).map { "\($0[0] as! String) → \($0[1] as! String)" }
            let got = d.candidates(in: text).map { "\($0.span) → \($0.term)" }
            if got != want { mismatches.append("\(text)\n  python: \(want)\n  swift:  \(got)") }
        }
        #expect(mismatches.isEmpty, "\(mismatches.count) differ:\n\(mismatches.prefix(5).joined(separator: "\n"))")
    }

    @Test("English: same offers as the Python, on the 152 phrases of the English bench")
    func matchesPythonEnglish() throws {
        let d = try Self.dictionary("bloom-dict-en.tsv")
        let lines = try String(contentsOf: Self.bloom.appendingPathComponent("fixtures/candidates-en.jsonl"), encoding: .utf8)
            .split(separator: "\n")
        var mismatches: [String] = []
        for line in lines {
            let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let text = row["text"] as! String
            let want = (row["cands"] as! [[Any]]).map { "\($0[0] as! String) → \($0[1] as! String)" }
            let got = d.candidates(in: text).map { "\($0.span) → \($0.term)" }
            if got != want { mismatches.append("\(text)\n  python: \(want)\n  swift:  \(got)") }
        }
        #expect(lines.count == 152)
        #expect(mismatches.isEmpty, "\(mismatches.count) differ:\n\(mismatches.prefix(6).joined(separator: "\n"))")
    }

    @Test("Keeps the same part of the model's answer as merge.py")
    func mergeMatchesPython() throws {
        let d = try Self.dictionary()
        let lines = try String(contentsOf: Self.bloom.appendingPathComponent("fixtures/merge.jsonl"), encoding: .utf8)
            .split(separator: "\n")
        var mismatches: [String] = []
        for line in lines {
            let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: String]
            let input = row["input"]!
            let got = BloomCandidates.merge(input: input, answer: row["answer"]!, candidates: d.candidates(in: input))
            if got != row["want"]! { mismatches.append("\(input)\n  python: \(row["want"]!)\n  swift:  \(got)") }
        }
        #expect(lines.count == 55)
        #expect(mismatches.isEmpty, "\(mismatches.count) differ:\n\(mismatches.prefix(5).joined(separator: "\n"))")
    }

    @Test("A word eaten or added goes back; a candidate stays")
    func merge() {
        let c = [BloomCandidates.Candidate(span: "фигму", term: "Figma", score: 1)]
        #expect(BloomCandidates.merge(input: "Скинь в фигму", answer: "Скинь в Figma", candidates: c) == "Скинь в Figma")
        #expect(BloomCandidates.merge(input: "Хром на ручках двери об лес за зиму", answer: "Хром на ручках двери, за зиму", candidates: [])
                == "Хром на ручках двери об лес, за зиму")
        #expect(BloomCandidates.merge(input: "Скинь в фигму", answer: "Скинь, пожалуйста, в Figma", candidates: c) == "Скинь в фигму")
        #expect(BloomCandidates.merge(input: "Мы на ОСНО", answer: "Мы на ОСН", candidates: []) == "Мы на ОСНО")
    }

    @Test("A name keeps the case ending said; a letter-spelled abbreviation doesn't get one")
    func endings() {
        let d = BloomCandidates(entries: [("горбунов", "Горбунов"), ("оквэд", "ОКВЭД"), ("ка бэ ка", "КБК"), ("мрот", "МРОТ")])
        #expect(d.candidates(in: "Скинь окведы").map(\.term) == ["ОКВЭДы"])
        #expect(d.candidates(in: "Зарплата не ниже мрота").map(\.term) == ["МРОТа"])
        #expect(d.candidates(in: "Нужен кбэка").map(\.term) == ["КБК"])
        #expect(d.candidates(in: "Передай Горбунову, что всё").isEmpty)
    }

    @Test("Sound key")
    func key() {
        #expect(String(BloomCandidates.key("ИНН")) == String(BloomCandidates.key("и эн эн")))
        #expect(String(BloomCandidates.key("Figma")) == String(BloomCandidates.key("фигма")))
    }
}
