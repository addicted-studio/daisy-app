// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationFillerNuTests.swift
//  DaisyCoreTests
//
//  «Ну» that fills a pause, taken out of a dictation
//  (`DictationFillerNu`, 27.12.2026). The phrases are Egor's, from the
//  week the rule was measured on.
//

import Foundation
import Testing
@testable import DaisyCore

@Suite("Dictation: a stray «ну»")
struct DictationFillerNuTests {
    private func clean(_ text: String) -> String { DictationFillerNu.withoutNu(text) }

    @Test("«Ну,» that opens a sentence goes, and the next word takes its capital")
    func opensSentence() {
        #expect(clean("Ну, давай снизим.") == "Давай снизим.")
        #expect(clean("Ну, кстати, я бы ещё там поправил.") == "Кстати, я бы ещё там поправил.")
        #expect(clean("Ну, короче.") == "Короче.")
        #expect(clean("Второе. Ну, наверное, да.") == "Второе. Наверное, да.")
        #expect(clean("Первая строка.\nНу, смотри, там тема рилса.") == "Первая строка.\nСмотри, там тема рилса.")
        // Written small, it gives no capital.
        #expect(clean("ну, давай снизим") == "давай снизим")
    }

    @Test("«, ну,» between commas goes with its comma")
    func betweenCommas() {
        #expect(clean("Сейчас, короче, эти мне часто, ну, добавляет, не знаю, может, я не замечаю")
                == "Сейчас, короче, эти мне часто, добавляет, не знаю, может, я не замечаю")
        #expect(clean("Так, ну, вроде сайт стал лучше.") == "Так, вроде сайт стал лучше.")
        #expect(clean("Это из-за того, что, ну, просто не могут войти.") == "Это из-за того, что, просто не могут войти.")
        #expect(clean("Выглядит, ну, типа как старый сайт.") == "Выглядит, типа как старый сайт.")
    }

    @Test("After a dash it goes; after an ellipsis no capital is made up")
    func dashAndEllipsis() {
        #expect(clean("Каждый раз обновлять карусель — ну, такое себе удовольствие.")
                == "Каждый раз обновлять карусель — такое себе удовольствие.")
        #expect(clean("Каждый раз обновлять карусель - ну, такое себе удовольствие.")
                == "Каждый раз обновлять карусель - такое себе удовольствие.")
        #expect(clean("Либо заменим, либо... ну, короче, чтоб не казалось пустым.")
                == "Либо заменим, либо... короче, чтоб не казалось пустым.")
        #expect(clean("Либо заменим, либо… Ну, короче, чтоб не казалось пустым.")
                == "Либо заменим, либо… короче, чтоб не казалось пустым.")
    }

    @Test("«какой-то, ну, небольшой» loses both commas")
    func indefinitePronoun() {
        #expect(clean("Хочу добавить какой-то, ну, небольшой анимации на главную.")
                == "Хочу добавить какой-то небольшой анимации на главную.")
        #expect(clean("Там какие-то, ну, странные отступы.") == "Там какие-то странные отступы.")
        // Not an adjective after it: the comma stays.
        #expect(clean("Он какой-то, ну, не знаю, грустный.") == "Он какой-то, не знаю, грустный.")
    }

    @Test("«ну» tied to the next word stays")
    func staysWithoutComma() {
        for text in [
            "Ну да, видимо, так и есть.",
            "Ну что, кто со мной?",
            "Слушай, ну уже близко.",
            "Так, ну вот мы и определили путь.",
            "Не знаю, ну или спросить про звук.",
            "Ну и соответственно дальше по списку.",
            "Ну тогда надо переделать.",
            "Так, ну так лучше.",
        ] {
            #expect(clean(text) == text)
        }
    }

    @Test("Before и, да, вот, как, что… it stays even across a comma")
    func staysBeforeTiedWords() {
        for text in [
            "Так, ну, и надо её по маршруту провести.",
            "Ну, как будто всё бесполезно.",
            "Ну, да, согласен.",
            "Ну, вот, собственно, и всё.",
            "Ну, что, поехали?",
            "Ну, конечно, он прав.",
            "Ну, а дальше что?",
            "Ну, нет, так не пойдёт.",
            "Ну, или вот так.",
            "Ну, ладно, проехали.",
            "Ну, так, давай сначала.",
            "Ну, же, давай.",
        ] {
            #expect(clean(text) == text)
        }
    }

    @Test("«ну-ка», «да ну», «а ну», a quote, a lone «Ну.» and a cut-off word stay")
    func staysElsewhere() {
        for text in [
            "Ну-ка, покажи ещё раз.",
            "Да ну, не может быть.",
            "А ну, иди сюда.",
            "Он такой: «Ну, давай попробуем», и ушёл.",
            "Он сказал \"ну, посмотрим\" и ушёл.",
            "Ну.",
            "Ну...",
            "Ну?",
            "И что, ну,",
            "Надо выделя- ну, выделить заголовок.",
            "Внутри фразы ну, бывает и так.",
            "Нужно, нужен, внук, ну",
            "Nu, pogodi.",
        ] {
            #expect(clean(text) == text)
        }
    }

    @Test("Two in a row both go; a text without «ну» comes back as it was")
    func repeatsAndUntouched() {
        #expect(clean("Ну, ну, давай уже.") == "Давай уже.")
        #expect(clean("Ну, давай. Так, ну, вроде всё. Ну да.") == "Давай. Так, вроде всё. Ну да.")
        let plain = "Давай снизим потолок со ста до десяти часов."
        #expect(clean(plain) == plain)
        #expect(clean("") == "")
    }

    @Test("The switch is off unless turned on")
    func offByDefault() {
        let name = "DictationFillerNuTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!DictationFillerNu.isOn(defaults))
        defaults.set(true, forKey: DictationFillerNu.defaultsKey)
        #expect(DictationFillerNu.isOn(defaults))
    }
}
