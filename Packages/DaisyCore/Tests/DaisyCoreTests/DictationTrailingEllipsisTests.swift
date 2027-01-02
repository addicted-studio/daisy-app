// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationTrailingEllipsisTests.swift
//  DaisyCoreTests
//
//  The ellipsis at the end of a dictation (`DictationTrailingEllipsis`,
//  02.01.2027). The phrases are Egor's, from his dictation history.
//

import Testing
@testable import DaisyCore

struct DictationTrailingEllipsisTests {
    private func clean(_ text: String) -> String { DictationTrailingEllipsis.withoutEllipsis(text) }

    @Test func theEndBecomesAFullStop() {
        #expect(clean("Так, ну, в целом прикольно, да. Давай сохраним пока...") == "Так, ну, в целом прикольно, да. Давай сохраним пока.")
        #expect(clean("Да, давай попробуем из значка севера убрать, кружок…") == "Да, давай попробуем из значка севера убрать, кружок.")
        #expect(clean("Keep it for now... ") == "Keep it for now.")
        #expect(clean("Ну и ладно....\n") == "Ну и ладно.")
    }

    @Test func aPauseInTheMiddleStays() {
        let text = "Так, давай у значка севера... Может, вообще кружок уберём или..."
        #expect(clean(text) == "Так, давай у значка севера... Может, вообще кружок уберём или.")
        #expect(clean("Сначала одно... потом другое.") == "Сначала одно... потом другое.")
    }

    @Test func aQuestionKeepsItsMark() {
        #expect(clean("А это что?..") == "А это что?")
        #expect(clean("Да ладно!...") == "Да ладно!")
    }

    @Test func aHangingCommaGoesToo() {
        #expect(clean("потом, типа,...") == "потом, типа.")
        #expect(clean("Второе —…") == "Второе.")
    }

    @Test func nothingElseIsTouched() {
        #expect(clean("Обычная фраза.") == "Обычная фраза.")
        #expect(clean("Без точки") == "Без точки")
        #expect(clean("...") == "...")
        #expect(clean("…") == "…")
        #expect(clean("") == "")
        #expect(clean("Версия 1.0..") == "Версия 1.0..")
    }
}
