// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md

import Testing
@testable import DaisyCore

@Suite("SpokenMac: «на маке» heard as «на майке» (16.12.2026)")
struct SpokenMacTests {
    @Test("The Mac comes back", arguments: [
        // Egor's dictations of 12–16.12, as Parakeet wrote them.
        ("Хотя платформа на самом деле не iOS, это на Майке.", "Хотя платформа на самом деле не iOS, это на маке."),
        ("Можешь проверить, у меня на майке установлена последняя версия, или это не последняя?",
         "Можешь проверить, у меня на маке установлена последняя версия, или это не последняя?"),
        ("А можешь на основном Майке тоже продолжить?", "А можешь на основном маке тоже продолжить?"),
        ("На этом майке и на втором майке.", "На этом маке и на втором маке."),
    ])
    func mac(heard: String, written: String) {
        #expect(SpokenMac.apply(to: heard).text == written)
        #expect(SpokenMac.apply(to: written).fixes == 0)
    }

    @Test("A T-shirt and a Mike stay", arguments: [
        "На майке принт с котом.",
        "На этой майке пятно.",
        "Логотип приложения на майке.",
        "Вся версия для iOS держится на Майке.",
        "Скажи Майке, что новая версия готова.",
        "Он пришел на майке. Новая версия готова.",
        "Обнови Windows на макете, маки цветут.",
    ])
    func stays(text: String) {
        #expect(SpokenMac.apply(to: text).text == text)
    }
}
