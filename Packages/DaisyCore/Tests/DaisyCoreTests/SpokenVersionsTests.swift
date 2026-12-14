// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md

import Testing
@testable import DaisyCore

@Suite("Version numbers said aloud")
struct SpokenVersionsTests {
    @Test("Egor's dictations of 14.12 get digits", arguments: [
        ("Поправим следующее один ноль шесть.", "Поправим следующее 1.0.6."),
        ("надо запросить для один ноль пять ускоренную проверку", "надо запросить для 1.0.5 ускоренную проверку"),
        ("и в один ноль пять мы выпускаем", "и в 1.0.5 мы выпускаем"),
        ("мы для этого делали один ноль четыре версию?", "мы для этого делали 1.0.4 версию?"),
        ("собрали один ноль восемь семьдесят шесть", "собрали 1.0.8.76"),
        ("версия два ноль один ноль вышла", "версия 2.0.1.0 вышла"),
    ])
    func written(said: String, written: String) {
        #expect(SpokenVersions.apply(to: said).text == written)
    }

    @Test("Other numbers stay words", arguments: [
        "счёт один ноль в нашу пользу",
        "позвони восемь девять ноль три один два",
        "код один ноль шесть два пять",
        "двадцать один ноль пять",
        "один, ноль, шесть",
        "один ноль",
        "один раз на проверку",
    ])
    func untouched(text: String) {
        #expect(SpokenVersions.apply(to: text).text == text)
    }
}
