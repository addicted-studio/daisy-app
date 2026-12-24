// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SpokenAbbreviationsTests.swift
//  DaisyCoreTests
//
//  Egor, 30.11.2026: «Мне надо заполнить ИНН и ОГРНИП» was pasted as
//  «Мне надо заполнить НН и Огорниб».
//
//  Three things are held here. That the forms recognisers really wrote
//  come out as abbreviations: the lines marked «Parakeet» and «Whisper»
//  are what the two engines returned for 32 clips of the Milena voice on
//  that day, not guesses. That an ordinary word is never capitalised: a
//  wrong «ИНН» in a letter is worse than a missed one. And that the table
//  stays sound as it grows: no form claimed by two entries, none that is
//  a word people say.
//

import Foundation
import Testing
@testable import DaisyCore

@Suite("Spoken abbreviations")
struct SpokenAbbreviationsTests {

    private func fixed(_ text: String, owned: Set<String> = []) -> String {
        SpokenAbbreviations.apply(to: text, userOwned: owned).text
    }

    // MARK: - What was reported

    @Test("Egor's dictation comes out as he said it")
    func egorsSentence() {
        let result = SpokenAbbreviations.apply(to: "Мне надо заполнить НН и Огорниб")
        #expect(result.text == "Мне надо заполнить ИНН и ОГРНИП")
        #expect(result.fixes == 2)
    }

    /// 24.12.2026, the cloud stream told no names, on «Мы перешли с ОСНО на
    /// ПСН в этом году».
    @Test("ОСНО written in Latin letters by the cloud stream")
    func osnoInLatinLetters() {
        #expect(fixed("Мы перешли с OSNO на PSN в этом году.").hasPrefix("Мы перешли с ОСНО на "))
        #expect(fixed("Мы на Osno с прошлого года") == "Мы на ОСНО с прошлого года")
        // Not inside another word.
        #expect(fixed("Компания Osnova открылась") == "Компания Osnova открылась")
    }

    @Test("What Parakeet wrote for the clips", arguments: [
        ("Мне надо заполнить ИННОГРН ИП.", "Мне надо заполнить ИНН ОГРНИП."),
        ("В договоре нужно указать АГРН компания.", "В договоре нужно указать ОГРН компания."),
        ("Укажите Кпп и Б и К банка.", "Укажите КПП и Б и К банка."),
        ("Я на усн 6%, а раньше был на осна.", "Я на УСН 6%, а раньше был на осна."),
        ("Мрот вырос, а НПД остался прежним.", "МРОТ вырос, а НПД остался прежним."),
        ("Проверь, КБ КОКТМО в платежке.", "Проверь, КБК ОКТМО в платежке."),
        ("Это Пао или Ао, а может Зао?", "Это ПАО или АО, а может ЗАО?"),
    ])
    func parakeetOutput(heard: String, expected: String) {
        #expect(fixed(heard) == expected)
    }

    @Test("What Whisper wrote for the clips", arguments: [
        ("Мне надо заполнить ИННОГРНИП.", "Мне надо заполнить ИНН ОГРНИП."),
        ("Проверь КБКО КТМО в платежке.", "Проверь КБК ОКТМО в платежке."),
        ("Нужно добавить новый оквыд.", "Нужно добавить новый ОКВЭД."),
        ("Закажи выписку из Егриул и Егрип.", "Закажи выписку из ЕГРЮЛ и ЕГРИП."),
    ])
    func whisperOutput(heard: String, expected: String) {
        #expect(fixed(heard) == expected)
    }

    /// What the engines got right is not touched, and what they turned
    /// into ordinary words is not guessed at.
    @Test("Right and hopeless lines stay as they are", arguments: [
        "Пришлите, пожалуйста, ваш ИНН номер счета.",
        "Сумма указана без НДС.",
        "Я зарегистрировал ИП в прошлом году.",
        "Договор заключен с ООО Ромашка.",
        "Мы удерживаем НДФЛ 13%.",
        "Для заявления нужен снился паспорт.",
        "Сумма указана без индекс.",
        "Нужно добавить новый опыт.",
        "Укажите капе по биг банка.",
        "Напиши фьюс Ньюс.",
        // «О» opens a sentence here: it may as well be «о».
        "Расчетный счет и корчет указаны в реквизитах. О ГРН тоже.",
    ])
    func leftAlone(line: String) {
        let result = SpokenAbbreviations.apply(to: line)
        #expect(result.text == line)
        #expect(result.fixes == 0)
    }

