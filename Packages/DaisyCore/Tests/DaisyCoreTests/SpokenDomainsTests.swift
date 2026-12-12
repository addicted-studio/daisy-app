// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md

import DaisyCore
import Testing

struct SpokenDomainsTests {
    @Test(arguments: [
        ("GitHub дотком.", "GitHub.com."),
        ("Зайди на GitHub дот ком и глянь", "Зайди на GitHub.com и глянь"),
        ("открой google точка ком", "открой google.com"),
        ("Check example dot com today", "Check example.com today"),
        ("сайт mydaisy точка ио", "сайт mydaisy.io"),
        ("пиши на my-site дот ру", "пиши на my-site.ru"),
        ("docs.github дот ком", "docs.github.com"),
        ("Это на anthropic дот эй ай", "Это на anthropic.ai"),
        ("заказ на госуслуги точка рф", "заказ на госуслуги.рф"),
    ])
    func writesAddresses(said: String, written: String) {
        #expect(SpokenDomains.apply(to: said).text == written)
    }

    @Test(arguments: [
        "В этой точке ру нет смысла",          // a Russian word before «точка ру»
        "Ставлю точку, и всё",                 // no zone
        "Это дотком-пузырь двухтысячного",     // «дотком» on its own
        "Мы в точке ком",                      // not after a name
        "GitHub.com уже открыт",               // already written
    ])
    func leavesSpeechAlone(text: String) {
        #expect(SpokenDomains.apply(to: text).text == text)
    }

    @Test func countsFixes() {
        #expect(SpokenDomains.apply(to: "GitHub дотком и example dot org").fixes == 2)
    }
}
