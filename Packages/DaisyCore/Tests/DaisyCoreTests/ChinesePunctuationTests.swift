// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  ChinesePunctuationTests.swift
//  DaisyCoreTests
//
//  30.11: Whisper writes ASCII commas between Han characters.
//

import Foundation
import Testing
@testable import DaisyCore

@Suite("Chinese punctuation")
struct ChinesePunctuationTests {
    /// The line Whisper large-v3 wrote for the Chinese test clip, 29.11.
    @Test func whisperAsciiCommasBecomeChineseOnes() {
        let heard = "大家好,今天我们讨论下周的产品发布,王伟负责市场部分,我们下周二再开一次会。"
        #expect(ChinesePunctuation.fullWidth(heard, language: "zh")
                == "大家好，今天我们讨论下周的产品发布，王伟负责市场部分，我们下周二再开一次会。")
        #expect(ChinesePunctuation.fullWidth("真的吗? 太好了! 注意:明天开会; 别迟到", language: "zh-Hans")
                == "真的吗？太好了！注意：明天开会；别迟到")
        #expect(ChinesePunctuation.fullWidth("你看过《三体》,对吧?!", language: "zh") == "你看过《三体》，对吧？！")
        #expect(ChinesePunctuation.fullWidth("他说“好”,然后走了", language: "zh") == "他说“好”，然后走了")
        #expect(ChinesePunctuation.fullWidth("我哋今日開會,好嗎?", language: "yue") == "我哋今日開會，好嗎？")
    }

    @Test func latinAndDigitsKeepTheirPunctuation() {
        let mixed = "我们支持iPhone, Mac和iPad,预算是1,000美元,会议在10:30开始。"
        #expect(ChinesePunctuation.fullWidth(mixed, language: "zh")
                == "我们支持iPhone, Mac和iPad,预算是1,000美元，会议在10:30开始。")
    }

    @Test func otherLanguagesAreLeftAlone() {
        let japanese = "田中さんが来ました、資料は明日送ります。"
        #expect(ChinesePunctuation.fullWidth(japanese, language: "ja") == japanese)
        let asciiAfterKanji = "東京,大阪"
        #expect(ChinesePunctuation.fullWidth(asciiAfterKanji, language: "ja") == asciiAfterKanji)
        #expect(ChinesePunctuation.fullWidth("김민수씨, 안녕하세요?", language: "ko") == "김민수씨, 안녕하세요?")
        #expect(ChinesePunctuation.fullWidth("大家好,今天", language: nil) == "大家好,今天")
    }

    /// The phone's engine applies it to the window's language.
    @Test func thePhoneEngineFixesChineseSegmentsOnly() {
        let origin = Date(timeIntervalSince1970: 0)
        let out = WhisperEngine.segments(from: [
            .init(start: 0, end: 3, text: " 大家好,今天开会。", language: "zh"),
            .init(start: 4, end: 6, text: " 東京,大阪", language: "ja"),
        ], origin: origin).map(\.text)
        #expect(out == ["大家好，今天开会。", "東京,大阪"])
    }
}