    // MARK: - Every entry

    @Test("Each abbreviation in a sentence, in small letters and with a capital")
    func everyEntryFromItsOwnLetters() {
        for entry in SpokenAbbreviations.entries where entry.written != "ООО" {
            let lower = entry.written.lowercased()
            #expect(fixed("Пришли мне \(lower), пожалуйста") == "Пришли мне \(entry.written), пожалуйста")
            #expect(fixed("\(lower.capitalized) уже в письме.") == "\(entry.written) уже в письме.")
            #expect(fixed("Вот \(entry.written).") == "Вот \(entry.written).")
        }
    }

    @Test("Letter names, together, apart and with hyphens", arguments: [
        ("мой иэнэн", "мой ИНН"),
        ("мой и эн эн", "мой ИНН"),
        ("мой и-эн-эн", "мой ИНН"),
        ("ка пэ пэ и бик", "КПП и БИК"),
        ("капэпэ, ка-пэ-пэ", "КПП, КПП"),
        ("о гэ эр эн и о-гэ-эр-эн-и-пэ", "ОГРН и ОГРНИП"),
        ("огээрэн, огэрэн, огээрэнипэ, огрнип", "ОГРН, ОГРН, ОГРНИП, ОГРНИП"),
        ("эндээс двадцать процентов, эн дэ эс", "НДС двадцать процентов, НДС"),
        ("эндээфэл и эндээфэль", "НДФЛ и НДФЛ"),
        ("ипэ, и-пэ, мой ип", "ИП, ИП, мой ИП"),
        ("уэсэн, у эс эн", "УСН, УСН"),
        ("фээнэс, эфэнэс, пэфээр, эсэфэр, эмфэцэ", "ФНС, ФНС, ПФР, СФР, МФЦ"),
        ("тэзэ и капэ, вээнжэ, пэтээс", "ТЗ и КП, ВНЖ, ПТС"),
        ("И Н Н и Б И К, а также О Г Р Н", "ИНН и БИК, а также ОГРН"),
    ])
    func spelledAloud(heard: String, expected: String) {
        #expect(fixed(heard) == expected)
    }

    @Test("A row of them, each with a capital, is no name")
    func rowOfTitlecase() {
        #expect(fixed("укажи Инн Кпп Бик Снилс Огрн Окпо Ндс") == "укажи ИНН КПП БИК СНИЛС ОГРН ОКПО НДС")
        #expect(fixed("Инн Кпп Бик Снилс Огрн Окпо") == "ИНН КПП БИК СНИЛС ОГРН ОКПО")
    }

    @Test("A word-like abbreviation keeps its case ending", arguments: [
        ("снилса нет", "СНИЛСа нет"),
        ("по оквэду", "по ОКВЭДу"),
        ("бики банков", "БИКи банков"),
        ("ниже мрота", "ниже МРОТа"),
        ("в загсе", "в ЗАГСе"),
        ("по госту", "по ГОСТу"),
        ("выписка из егрюла", "выписка из ЕГРЮЛа"),
    ])
    func caseEndings(heard: String, expected: String) {
        #expect(fixed(heard) == expected)
    }

    // MARK: - Ordinary words

