// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  BloomLoanwordsTests.swift
//  DaisyCoreTests
//
//  The loanwords Bloom leaves alone (BloomLoanwords.swift, 24.12.2026).
//

import Foundation
import Testing
@testable import DaisyCore

@Suite("Bloom loanwords")
struct BloomLoanwordsTests {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Daisy/Resources")

    @Test("A loanword in any of its forms is one, a Russian word that starts like it is not")
    func forms() {
        for word in ["скоуп", "Скоупа", "лендинга", "вайб", "кейсах", "лайки", "пикселям", "макапы", "айтемы",
                     "задеплоил", "запушили", "отревьюили", "апрувнул", "почекать", "тасок", "кастомный",
                     "экспортируй", "README", "деплоя", "пейвол", "изи", "тестов"] {
            #expect(BloomCandidates.isLoanword(word), "\(word)")
        }
        for word in ["поставь", "пушистый", "чекист", "сумку", "пару", "хотел", "багиня", "кейсик", "пушинка",
                     "джира", "фигме", "зумом", "версель", "тест", "пост", "клик", "ноут", "окей"] {
            #expect(!BloomCandidates.isLoanword(word), "\(word)")
        }
    }

    @Test("What Bloom wrote on 24.12.2026 is no longer offered, and the terms said are")
    func offers() {
        let d = BloomCandidates(entries: [("скайп", "Skype"), ("нинтендо", "Nintendo"), ("фейбл", "Fable"),
                                          ("два гис", "2ГИС"), ("эксель", "Excel"), ("джира", "Jira")])
        func offered(_ text: String) -> [String] {
            d.sensibleCandidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        #expect(offered("Это не наш скоуп, пусть решает продакт.").isEmpty)
        #expect(offered("Лиды приходят с лендинга, но конверсия низкая.").isEmpty)
        #expect(offered("У него сегодня плохой вайб.").isEmpty)
        #expect(offered("Созвонимся в скайбе.") == ["Skype"])
        #expect(offered("Таблицу открой в экселе.") == ["Excel"])
    }

    @Test("No loanword is a word of a term's spoken form in the built-in dictionaries")
    func dictionaries() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.resources.path)
            .filter { $0.hasPrefix("bloom-dict") && $0.hasSuffix(".tsv") }
        #expect(files.count >= 12)
        for file in files {
            let text = try String(contentsOf: Self.resources.appendingPathComponent(file), encoding: .utf8)
            for line in text.split(separator: "\n") {
                for word in line.split(whereSeparator: { !($0.isLetter || $0.isNumber) }) {
                    #expect(!BloomCandidates.isLoanword(String(word)), "\(word) in \(file)")
                }
            }
        }
    }
}
