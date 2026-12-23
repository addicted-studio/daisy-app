// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md

import Testing
@testable import DaisyCore

@Suite("Brand corrections: Claude as the cloud service writes it")
struct BrandCorrectionsClaudeTests {
    private func fix(_ text: String) -> String { BrandCorrections.apply(to: text, userTriggers: []).text }

    @Test("«Клауди», «Клауде» are Claude (Egor, 20.12 and 23.12)")
    func wholeWords() {
        #expect(fix("И в каком формате, его хранит Клауди?") == "И в каком формате, его хранит Claude?")
        #expect(fix("сообщения, которые я отправил кодексу или Клауде") == "сообщения, которые я отправил кодексу или Claude")
        #expect(fix("клауди, проверь сборку") == "Claude, проверь сборку")
        #expect(fix("Спроси у клода и у Клод.") == "Спроси у Claude и у Claude.")
        #expect(BrandCorrections.canonicalFolds["клауди"] == "claude")
        #expect(BrandCorrections.canonicalFolds["клауде"] == "claude")
    }

    @Test("a cloud, a name and iCloud stay")
    func othersStay() {
        for plain in ["Это лежит в Google Клауд.", "Свой клауд у них есть.", "Залей в клауд.", "Клауда у нас нет.",
                      "Клаудия прилетает в пятницу.", "Напиши Клаудии и Клаудию позови.", "клаудер"] {
            #expect(fix(plain) == plain, "\(plain)")
        }
        #expect(fix("Фотки лежат в айклауде.") == "Фотки лежат в iCloud.")
        #expect(fix("Сохрани в айклауд.") == "Сохрани в iCloud.")
        #expect(fix("Домен на клаудфлере.") == "Домен на Cloudflare.")
        #expect(BrandCorrections.canonicalFolds["клауд"] == nil)
    }

    @Test("the user's own rule for the word wins")
    func userRuleWins() {
        // The check is by stems, as before: a rule for «клод» keeps the whole brand to the user.
        #expect(BrandCorrections.apply(to: "его хранит Клауди", userTriggers: ["клод"]).text == "его хранит Клауди")
    }
}
