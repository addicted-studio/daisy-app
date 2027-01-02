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

    @Test("«тудуист» is offered as Todoist, plain words near it aren't (Egor, 02.01)")
    func todoistInRussian() throws {
        let d = try Self.dictionary()
        func terms(_ text: String) -> [String] { d.candidates(in: text).map(\.term) }
        #expect(terms("Закинь это в тудуист на завтра.").contains("Todoist"))
        #expect(terms("Проверь задачи в тудуисте.").contains("Todoist"))
        for plain in ["Иди туда и посмотри.", "Он турист из Казани."] {
            #expect(!terms(plain).contains("Todoist"), "\(plain)")
        }
        // «ту-ду лист» is offered too, as "to-do list" is in English: there the model decides by the phrase.
        // Not yet run through the model in Russian (02.01).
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

    @Test("Ten more languages: same offers as the Python, on each one's held-out phrases (13.12)")
    func matchesPythonTenLanguages() throws {
        let lines = try String(contentsOf: Self.bloom.appendingPathComponent("fixtures/candidates-ml.jsonl"), encoding: .utf8)
            .split(separator: "\n")
        var dictionaries: [String: BloomCandidates] = [:]
        var mismatches: [String] = []
        for line in lines {
            let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let lang = row["lang"] as! String, text = row["text"] as! String
            if dictionaries[lang] == nil {
                let tsv = try String(contentsOf: Self.bloom.appendingPathComponent("ml/\(lang)/dict.tsv"), encoding: .utf8)
                let entries = tsv.split(separator: "\n").compactMap { line -> (spoken: String, written: String)? in
                    let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                    return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
                }
                dictionaries[lang] = BloomCandidates(entries: entries, script: .init(language: lang))
            }
            let want = (row["cands"] as! [[Any]]).map { ($0[0] as! String, $0[1] as! String, ($0[2] as! NSNumber).doubleValue) }
            let got = dictionaries[lang]!.candidates(in: text).map { ($0.span, $0.term, $0.score) }
            // Python orders equal scores as its set happened to: compare
            // what is above the last score whole, and the rest as a set
            // when the list wasn't cut at 6.
            let cut = want.count == 6 ? want.last!.2 : -1
            func key(_ c: (String, String, Double)) -> String { "\(c.0) → \(c.1) \(c.2)" }
            let a = Set(want.filter { $0.2 > cut }.map(key)), b = Set(got.filter { $0.2 > cut }.map(key))
            if a != b || want.count != got.count {
                mismatches.append("\(lang) \(text)\n  python: \(want.map(key))\n  swift:  \(got.map(key))")
            }
        }
        #expect(lines.count > 800)
        #expect(mismatches.isEmpty, "\(mismatches.count) differ:\n\(mismatches.prefix(6).joined(separator: "\n"))")
    }

    @Test("Romanized as PyICU did it, accents folded")
    func romanizeAndFold() {
        #expect(BloomCandidates.romanize("カーソル") == "kasoru")
        #expect(BloomCandidates.romanize("리니어") == "linieo")
        #expect(BloomCandidates.romanize("吉特哈布") == "ji te ha bu")
        #expect(BloomCandidates.fold("Їжак") == "Ижак")
        #expect(BloomCandidates.fold("Świnoujście Straße") == "Swinoujscie Straссe")
    }

    @Test("The span is bracketed where it first occurs, and replaced once")
    func markAndApply() {
        #expect(BloomCandidates.mark("Скинь в фигму и фигму", span: "фигму") == "Скинь в [фигму] и фигму")
        #expect(BloomCandidates.apply([("фигму", "Figma")], to: "Скинь в фигму", script: .alphabetic) == "Скинь в Figma")
        #expect(BloomCandidates.apply([("吉特哈布", "GitHub")], to: "吉特哈布今天好像又挂了", script: .chinese) == "GitHub今天好像又挂了")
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

    @Test("A swear word is never offered as a term (Egor, 14.12)")
    func swearWords() {
        #expect(BloomCandidates.holdsSwearWord("блять"))
        #expect(BloomCandidates.holdsSwearWord("Сейчас, блядь"))
        #expect(BloomCandidates.holdsSwearWord("нихуя"))
        #expect(BloomCandidates.holdsSwearWord("ЁБАНЫЙ"))
        #expect(!BloomCandidates.holdsSwearWord("клод"))
        #expect(!BloomCandidates.holdsSwearWord("хлебами"))
        #expect(!BloomCandidates.holdsSwearWord("сукно"))
        #expect(!BloomCandidates.holdsSwearWord("войско"))
        // What Bloom put in on 14.12, and the offer it came from.
        let d = BloomCandidates(entries: [("клод", "Claude")])
        let offers = d.candidates(in: "что-то там блять вообще").map(\.span)
        #expect(offers.contains("блять"))
        #expect(offers.filter { !BloomCandidates.holdsSwearWord($0) }.isEmpty)
    }

    @Test("«футер» and «бейджи» are never offered as a term (Egor, 15.12)")
    func plainWords() {
        #expect(BloomCandidates.holdsPlainWord("футер"))
        #expect(BloomCandidates.holdsPlainWord("о футере"))
        #expect(BloomCandidates.holdsPlainWord("Бейджи"))
        #expect(BloomCandidates.holdsPlainWord("бейджики"))
        #expect(!BloomCandidates.holdsPlainWord("Пиджей"))
        #expect(!BloomCandidates.holdsPlainWord("флаттер"))
        #expect(!BloomCandidates.holdsPlainWord("центре"))
        #expect(!BloomCandidates.holdsPlainWord("войско"))
        // What Bloom put in on 15.12, and the offers it came from:
        // «бейджи» has the very sound key of «пиджей».
        let d = BloomCandidates(entries: [("флаттер", "Flutter"), ("Flutter", "Flutter"), ("пиджей", "Pidgo")])
        let offers = d.candidates(in: "Вот и о футере оставим бейджи")
        #expect(offers.map(\.term).sorted() == ["Flutter", "Pidgo"])
        #expect(offers.filter { !BloomCandidates.isNeverATerm($0.span) }.isEmpty)
        // A term said as it is still comes.
        #expect(d.candidates(in: "Пишем на флаттере, в Пиджей").filter { !BloomCandidates.isNeverATerm($0.span) }
            .map(\.term).sorted() == ["Flutter", "Pidgo"])
    }

    @Test("«ума» is never offered as ЮMoney or Zoom (Egor, 15.12)")
    func mind() {
        // «ресерч» and its kin are plain words too (17.12).
        for span in ["по ресерче", "поресерчим", "присерчить", "рисёрч", "Research"] {
            #expect(BloomCandidates.holdsPlainWord(span), "\(span)")
        }
        #expect(!BloomCandidates.holdsPlainWord("на рецепции"))
        // «пипл» is people, not PayPal (17.12); PayPal said is PayPal.
        let pay = BloomCandidates(entries: [("пэйпал", "PayPal"), ("пейпал", "PayPal")])
        func payOffered(_ text: String) -> [String] {
            pay.candidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        let olPeople = "Да, типа, наверное, Олл Пипл, может быть, бизнес, Биллс."
        #expect(pay.candidates(in: olPeople).map(\.term).contains("PayPal"))
        #expect(payOffered(olPeople).isEmpty)
        #expect(payOffered("Для пиплов и пиплу").isEmpty)
        #expect(payOffered("Оплата через пейпал") == ["PayPal"])
        for span in ["ума и", "Ума не", "с ума", "ум", "уму", "умом", "уме"] {
            #expect(BloomCandidates.holdsPlainWord(span), "\(span)")
        }
        // Whole words only.
        for span in ["юмани", "сума", "умный", "Умань", "думаю"] {
            #expect(!BloomCandidates.holdsPlainWord(span), "\(span)")
        }
        let d = BloomCandidates(entries: [("юмани", "ЮMoney"), ("зум", "Zoom")])
        func offered(_ text: String) -> [String] {
            d.candidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        // What Bloom put in on 15.12, and the offer it came from.
        let said = "Так, давай вообще сначала доведем iOS приложение до ума и до релиза."
        #expect(d.candidates(in: said) == [.init(span: "ума и", term: "ЮMoney", score: 0.8)])
        #expect(offered(said).isEmpty)
        #expect(d.candidates(in: "Я схожу с ума").map(\.term) == ["Zoom"])
        #expect(offered("Я схожу с ума").isEmpty)
        #expect(offered("Ума не приложу").isEmpty)
        // Said as the name, the name still comes.
        #expect(offered("Оплата через юмани не прошла") == ["ЮMoney"])
        #expect(offered("Деньги пришли на юмоней") == ["ЮMoney"])
    }

    @Test("Offers that can't be right are dropped (Egor's live phrases, 15.12)")
    func sensible() {
        let d = BloomCandidates(entries: [
            ("пиджей", "Pidgo"), ("осно", "ОСНО"), ("пэ эс эн", "ПСН"), ("Кипиани", "Кипиани"),
            ("кей пи ай", "KPI"), ("эс эм эс", "SMS"), ("гит хаб", "GitHub"),
        ])
        func offered(_ text: String) -> [String] { d.sensibleCandidates(in: text).map(\.term) }
        // «Си Джей», letters spelled out, is no name.
        #expect(BloomCandidates.isSpelledOut("Си Джей"))
        #expect(!BloomCandidates.isSpelledOut("Джей"))
        #expect(!BloomCandidates.isSpelledOut("раз на"))
        #expect(d.candidates(in: "Си Джей это отдельный пост").map(\.term).contains("Pidgo"))
        #expect(!offered("Си Джей это отдельный пост").contains("Pidgo"))
        #expect(offered("напиши в пиджей") == ["Pidgo"])
        // «раз на» is two words, not «осно» said as one.
        #expect(d.candidates(in: "уже отдали в раз на проверку").map(\.term).contains("ОСНО"))
        #expect(!offered("уже отдали в раз на проверку").contains("ОСНО"))
        #expect(offered("перешли на осно") == ["ОСНО"])
        // Spelled letters still make an abbreviation; a term said in words still comes.
        #expect(offered("пришла эс эм эс").contains("SMS"))
        #expect(offered("лежит на гит хабе").contains("GitHub"))
        // «Псн» is ПСН; ОСНО beside it isn't.
        #expect(BloomCandidates.isAbbreviation("ОКВЭДы"))
        #expect(!BloomCandidates.isAbbreviation("Pidgo"))
        #expect(!BloomCandidates.isAbbreviation("ЮMoney"))
        let osno = d.sensibleCandidates(in: "Мы перешли с ОСНО на Псн в этом году.")
        #expect(osno.map(\.span) == ["Псн"])
        #expect(osno.map(\.term) == ["ПСН"])
        // A word written as a term stays that term.
        #expect(offered("Абашидзе и Кипиани прилетают в пятницу").isEmpty)
        #expect(d.sensibleCandidates(in: "Кипиай за квартал не выполнили.").map(\.term).sorted() == ["KPI", "Кипиани"])
    }

    @Test("«Апи» is API said as a word, «опыт» isn't (Egor, 15.12)")
    func abbreviationSaidAsAWord() {
        let d = BloomCandidates(entries: [("эй пи ай", "API"), ("эпл", "Apple"), ("Apple", "Apple"), ("ю ар эл", "URL")])
        let api = d.sensibleCandidates(in: "Апи отдает пятисотую ошибку.")
        #expect(api.first == .init(span: "Апи", term: "API", score: 1))
        #expect(d.candidates(in: "Апи отдает пятисотую ошибку.").map(\.term) == ["Apple"])
        #expect(d.sensibleCandidates(in: "Опыт показывает, что лучше выключить.").isEmpty)
        #expect(d.sensibleCandidates(in: "Скинь урл страницы").map(\.term) == ["URL"])
        #expect(d.sensibleCandidates(in: "Через API и апи").isEmpty)
    }

    @Test("«КПИ» is KPI in Russian capitals, «cogs» is COGS in small letters (19.12)")
    func abbreviationInOtherLetters() {
        let d = BloomCandidates(entries: [("кей пи ай", "KPI"), ("эс эм эс", "SMS"), ("пэ эс эн", "ПСН"), ("пэ тэ эс", "ПТС"),
                                          ("pptx", "PPTX"), ("cogs", "COGS"), ("eta", "ETA")])
        #expect(d.sensibleCandidates(in: "КПИ за квартал не выполнили.").first == .init(span: "КПИ", term: "KPI", score: 1))
        #expect(d.sensibleCandidates(in: "Код придет по СМС.").map(\.term) == ["SMS"])
        // A Russian abbreviation of the dictionary stays itself, and one that only looks like a Latin one too.
        #expect(d.spellingOffers(in: "Мы на ПСН с января.").isEmpty)
        #expect(d.spellingOffers(in: "Продавец привез ПТС на сделку.").isEmpty)
        #expect(d.spellingOffers(in: "Fix the cogs before the deadline.") == [.init(span: "cogs", term: "COGS", score: 1)])
        #expect(d.spellingOffers(in: "The new Cogs report").map(\.term) == ["COGS"])
        #expect(d.spellingOffers(in: "The COGS report and the cogs").isEmpty)
        #expect(d.spellingOffers(in: "The meta data").isEmpty)
    }

    @Test("«Карта» is a card unless after «в» or «из» (Egor, 15.12)")
    func kartoIsACard() {
        let d = BloomCandidates(entries: [("карто", "Karto"), ("картоу", "Karto")])
        func offered(_ text: String) -> [String] { d.sensibleCandidates(in: text).map(\.term) }
        #expect(d.candidates(in: "Карта не подходит. Попробуй другую.").map(\.term) == ["Karto"])
        #expect(offered("Карта не подходит. Попробуй другую.").isEmpty)
        #expect(offered("Карты не принимают") == [])
        #expect(offered("поставь задачу в карты") == ["Karto"])
        #expect(offered("забери из карты") == ["Karto"])
        #expect(offered("Карто открыт") == ["Karto"])
    }

    @Test("Once «Фейбл» is Fable, Bloom offers no Ripple for it (Egor, 18.12)")
    func fableNotRipple() {
        let brands = BrandCorrections.entries.flatMap { b in b.stems.map { ($0, b.latin) } }
        let d = BloomCandidates(entries: brands)
        let said = "А можешь сделать, чтобы все обучения происходили на модели Фейбл?"
        // Before the brand layer had Fable, the only name like it was
        // Ripple; now Fable is offered too, and sounds closer (1.0 to 0.75).
        let offers = d.sensibleCandidates(in: said)
        #expect(offers.first { $0.term == "Fable" }?.score == 1)
        #expect((offers.first { $0.term == "Ripple" }?.score ?? 0) < 1)
        let fixed = BrandCorrections.apply(to: said, userTriggers: []).text
        #expect(fixed == "А можешь сделать, чтобы все обучения происходили на модели Fable?")
        #expect(!d.sensibleCandidates(in: fixed).map(\.term).contains("Ripple"))
        #expect(d.sensibleCandidates(in: "купил рипл").first { $0.span == "рипл" }?.term == "Ripple")
    }

    @Test("«три» and «трек» stay, not Trello: everyday words are no term (Egor, 19.12)")
    func everydayWords() {
        let brands = BrandCorrections.entries.flatMap { b in b.stems.map { ($0, b.latin) } }
        let d = BloomCandidates(entries: brands + [("трелло", "Trello"), ("э дэ о", "ЭДО"), ("о о о", "ООО"),
                                                   ("и эн эн", "ИНН"), ("ворд", "Word"), ("зэ а о", "ЗАО")])
        func offered(_ text: String) -> [String] {
            d.sensibleCandidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        // What Bloom put in, from the dictation history of 14–19.12, and
        // the offer each came from. «А тут» itself draws no offer: the
        // word replaced on 19.12 was «три».
        #expect(d.candidates(in: "а тут").isEmpty)
        let said = [
            ("И давайте вычитаем, что мне кажется, а тут встречается три раза.", "три"),
            ("надо взять подход у телеграмма и делать в три колонки всегда от меню.", "три"),
            ("прежде чем ты будешь рендерить все три варианта видосов", "три"),
            ("Скорее всего, давай третья, которая архивная с карточками", "третья"),
            ("Так два рилса в триали русский, английский в Instagram.", "триали"),
            ("Давай напишем, что типа поста дропнул трек для ваших риэлсов.", "трек"),
            ("А я не могу без дистрибьюторов сейчас к посту прикрепить свой трек.", "трек"),
        ]
        for (text, span) in said {
            #expect(d.candidates(in: text).contains { $0.span == span && $0.term == "Trello" }, "\(text)")
            #expect(!offered(text).contains("Trello"), "\(text)")
        }
        // Trello said is still Trello, beside «три» too.
        #expect(offered("Закинь задачу в трелло.") == ["Trello"])
        #expect(offered("Посмотри доску в трело, там три карточки.") == ["Trello"])
        #expect(offered("Все трекеры и треки лежат в треллу").contains("Trello"))
        // Spans of everyday words only: one word, several, a hyphen.
        for span in ["три", "Три", "трёх", "третья", "третьего", "а то", "и там", "ну вот", "А тут", "как-то",
                     "в три", "это", "вот", "как", "давай", "по", "за", "все", "всё", "вообще", "могу", "пять"] {
            #expect(BloomCandidates.isOnlyEverydayWords(span), "\(span)")
            #expect(BloomCandidates.isNeverATerm(span), "\(span)")
        }
        // Any other word in the span, and it is offered as before.
        for span in ["три раза", "трелло", "трело", "эда", "и эн эн", "в трелло", "ворд", "карты", "мира",
                     "версии", "центре", "тимс", ""] {
            #expect(!BloomCandidates.isOnlyEverydayWords(span), "\(span)")
        }
        // Letters spelled out are an abbreviation though each is such a word.
        for span in ["о о о", "а о", "и о"] {
            #expect(!BloomCandidates.isOnlyEverydayWords(span), "\(span)")
        }
        #expect(offered("Пришли и эн эн и паспорт").contains("ИНН"))
        // «это» is not ЭДО, «вот» not Word; «эда» and «ворд» are.
        #expect(d.candidates(in: "Подойдет ли это название, вот так").map(\.term).sorted() == ["Word", "ЭДО"])
        #expect(offered("Подойдет ли это название, вот так").isEmpty)
        #expect(offered("Подпиши через эда") == ["ЭДО"])
        #expect(offered("Открой файл в ворде").contains("Word"))
        // «трек» and «триал» are plain words, in their cases; «трелло» isn't.
        for span in ["трек", "Трека", "треки", "трекер", "триал", "триали"] {
            #expect(BloomCandidates.holdsPlainWord(span), "\(span)")
        }
        #expect(!BloomCandidates.holdsPlainWord("трелло"))
        #expect(!BloomCandidates.holdsPlainWord("три"))
    }

    @Test("Bloom offers no Reddit for RedNote, however it was heard (Egor, 19.12)")
    func redNoteNotReddit() {
        let brands = BrandCorrections.entries.flatMap { b in b.stems.map { ($0, b.latin) } }
        let d = BloomCandidates(entries: brands + [("реддит", "Reddit")])
        func offered(_ text: String) -> [String] {
            d.sensibleCandidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        for said in ["Слушай давай ебанем в редноут какой-нибудь.", "подготовим пост для Реднот в тренд си джей",
                     "Кстати, в редноте из этого как будто бы рилсы делают", "потому что red нот сам их рисует",
                     "Так теперь давай в Ред Ноут выкладываем похожий рилс"] {
            #expect(!offered(said).contains("Reddit"), "\(said)")
            let fixed = BrandCorrections.apply(to: said, userTriggers: []).text
            #expect(fixed.contains("RedNote"), "\(fixed)")
            #expect(!offered(fixed).contains("Reddit"), "\(fixed)")
            #expect(!offered(fixed).contains("RedNote"), "\(fixed)")
        }
        // Reddit said is Reddit; plain words draw no RedNote.
        #expect(offered("почитай на редит").contains("Reddit"))
        for plain in ["запиши в блокноте", "сделали ремонт", "это бывает редко", "открой ноутбук"] {
            #expect(!offered(plain).contains("RedNote"), "\(plain)")
        }
    }

    @Test("«демо» stays, not Teams (Egor, 22.12)")
    func demoNotTeams() {
        let brands = BrandCorrections.entries.flatMap { b in b.stems.map { ($0, b.latin) } }
        let d = BloomCandidates(entries: brands + [("тимс", "Teams")])
        func offered(_ text: String) -> [String] {
            d.sensibleCandidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        let said = "Про демо изучи для начала наш сайт. У нас же есть там уже кнопка, типа, зарезервировать демо."
        #expect(d.candidates(in: said).contains { $0.span == "демо" && $0.term == "Teams" })
        #expect(!offered(said).contains("Teams"))
        #expect(!offered("Сними демо-ролик для главной").contains("Teams"))
        #expect(offered("Созвон будет в тимсе").contains("Teams"))
        for span in ["демо", "Демо", "демо и", "демо-ролик"] {
            #expect(BloomCandidates.holdsPlainWord(span), "\(span)")
        }
        for span in ["демон", "демонтаж", "демократия", "тимс"] {
            #expect(!BloomCandidates.holdsPlainWord(span), "\(span)")
        }
    }

    @Test("«хиро» stays, not Jira (Egor, 23.12)")
    func heroNotJira() {
        let brands = BrandCorrections.entries.flatMap { b in b.stems.map { ($0, b.latin) } }
        let d = BloomCandidates(entries: brands + [("джира", "Jira")])
        func offered(_ text: String) -> [String] {
            d.sensibleCandidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        for said in ["Давай подумаем, как можно написать информацию в хиро на главный сайт.",
                     "Поменяй заголовок в хира и добавь кнопку.", "Текст для Hero я пришлю вечером.",
                     "Хиро-секция на главной выглядит пусто."] {
            #expect(!offered(said).contains("Jira"), "\(said)")
        }
        // The real one is still offered and still spelled.
        #expect(offered("Заведи задачу в жире про главный сайт").contains("Jira"))
        #expect(BrandCorrections.apply(to: "Заведи задачу в джире, а не в хиро.", userTriggers: []).text == "Заведи задачу в Jira, а не в хиро.")
        #expect(BrandCorrections.apply(to: "Широ спит", userTriggers: []).text == "Shiro спит")
        for span in ["хиро", "Хиро", "в хиро на", "хиро-секция", "хира", "Hero"] {
            #expect(BloomCandidates.holdsPlainWord(span), "\(span)")
        }
        for span in ["хирург", "Хиросима", "широ", "джира", "жира", "heroku"] {
            #expect(!BloomCandidates.holdsPlainWord(span), "\(span)")
        }
        // The polish may not put a name in its place.
        let heard = "Напиши информацию в хиро на главный сайт."
        #expect(DictationCleanup.keepingHeardWords("Напиши информацию в Jira на главный сайт.", input: heard,
                                                   terms: [(written: "Jira", spoken: ["джира"])]) == heard)
        #expect(BloomCandidates.spokenPlainTerms.contains("хиро"))
    }

    @Test("«Cloud» is not iCloud without its «ай»; Claude stays an offer (Egor, 23.12)")
    func smallINameNeedsItsSound() {
        let d = BloomCandidates(entries: [("клод", "Claude"), ("айклауд", "iCloud"), ("айфон", "iPhone"),
                                          ("ай ос", "iOS"), ("клаудфлер", "Cloudflare")])
        func offered(_ text: String) -> [String] {
            d.sensibleCandidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        // What the cloud service wrote for «клод»: by sound both names are as near.
        let heard = "Занеси это куда-нибудь, вообще в память, в правила общие для Cloud, что карта у нас источник правды."
        let bySound = d.candidates(in: heard)
        #expect(bySound.first { $0.term == "iCloud" }?.score == bySound.first { $0.term == "Claude" }?.score)
        #expect(offered(heard) == ["Claude"])
        #expect(!offered("В правила и Cloud, и в память.").contains("iCloud"))
        #expect(!offered("Клауд у них свой.").contains("iCloud"))
        #expect(!offered("Купил новый фон для стола.").contains("iPhone"))
        // Said with its «ай», the name comes as before.
        #expect(offered("Фотки лежат в айклауде.").contains("iCloud"))
        #expect(offered("Сделать свой собственный Ай клауд.").contains("iCloud"))
        #expect(offered("Включи синхронизацию с icloud.").contains("iCloud"))
        #expect(offered("Вышла новая ай ос.").contains("iOS"))
        #expect(offered("Купил новый айфон.").contains("iPhone"))
        #expect(BloomCandidates.startsWithSmallI("iMessage"))
        #expect(!BloomCandidates.startsWithSmallI("is"))
        #expect(!BloomCandidates.startsWithSmallI("Intel"))
    }

    @Test("«версию» stays, not Vercel (Egor, 23.12)")
    func versionNotVercel() {
        let brands = BrandCorrections.entries.flatMap { b in b.stems.map { ($0, b.latin) } }
        let d = BloomCandidates(entries: brands + [("версель", "Vercel")])
        func offered(_ text: String) -> [String] {
            d.sensibleCandidates(in: text).filter { !BloomCandidates.isNeverATerm($0.span) }.map(\.term)
        }
        let said = "Так, давай версию с китайскими субтитрами и версию с английскими."
        #expect(d.candidates(in: said).contains { $0.span == "версию" && $0.term == "Vercel" })
        #expect(!offered(said).contains("Vercel"))
        for plain in ["Новую версию выложили.", "В русской версии надо в две строки.", "Удали архивные версии.",
                      "Что с мобильной версией?", "Пятьдесят версий одного и того же."] {
            #expect(!offered(plain).contains("Vercel"), "\(plain)")
        }
        // The service itself, as a recogniser writes it when Daisy's brand rules didn't catch it.
        #expect(offered("Задеплой на версель").contains("Vercel"))
        #expect(offered("Посмотри логи в верселе").contains("Vercel"))
        #expect(offered("Зайди на сайт версел").contains("Vercel"))
        #expect(BrandCorrections.apply(to: "Задеплой на версел, логи в верселе.", userTriggers: []).text
                == "Задеплой на Vercel, логи в Vercel.")
        for span in ["версию", "Версия", "версий", "версионность"] {
            #expect(BloomCandidates.holdsPlainWord(span), "\(span)")
        }
        for span in ["версель", "верселе", "версел", "инверсию"] {
            #expect(!BloomCandidates.holdsPlainWord(span), "\(span)")
        }
    }
}
