// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LanguageDetectorTests.swift
//  DaisyCoreTests
//
//  30.11: a Russian meeting that opened with a few English lines got an
//  English summary — the detector judged it by its first 1500 characters.
//  Synthetic text only.
//

import Foundation
import Testing
@testable import DaisyCore

@Suite("Language detector")
struct LanguageDetectorVotingTests {
    private static let english = [
        "Okay, can everyone hear me in the back of the room?",
        "Let me check the microphone before we start the session.",
        "Thanks for coming, we will begin in a couple of minutes.",
        "Please take a seat, there is still some coffee left at the entrance.",
        "I think the projector is working now, so we can get going.",
        "Could someone close the door at the back, it is a bit noisy.",
    ]
    private static let russian = [
        "Итак, сегодня мы обсуждаем план работ на следующий квартал.",
        "Первым пунктом у нас бюджет, и здесь есть несколько вопросов.",
        "Отдел продаж просит увеличить расходы на рекламу почти вдвое.",
        "Мне кажется, сначала нужно посмотреть на результаты прошлого месяца.",
        "Давайте договоримся, что к пятнице каждый пришлёт свои цифры.",
        "Второй вопрос касается найма, нам не хватает двух разработчиков.",
        "Коллеги из поддержки жалуются, что очередь обращений растёт.",
        "Предлагаю выделить отдельного человека на срочные запросы клиентов.",
        "Хорошо, тогда запишем это как решение и вернёмся к нему через неделю.",
        "Есть ещё замечания по срокам запуска новой версии приложения?",
    ]

    private static func lines(_ pool: [String], _ count: Int) -> [String] {
        (0..<count).map { pool[$0 % pool.count] }
    }

    @Test func anEnglishOpeningDoesNotDecideARussianMeeting() {
        let text = (Self.lines(Self.english, 12) + Self.lines(Self.russian, 60)).joined(separator: "\n")
        #expect(text.prefix(1500).contains("microphone"))   // the opening alone reads English
        #expect(LanguageDetector.detect(text) == "ru")
        // Russian with «Okay» lines all through it, as a hall recording has.
        let okays = Self.lines(Self.russian, 80).enumerated()
            .flatMap { $0.offset % 7 == 0 ? ["Okay.", $0.element] : [$0.element] }
        #expect(LanguageDetector.detect((Self.lines(Self.english, 5) + okays).joined(separator: "\n")) == "ru")
    }

    @Test func aFewRussianLinesDoNotTurnAnEnglishMeeting() {
        let text = (Self.lines(Self.english, 60) + Self.lines(Self.russian, 6)).joined(separator: "\n")
        #expect(LanguageDetector.detect(text) == "en")
    }

    @Test func anEvenMixOfTwoLanguagesIsNoAnswer() {
        // Equal halves by characters, so neither has most of the slices.
        let half = 4_000
        let english = String(Self.lines(Self.english, 100).joined(separator: "\n").prefix(half))
        let russian = String(Self.lines(Self.russian, 100).joined(separator: "\n").prefix(half))
        let verdict = LanguageDetector.detectDetailed(english + "\n" + russian)
        #expect(verdict == nil, "\(String(describing: verdict))")
    }

    /// The recognizer is held to the summary's languages, so a Cyrillic
    /// look-alike is heard only on letters Russian doesn't have — and
    /// then is no summary language: nil, not Russian.
    @Test func aCyrillicLookAlikeIsNotRussian() {
        let kazakh = """
        Қайырлы күн, әріптестер. Бүгін біз келесі тоқсанның жұмыс жоспарын талқылаймыз. \
        Бірінші мәселе бюджетке қатысты, мұнда бірнеше сұрақ бар. Сатылым бөлімі жарнамаға \
        арналған шығындарды көбейтуді сұрайды. Жұма күніне дейін әркім өз сандарын жіберсін.
        """
        #expect(LanguageDetector.detect(kazakh) == nil)
        let serbian = """
        Добар дан, колеге. Данас разговарамо о плану рада за следећи квартал. \
        Прво питање се тиче буџета и ту има неколико питања. Одељење продаје тражи \
        да се повећају трошкови за рекламу. Хајде да се договоримо да свако пошаље своје бројке до петка.
        """
        #expect(LanguageDetector.detect(serbian) == nil)
        // Russian full of «ы» stays Russian whatever the free reading says.
        #expect(LanguageDetector.detect(Self.lines(Self.russian, 20).joined(separator: "\n")) == "ru")
    }

