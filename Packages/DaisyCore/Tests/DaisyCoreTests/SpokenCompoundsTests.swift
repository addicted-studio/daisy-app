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

    @Test("«в Cloudflare» heard as «вклад фейер» (26.12.2026)", arguments: [
        // Egor's dictation of 26.12, as this Mac's recogniser wrote it.
        ("Так я зашел, зарегистрировался, уточнее, авторизовался вклад фейер. Мэш можешь сам зайти там.",
         "Так я зашел, зарегистрировался, уточнее, авторизовался в Cloudflare. Мэш можешь сам зайти там."),
        ("Вклад флер зайди.", "В Cloudflare зайди."),
        ("домен лежит вклад флэр", "домен лежит в Cloudflare"),
    ])
    func inCloudflare(heard: String, written: String) {
        let fixed = SpokenCompounds.apply(to: heard)
        #expect(fixed.text == written)
        #expect(fixed.fixes == 1)
    }

    @Test("A deposit stays a deposit", arguments: [
        "Открыл вклад в банке.",
        "Вклад феерический, десять процентов.",
        "Его вклад флеру не помог.",
        "В Cloudflare уже зашёл.",
    ])
    func depositStays(text: String) {
        #expect(SpokenCompounds.apply(to: text).text == text)
    }
}
