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

    // MARK: - E-mail addresses (Egor 26.12.2026)

    @Test(arguments: [
        ("Да, почта Hello собака Pidgo dot my работает.", "Да, почта hello@pidgo.my работает."),
        ("пиши на хеллоу собака mydaisy.io", "пиши на hello@mydaisy.io"),
        ("Хэллоу собака pidgo дот май", "hello@pidgo.my"),
        ("почта support собака GitHub дотком.", "почта support@github.com."),
        ("адрес ivan точка petrov собака gmail точка ком, запиши", "адрес ivan.petrov@gmail.com, запиши"),
        ("инфо собачка example точка org", "info@example.org"),
        ("напиши на team собака docs точка example dot io", "напиши на team@docs.example.io"),
        ("my email is john at example dot com", "my email is john@example.com"),
        ("моя почта egor эт example точка ру", "моя почта egor@example.ru"),
        ("сайт Pidgo dot my работает", "сайт Pidgo.my работает"),
    ])
    func writesMailAddresses(said: String, written: String) {
        #expect(SpokenDomains.apply(to: said).text == written)
    }

    @Test(arguments: [
        "Да, почта Hello собака dot my работает.",   // 26.12 as it was pasted: no site, none made up
        "почта hello собака дейзи точка ио",          // the site as a Russian word
        "почта hello собака pidgo",                   // no zone
        "почта собака pidgo.my",                      // no name
        "Моя собака точка",
        "У Daisy собака точка ру не ест",
        "Вася собака example.com",                    // a Russian name is not a mailbox
        "look at example dot com",                    // «at» with no word of mail
        "Meet me at GitHub.com tomorrow",
        "hello@pidgo.my уже верно",
        "connect the dot my friend",                  // «dot my» in English
    ])
    func leavesNoAddressAlone(text: String) {
        // «example dot com» is still written as a site; no address is.
        let out = SpokenDomains.apply(to: text).text
        #expect(out == text.replacingOccurrences(of: "example dot com", with: "example.com"))
    }

    @Test func countsAnAddressOnceMore() {
        #expect(SpokenDomains.apply(to: "почта hello собака pidgo dot my").fixes == 2)
    }
}