    @Test("Ordinary words and names are not abbreviations", arguments: [
        "Инна сказала, что Бикбаев не придёт",
        "Типичный принцип: ипотека, ипподром, иннополис",
        "Ооо, как красиво! ооо да",
        "А о чём ты? И п. 5 договора",
        "О госте мы позаботимся, гости приедут в пять",
        "По этой тезе вопросов нет, кэп",
        "и не не хочу",
        "у сна нет цены, усни",
        "Аня и Оля, как по нотам",
        "НЕТ, НЕ НАДО, Я СКАЗАЛ",
        "Он из МГУ, она из ЦСКА",
        "инн1234 и ндс20",
        "к п. 3, и т. д., и т. п.",
        "мы забронировали Парк Инн на Невском, а потом Холидей Инн",
        "В отеле «Парк Инн» нет мест, остановились в Парк-Инн",
        "забронировали отель, Парк Инн на Невском (Парк Инн)",
        "сайт налог.рф и почта ип@почта.рф",
        "пиши на ип-иванов@почта.рф, сайт гост-р.рф, сайт.рф/инн, https://nalog.ru/инн",
        "зайди на авто24.рф и мфц77.рф",
        // A longer spelling is not a shorter abbreviation and a letter.
        "ка пэ дэ, ка-пэ-дэ, эф эс эс пэ, пэ тэ эс эр, ка пэ э",
    ])
    func ordinaryWords(line: String) {
        #expect(fixed(line) == line)
    }

    @Test("Other languages in Cyrillic are not Russian", arguments: [
        "великий бик і маленький гост",
        "він каже, що інн не потрібен",
        "имаме гост, път към ао",
        "ён ведае, што гэта ўсё бик",
        "мой ип је овде",
    ])
    func otherLanguages(line: String) {
        #expect(fixed(line) == line)
    }

    @Test("Russian with a hard sign is still Russian")
    func hardSign() {
        #expect(fixed("объём по инн, подъезд у ип, съел кпп") == "объём по ИНН, подъезд у ИП, съел КПП")
        #expect(fixed("Газета «Коммерсантъ» пишет про ндс") == "Газета «Коммерсантъ» пишет про НДС")
        #expect(fixed("по данным Ъ ндс вырос, съ") == "по данным Ъ НДС вырос, съ")
    }

    /// A short line may show no letter that tells; the meeting does.
    @Test("A meeting's language is decided over all its lines")
    func meetingLanguage() {
        let ukrainian = ["це великий бик", "він каже, що так", "і ще одне питання", "добре"]
        #expect(!SpokenAbbreviations.looksRussian(lines: ukrainian))
        let bulgarian = ["имаме гост", "път към града", "със сигурност", "да"]
        #expect(!SpokenAbbreviations.looksRussian(lines: bulgarian))
        var russian = (1...19).map { "строка номер \($0) про инн" }
        russian.append("его зовут Дзюнъитиро")
        #expect(SpokenAbbreviations.looksRussian(lines: russian))
        #expect(SpokenAbbreviations.looksRussian(lines: []))
        #expect(SpokenAbbreviations.looksRussian(lines: ["  ", "мой инн"]))
    }

    @Test("A term of two words keeps both of them", arguments: [
        ("Парк Инн", "Отель Парк Инн и мой инн"),
        ("период Эдо", "это эдо и ещё Эдо"),
    ])
    func twoWordTerm(term: String, line: String) {
        let owned = DictationRules.ownedWords([DictationReplacement(kind: .term, from: "", to: term)])
        #expect(fixed(line, owned: owned) == line)
    }

    @Test("Capitals cut in the wrong place are cut again", arguments: [
        ("нужно указать О ГРН компании", "нужно указать ОГРН компании"),
        ("там И НН, и Н Д С", "там ИНН, и НДС"),
        ("укажи Инн Кпп и Бик", "укажи ИНН КПП и БИК"),
        ("отправь кп П. Иванову", "отправь КП П. Иванову"),
        ("Мой И Н Н. А также О Г Р Н.", "Мой ИНН. А также ОГРН."),
        ("ИНН КПП О ГРН БИК", "ИНН КПП ОГРН БИК"),
        ("Б И К банка", "БИК банка"),
    ])
    func capitalsRecut(heard: String, expected: String) {
        #expect(fixed(heard) == expected)
    }

