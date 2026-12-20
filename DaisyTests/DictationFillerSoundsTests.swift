// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationFillerSoundsTests.swift
//  DaisyTests
//
//  Settings → Dictation → «Remove “uh” and “um”» (Egor 20.12.2026): the
//  hesitation sounds the cloud engine writes down leave a dictation, and
//  nothing else does. The shapes are the ones his cloud dictations of
//  that morning had («…, э-э, …», «. Э-э, …», «Э-э, …» at the start, a
//  lone «э», and «э-э» and «о-ох» in quotes when he spoke about them);
//  the sentences around them are invented.
//

import Foundation
import Testing
@testable import Daisy

@Suite("Dictation: hesitation sounds")
struct DictationFillerSoundsTests {
    private func clean(_ text: String) -> String { CloudTranscriptCleanup.withoutFillerSounds(text) }

    @Test func theShapesTheCloudEngineWrote() {
        #expect(clean("Давай перенесём встречу, э-э, на четверг") == "Давай перенесём встречу, на четверг")
        #expect(clean("Отчёт готов. Э-э, пришлю его вечером") == "Отчёт готов. Пришлю его вечером")
        #expect(clean("Э-э, проверь, пожалуйста, почту") == "Проверь, пожалуйста, почту")
        #expect(clean("Это, э, не тот файл") == "Это, не тот файл")
        #expect(clean("Ээ, давай позже") == "Давай позже")
        #expect(clean("Ммм так себе идея") == "Так себе идея")
        #expect(clean("Ну э-э я подумаю") == "Ну я подумаю")
        #expect(clean("Позвони ему, м-м, завтра. Э-э.") == "Позвони ему, завтра.")
    }

    @Test func aHesitationThePersonQuotesStays() {
        // Speaking about the sounds themselves.
        let said = "Диктовка вставляет «э-э», «о-ох» и так далее"
        #expect(clean(said) == said)
        #expect(clean("He wrote \"um\" twice") == "He wrote \"um\" twice")
    }

    @Test func aDrawnOutSighGoesAndThePlainWordStays() {
        #expect(clean("О-ох, сколько тут работы") == "Сколько тут работы")
        for said in ["Ох, сколько тут работы", "О, привет", "А что, если так", "Ах вот оно что", "Ну, я не знаю", "О нём потом"] {
            #expect(clean(said) == said)
        }
    }

    @Test func fillerWordsAndRepeatsAreThePersonsWording() {
        for said in ["Это, типа, как бы готово", "Короче, я я думаю, что да", "Да, да, очень-очень хорошо", "Коне- конечно приду"] {
            #expect(clean(said) == said)
        }
    }

    @Test func englishHesitations() {
        #expect(clean("Uh, send it to Anna") == "Send it to Anna")
        #expect(clean("I think, um, we should wait") == "I think, we should wait")
        #expect(clean("So, uh-huh, that works") == "So, uh-huh, that works")
        #expect(clean("Her answer was short") == "Her answer was short")
    }

    /// Night tests 20.12.2026: «um» and «er» are words in other languages.
    @Test func aSoundThatIsAWordInAnotherLanguageStays() {
        for said in [
            // German: «um … zu», «um acht», «er» is "he".
            "Ich gehe früh, um zu arbeiten", "Um acht Uhr bin ich da", "Er hat das gestern gesagt",
            "Wir fahren um zehn los und er kommt mit", "Um ehrlich zu sein", "Das ist er", "um zu",
            // Portuguese: «um» is "a".
            "Tenho um carro novo", "Comprei um livro e um caderno ontem", "Um dia eu volto", "Estou em casa, hm, até logo",
            // Dutch: «er» is "there".
            "Er is nog tijd genoeg", "Ik denk dat er iets mis is",
            // The other languages of the app: what stands in them is theirs.
            "Es muy, er, raro", "C'est, hm, compliqué pour moi", "È un po', mm, strano", "E poi, eh, vediamo", "Jest tam, hm, dość zimno",
            "A o tym potem", "O que é isso", "Він у м. Київ з ранку",
        ] {
            #expect(clean(said) == said, "\(said)")
            #expect(CloudTranscriptCleanup.clean(said) == said, "meeting: \(said)")
        }
    }

    @Test func anEnglishLineStillLosesThem() {
        #expect(clean("Um, okay, let's do it tomorrow") == "Okay, let's do it tomorrow")
        #expect(clean("Er, I am not sure about that") == "I am not sure about that")
        #expect(clean("Hm, that works for me") == "That works for me")
        #expect(clean("Open the file, er, the second one") == "Open the file, the second one")
        #expect(CloudTranscriptCleanup.clean("So, uh, we ship on, um, Friday.") == "So, we ship on, Friday.")
    }

    @Test func tooShortToTellTheLanguageKeepsTheSound() {
        for said in ["Um, no", "Er hat um", "Um carro", "Uh"] {
            #expect(clean(said) == said, "\(said)")
        }
    }

    @Test func theLongSpellingsAreNoWordAnywhere() {
        #expect(clean("Ich denke, ähm, hmm, das passt") == "Ich denke, ähm, das passt")
        #expect(clean("Tenho, umm, um carro novo") == "Tenho, um carro novo")
        #expect(clean("Erm, ja, dat klopt") == "Ja, dat klopt")
    }

    @Test func anAbbreviationInCapitalsIsNotASound() {
        for said in ["Take her to the ER right now, please", "The UM campus is closed on Friday", "Встретимся у М, там и решим",
                     "Станция м. Арбатская закрыта", "Размер ММ или ХМ, не помню"] {
            #expect(clean(said) == said, "\(said)")
            #expect(CloudTranscriptCleanup.clean(said) == said, "meeting: \(said)")
        }
        // The sound at the start of a sentence has one capital, not two.
        #expect(clean("Um, we could try the ER entrance instead") == "We could try the ER entrance instead")
        #expect(clean("Мм, не уверен") == "Не уверен")
    }

    @Test func aUnitAfterANumberIsNotAHesitation() {
        for said in ["Отступ 5 м от стены", "Толщина 12 мм", "Gap of 12 mm on each side"] {
            #expect(clean(said) == said)
        }
    }

    @Test func aTextWithoutHesitationsComesBackUntouched() {
        // Spacing and breaks included.
        let said = "Первая строка\n\nВторая  строка, с двумя пробелами"
        #expect(clean(said) == said)
        #expect(clean("") == "")
    }

    @Test func lineBreaksStayAndALineOfOnlyAHesitationGoes() {
        #expect(clean("Привет, Анна\nЭ-э, отчёт готов\nДо встречи") == "Привет, Анна\nОтчёт готов\nДо встречи")
        #expect(clean("Привет\nЭ-э\nПока") == "Привет\nПока")
        #expect(clean("Э-э") == "")
        #expect(clean("Э-э, м-м.") == "")
    }

    @Test func itIsOnUntilTurnedOff() {
        let name = "filler-sounds-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(CloudTranscriptCleanup.removesDictationFillers(defaults))
        defaults.set(false, forKey: CloudTranscriptCleanup.dictationDefaultsKey)
        #expect(!CloudTranscriptCleanup.removesDictationFillers(defaults))
    }

    @Test func aMeetingLineIsCleanedAsBefore() {
        // The same code, with the meeting's extra steps.
        #expect(CloudTranscriptCleanup.clean("Э-э, это же, это же невозможно, коне- конечно") == "Это же невозможно, конечно")
        #expect(CloudTranscriptCleanup.clean("Длина 5 м, э-э, примерно") == "Длина 5 м, примерно")
    }
}
