// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md

import Foundation
import Testing
@testable import DaisyCore

@Suite("LatinLoanwords: a loanword said in Russian, written in English (24.12.2026)")
struct LatinLoanwordsTests {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Daisy/Resources")

    @Test("The word comes back as it was said", arguments: [
        // The shapes the cloud stream wrote on 24.12.2026.
        ("Пока не чини, запиши это в backlog.", "Пока не чини, запиши это в бэклог."),
        ("Сюда надо ещё title добавить.", "Сюда надо ещё тайтл добавить."),
        ("Картинка в Hero сейчас слишком мелкая.", "Картинка в хиро сейчас слишком мелкая."),
        ("Ну да, Travel, наверное, тоже годится.", "Ну да, трэвел, наверное, тоже годится."),
        ("Оставим там простой и понятный placeholder.", "Оставим там простой и понятный плейсхолдер."),
        ("Сделаем не кнопкой, а как такой Tooltip с текстом.", "Сделаем не кнопкой, а как такой тултип с текстом."),
        ("С проверкой вроде всё good.", "С проверкой вроде всё гуд."),
        ("Был заголовок: «Делаем живые digital продукты».", "Был заголовок: «Делаем живые диджитал продукты»."),
        // A capital at the start of a sentence stays one; an ending stays.
        ("Tooltip тоже нужен. Dashboard потом.\nА в dashboardе пусто.", "Тултип тоже нужен. Dashboard потом.\nА в дашборде пусто."),
        ("Поправь title и placeholder в этой форме.", "Поправь тайтл и плейсхолдер в этой форме."),
        ("Слово «backlog» не трогай, а сам backlog почисти.", "Слово «backlog» не трогай, а сам бэклог почисти."),
    ])
    func comes(heard: String, written: String) {
        #expect(LatinLoanwords.apply(to: heard).text == written)
        #expect(LatinLoanwords.apply(to: written).fixes == 0)
    }

    @Test("English said on purpose, a name and another language stay", arguments: [
        // Another English word in the sentence.
        "Сделай review этого pull request.",
        "Давай сделаем landing page и новый hero.",
        "Положи title в index.html и проверь.",
        "Посмотри, что там в title.png и в hero-image.",
        // A name of something on the screen or in the code.
        "Нажми кнопку Submit и открой вкладку Preview.",
        "В поле title ничего не пиши.",
        "PayWall показываем после третьего экрана.",
        "Положи это в README на следующий квартал.",
        "Мы будем платить за API или поставим свою модель?",
        // The product of the built-in dictionary keeps its capital.
        "Заведи задачу в Backlog и в Jira.",
        // Words that are written in English anyway.
        "Пришли мне это на email, пожалуйста.",
        "Перейди на ветку main и собери под iOS.",
        // Words of git and of the code.
        "Сделай commit и push в эту ветку.",
        "Собери Release и проверь на телефоне.",
        // Not Russian, or hardly any Russian around.
        "Please update the backlog today.",
        "Занеси це в backlog, будь ласка, і зроби title.",
        "Backlog готов.",
        "Запази това в backlog, ще го видя, когато съм свободен.",
    ])
    func stays(text: String) {
        #expect(LatinLoanwords.apply(to: text).text == text)
    }

    @Test("A word of the person's vocabulary is theirs")
    func vocabulary() {
        let rules = [DictationReplacement(from: "хиро секшн", to: "Hero Section"),
                     DictationReplacement(from: "тревел", to: "Travel")]
        let owned = DictationRules.ownedWords(rules)
        #expect(LatinLoanwords.apply(to: "Картинка в Hero сейчас мелкая.", userOwned: owned).fixes == 0)
        #expect(LatinLoanwords.apply(to: "Ну да, Travel тоже годится сюда.", userOwned: owned).fixes == 0)
        #expect(LatinLoanwords.apply(to: "Запиши это в backlog на потом.", userOwned: owned).text
                == "Запиши это в бэклог на потом.")
    }

    @Test("Every word it writes is one Bloom leaves alone")
    func bloomLeavesThem() {
        #expect(LatinLoanwords.table.count >= 300)
        for (english, russian) in LatinLoanwords.table {
            #expect(BloomCandidates.holdsPlainWord(russian), "\(english) → \(russian)")
            #expect(english == english.lowercased() && english.allSatisfy { $0.isASCII && $0.isLetter }, "\(english)")
        }
    }

    @Test("No English word of the list is a term of the built-in dictionaries or a brand")
    func dictionaries() throws {
        var terms = Set(BrandCorrections.entries.map { $0.latin.lowercased() })
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.resources.path)
            .filter { $0.hasPrefix("bloom-dict") && $0.hasSuffix(".tsv") }
        #expect(files.count >= 12)
        for file in files {
            let text = try String(contentsOf: Self.resources.appendingPathComponent(file), encoding: .utf8)
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                if parts.count == 2 { terms.insert(parts[1].lowercased()) }
            }
        }
        for english in LatinLoanwords.table.keys where !LatinLoanwords.alsoProducts.contains(english) {
            #expect(!terms.contains(english), "\(english)")
        }
    }
}