    /// Code-switching inside every slice still shows as a runner-up.
    @Test func englishTermsAllThroughRussianShowAsMixed() {
        let mixed = (0..<30).map { i in
            "Мы долго обсуждали, как распределить задачи между командами, и решили обновить roadmap и deadline к понедельнику, пункт \(i)."
        }.joined(separator: "\n")
        let verdict = LanguageDetector.detectDetailed(mixed)
        #expect(verdict?.code == "ru")
        #expect((verdict?.runnerUpConfidence ?? 0) > 0, "\(String(describing: verdict))")
    }

    @Test func ukrainianStaysUkrainian() {
        let ukrainian = """
        Добрий день, колеги. Сьогодні ми обговорюємо план робіт на наступний квартал. \
        Перше питання стосується бюджету, і тут є кілька зауважень. Відділ продажів просить \
        збільшити витрати на рекламу. Давайте домовимося, що до п'ятниці кожен надішле свої цифри, \
        а в понеділок ми їх розглянемо разом і ухвалимо рішення щодо нового працівника.
        """
        #expect(LanguageDetector.detect(ukrainian) == "uk")
        #expect(LanguageDetector.detect(Array(repeating: ukrainian, count: 8).joined(separator: "\n")) == "uk")
    }

    @Test func chineseJapaneseAndKorean() {
        let simplified = "大家好，今天我们讨论下周的产品发布，王伟负责市场部分，我们下周二再开一次会。"
        let verdict = LanguageDetector.detectDetailed(simplified)
        #expect(verdict?.code == "zh")
        #expect(verdict?.script == "Hans")
        #expect((verdict?.runnerUpConfidence ?? 1) < 0.25)   // the other script is not a second language
        #expect(LanguageDetector.detectDetailed("大家好，今天我們討論下週的產品發佈，王偉負責市場部分，我們下週二再開一次會。")?.script == "Hant")
        #expect(LanguageDetector.detect("明日の午後三時に会議室で打ち合わせをしますので、よろしくお願いします。") == "ja")
        #expect(LanguageDetector.detect("내일 오후 세 시에 회의실에서 다음 분기 계획을 논의하겠습니다.") == "ko")
    }

    @Test func shortTextIsNoAnswer() {
        #expect(LanguageDetector.detect("hi") == nil)
        #expect(LanguageDetector.detect("привет!") == nil)
        #expect(LanguageDetector.detect("Спасибо за встречу. Передам команде вашу позицию по бюджету.") == "ru")
        #expect(LanguageDetector.detect("Thanks for jumping on the call. I'll send the budget by Thursday.") == "en")
        #expect(LanguageDetector.detectDetailed("Thanks for jumping on the call, I'll send the numbers by Thursday.")?.script == nil)
    }

    /// A language the summary has no branch for votes for itself and
    /// comes back nil, not as the nearest summary language.
    @Test func aLanguageTheSummaryDoesNotKnowIsNoAnswer() {
        let dutch = """
        Goedemorgen allemaal, vandaag bespreken we de planning voor het volgende kwartaal. \
        Het eerste punt is het budget, en daar zijn nog een paar vragen over. \
        Laten we afspreken dat iedereen voor vrijdag zijn cijfers stuurt.
        """
        #expect(LanguageDetector.detect(dutch) == nil)
    }

    @Test func aLongTranscriptIsSampledNotReadWhole() {
        let long = Self.lines(Self.russian, 2_000).joined(separator: "\n")
        let slices = LanguageDetector.slices(of: long)
        #expect(slices.count == LanguageDetector.maxSlices)
        #expect(slices.allSatisfy { $0.count == LanguageDetector.sliceLength })
        #expect(slices.last.map { long.hasSuffix($0) } == true)
        #expect(LanguageDetector.slices(of: "короткий текст").count == 1)
    }
}