    /// A capital at the start of a sentence is a preposition, and two
    /// abbreviations side by side are two abbreviations.
    @Test("Capitals are not glued across words that mean something", arguments: [
        "С ТС всё в порядке. К ПП приложи счёт! О МС потом",
        "Он сказал: «С ТС всё в порядке». Тема: К ПП приложить счёт",
        "Реквизиты\r\nО ГРН тоже",
        "депутат от КПРФ выступил, а ФССП и УСНО тут ни при чём",
        "ОК ПО обновим завтра, ОК ВЭД ведёт Маша",
        "по НК ОАО обязано, на ОСН ОАО платит, на УСНО АО платит",
        "ПФ РФ, ЦБ РФ, ГОСТ Р, КПД и ДС",
        "ИНН и ОГРН ИП Петрова",
        "О АО «Газпром» мы говорили вчера",
        "С НДС или без? И ИП тоже. В РФ так.",
        "пункты К П и А О",
        "ИНН ИП Иванова",
        "ООО, ИП, АО",
    ])
    func capitalsKeepTheirWords(line: String) {
        #expect(fixed(line) == line)
    }

    @Test("Russian and English in one line")
    func mixedLanguages() {
        #expect(fixed("Send the invoice with инн and кпп to Slack")
                == "Send the invoice with ИНН and КПП to Slack")
        #expect(fixed("Egor said INN and inn in Innsbruck, IP address, OOO, KPI")
                == "Egor said INN and inn in Innsbruck, IP address, OOO, KPI")
        #expect(fixed("В Figma лежит ТЗ, а кп уйдёт в Slack вместе с ндс 20%")
                == "В Figma лежит ТЗ, а КП уйдёт в Slack вместе с НДС 20%")
        #expect(fixed("ип-шник на усн") == "ИП-шник на УСН")
    }

    // MARK: - The person's own vocabulary

    @Test("A word the person has a rule for is theirs")
    func ownVocabularyWins() {
        // «ип» is how they write it, or the word their rule looks for.
        #expect(fixed("мой ип и мой инн", owned: ["ип"]) == "мой ип и мой ИНН")
        // The abbreviation itself is theirs: every form of it stands down.
        #expect(fixed("НН и иэнэн", owned: ["инн"]) == "НН и иэнэн")
        #expect(fixed("ИННОГРН ИП", owned: ["огрнип"]) == "ИННОГРН ИП")
        // A term that writes the abbreviation as the table does agrees
        // with it: «ИП Иванов» doesn't switch ИП off.
        let agreed = DictationRules.ownedWords([DictationReplacement(kind: .term, from: "", to: "ИП Иванов")])
        #expect(agreed == ["ип иванов", "иванов"])
        #expect(fixed("мой ип и ипэ", owned: agreed) == "мой ИП и ИП")
        let capitals = DictationRules.ownedWords([
            DictationReplacement(kind: .term, from: "", to: "ИНН"),
            DictationReplacement(kind: .term, from: "", to: "ОГРНИП"),
        ])
        #expect(capitals.isEmpty)
        #expect(fixed("Мне надо заполнить НН и Огорниб", owned: capitals) == "Мне надо заполнить ИНН и ОГРНИП")
    }

    @Test("Owned words are what the rules look for and what they write")
    func ownedWordsOfRules() {
        let rules = [
            DictationReplacement(kind: .correction, from: " Ип ", to: "IP"),
            DictationReplacement(kind: .term, from: "", to: "Инн"),
        ]
        // «IP» is written all in capitals: not a word of theirs to keep small.
        #expect(DictationRules.ownedWords(rules) == ["ип", "инн"])
        let phrase = [DictationReplacement(kind: .correction, from: "парк инн", to: "Park Inn")]
        #expect(DictationRules.ownedWords(phrase) == ["парк инн", "парк", "инн", "park inn", "park", "inn"])
    }

    // MARK: - Soundness

    @Test("A second pass changes nothing")
    func idempotent() {
        let lines = [
            "Мне надо заполнить НН и Огорниб",
            "Мне надо заполнить ИННОГРН ИП.",
            "указать О ГРН, КБ КОКТМО, Б И К",
            "снилса нет, по оквэду, ипэ, и эн эн, ОГРН ИП Иванова",
            "Огрн ИП Иванова, огрн ип, АГРН ИП, о гэ эр эн ИП",
            "КПП ИНН О ГРН ИП, кп П, Инн Кпп Бик Снилс",
            "укажи Инн Кпп Бик Снилс Огрн Окпо Ндс",
            "Инн Кпп Бик Снилс Огрн Окпо Ндс Ндфл",
            "отправь кп П. Иванову, а Парк Инн Кпп подождёт",
            "Это Пао или Ао, а может Зао? Нужно добавить новый оквыд. Закажи выписку из Егриул и Егрип.",
        ]
        for line in lines {
            let once = SpokenAbbreviations.apply(to: line)
            let twice = SpokenAbbreviations.apply(to: once.text)
            #expect(twice.text == once.text)
            #expect(twice.fixes == 0)
        }
    }

    @Test("Punctuation, line breaks and empty text")
    func edges() {
        #expect(fixed("") == "")
        #expect(fixed("…") == "…")
        #expect(fixed("инн") == "ИНН")
        #expect(fixed("«инн», (кпп); ндс!") == "«ИНН», (КПП); НДС!")
        #expect(fixed("ндс 20.5%, ст.164 и инн, кпп и т.д.") == "НДС 20.5%, ст.164 и ИНН, КПП и т.д.")
        // Letter names across a comma or a line are not one abbreviation.
        #expect(fixed("и, эн, эн") == "и, эн, эн")
        #expect(fixed("указать О\nГРН") == "указать О\nГРН")
        #expect(fixed("ёмкость и ЁЛКА") == "ёмкость и ЁЛКА")
    }

    @Test("The table: capitals only, one owner per form")
    func tableIsSound() {
        #expect(SpokenAbbreviations.index.conflicts.isEmpty)
        #expect(SpokenAbbreviations.index.patterns.count == SpokenAbbreviations.entries.filter { $0.pattern != nil }.count)
        for entry in SpokenAbbreviations.entries {
            #expect(entry.written.count >= 2)
            #expect(entry.written.unicodeScalars.allSatisfy { (0x410...0x42F).contains($0.value) })
        }
        #expect(Set(SpokenAbbreviations.entries.map(\.written)).count == SpokenAbbreviations.entries.count)
    }

    /// The forms were run through the Russian spell checker of macOS when
    /// the table was written (30.11.2026, 751 forms: it knows only «гост»,
    /// «загс», «кп», «фио», «эрэф», each the abbreviation itself). This
    /// list is the words that stood closest; an entry that brings one of
    /// them in is wrong.
    @Test("No accepted form is a word people say")
    func noFormIsAWord() {
        let words = [
            "по", "ооо", "кэп", "ии", "ит", "инна", "инне", "инну", "гости", "госте", "гость", "тезе", "теза",
            "бык", "усни", "осна", "основ", "опыт", "индекс", "снился", "нн", "ано", "капе", "тк", "ип5",
            "огород", "огранка", "окраина", "агроном", "надфиль", "анна", "они", "она", "эра", "эре",
        ]
        let forms = Set(SpokenAbbreviations.singleWordForms)
        for word in words {
            #expect(!forms.contains(word), "«\(word)» is a word")
            #expect(fixed("это \(word) тут") == "это \(word) тут")
        }
    }

    @Test("Capitals come apart only into abbreviations, in the fewest pieces")
    func splitting() {
        let index = SpokenAbbreviations.index
        func split(_ letters: String) -> [String]? {
            SpokenAbbreviations.split(letters, known: index.known, longest: index.longestKnown)
        }
        #expect(split("ИННОГРНИП") == ["ИНН", "ОГРНИП"])
        #expect(split("КБКОКТМО") == ["КБК", "ОКТМО"])
        #expect(split("ИННКППОГРНБИК") == ["ИНН", "КПП", "ОГРН", "БИК"])
        #expect(split("СННКПП") == nil)
        #expect(split("МГУ") == nil)
        // It does come apart; one word is still not cut into two-letter pieces.
        #expect(split("КПРФ") == ["КП", "РФ"])
        #expect(fixed("КПРФ и ИННКПП") == "КПРФ и ИНН КПП")
        #expect(split("И") == nil)
    }
}
