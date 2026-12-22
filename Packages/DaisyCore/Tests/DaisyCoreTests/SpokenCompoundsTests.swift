// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md

import Testing
@testable import DaisyCore

@Suite("SpokenCompounds: «демо-ролик» heard as «домаролик» (22.12.2026)")
struct SpokenCompoundsTests {
    @Test("The demo reel comes back", arguments: [
        // Egor's dictation of 22.12, as the speech service wrote it.
        ("Короче, к домаролику этому вообще не привязывайся, он отстойный, мы его потом будем переделывать.",
         "Короче, к демо-ролику этому вообще не привязывайся, он отстойный, мы его потом будем переделывать."),
        ("Домаролик на главной, два демаролика и с дэмороликом.", "Демо-ролик на главной, два демо-ролика и с демо-роликом."),
        ("Сними деморолик, про деморолики потом.", "Сними демо-ролик, про демо-ролики потом."),
        ("Нужен демо ролик на минуту и дэмо ролик покороче.", "Нужен демо-ролик на минуту и демо-ролик покороче."),
    ])
    func demoReel(heard: String, written: String) {
        let fixed = SpokenCompounds.apply(to: heard)
        #expect(fixed.text == written)
        #expect(fixed.fixes > 0)
        #expect(SpokenCompounds.apply(to: written).fixes == 0)
    }

    @Test("Words that are Russian stay", arguments: [
        "У меня дома ролик для пресса лежит.",
        "Дома ролики смотрю, а на работе нет.",
        "Демо-ролик на 1:22 уже стоит на первом экране.",
        "Запишись на демо, ролик пришлю потом.",
        "Купил домработнице роликовые коньки.",
        "Видеоролик и демороликовый монтаж.",
    ])
    func stays(text: String) {
        #expect(SpokenCompounds.apply(to: text).text == text)
        #expect(SpokenCompounds.apply(to: text).fixes == 0)
    }
}
