// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md

import Testing
@testable import DaisyCore

@Suite("A hold with nothing said pastes nothing (Egor, 17.12.2026)")
struct SilentHoldHallucinationTests {
    @Test("Parakeet's words for silence", arguments: ["Yeah.", "Yeah, yeah.", "But", "Just", "Я.", "Ох.", "Thank you."])
    func silenceWords(text: String) {
        #expect(SilentHoldHallucination.isSilenceWord(text))
        // Quiet, or Parakeet unsure, or both: what Egor's holds were.
        #expect(SilentHoldHallucination.drops(text: text, holdSec: 0.9, peakLevelDB: -55, confidence: 0.3))
        #expect(SilentHoldHallucination.drops(text: text, holdSec: 2.5, peakLevelDB: -30, confidence: 0.4))
        #expect(SilentHoldHallucination.drops(text: text, holdSec: 1.3, peakLevelDB: -50, confidence: 0.95))
        #expect(SilentHoldHallucination.drops(text: text, holdSec: 1.3, peakLevelDB: -30, confidence: nil))
    }

    @Test("Said aloud and heard for sure, it stays")
    func spoken() {
        #expect(!SilentHoldHallucination.drops(text: "Yeah.", holdSec: 1.2, peakLevelDB: -28, confidence: 0.9))
    }

    @Test("Short answers and real dictations stay", arguments: [
        "Да.", "Ок.", "Нет.", "Yes.", "Вот тут.", "На английском.", "Первая, да.", "Я тут.", "Yeah, ship it.", "Ну",
    ])
    func realWords(text: String) {
        #expect(!SilentHoldHallucination.isSilenceWord(text))
        #expect(!SilentHoldHallucination.drops(text: text, holdSec: 1.0, peakLevelDB: -60, confidence: 0.1))
    }

    @Test("A long hold is not looked at")
    func longHold() {
        #expect(!SilentHoldHallucination.drops(text: "Yeah.", holdSec: 4, peakLevelDB: -60, confidence: 0.1))
    }
}
