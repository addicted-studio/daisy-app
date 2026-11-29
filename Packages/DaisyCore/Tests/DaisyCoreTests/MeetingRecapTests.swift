// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MeetingRecapTests.swift
//  DaisyCoreTests
//
//  Backlog 24 М-1: one recap text for the phone and the Mac.
//

import Foundation
import Testing
@testable import DaisyCore

@Suite("Meeting recap")
struct MeetingRecapTests {
    @Test func decisionsThenStepsThenOneLineInTheMeetingsLanguage() {
        let actions = [
            ActionItem(text: "Берём тариф Pro", kind: .decision),
            ActionItem(text: "Прислать договор", kind: .email, owner: "Мария", due: "2026-10-03"),
            ActionItem(text: "Не наше", kind: .task, status: .init(state: .dismissed)),
        ]
        let body = MeetingRecap.body(actions: actions, language: .russian)
        #expect(body.hasPrefix("Решили:\n• Берём тариф Pro"))
        #expect(body.contains("• Прислать договор — Мария, до 3 окт"))
        #expect(!body.contains("Не наше"))
        #expect(MeetingRecap.recipients(eventEmails: ["me@x.io", "a@b.c"], ownEmails: ["ME@x.io"], leadEmails: []) == ["a@b.c"])
        #expect(MeetingRecap.stepsText(actions: actions, language: .english).hasPrefix("• Прислать договор — Мария, by"))
    }

    /// 29.11: the summary is written in the meeting's language, so the
    /// bullets were Japanese under English headings. The words the recap
    /// adds follow the meeting now.
    @Test func japaneseKoreanAndChineseMeetingsGetTheirOwnWords() {
        func actions(_ decision: String, _ step: String, owner: String) -> [ActionItem] {
            [ActionItem(text: decision, kind: .decision),
             ActionItem(text: step, kind: .email, owner: owner, due: "2026-10-03")]
        }

        let ja = MeetingRecap.body(actions: actions("Proプランにする", "契約書を送る", owner: "田中"),
                                   language: MeetingRecap.Language(locale: "ja"))
        #expect(ja.hasPrefix("決定事項：\n• Proプランにする"), "\(ja)")
        #expect(ja.contains("今後の対応：\n• 契約書を送る — 田中、10月3日まで"), "\(ja)")
        #expect(ja.hasSuffix("修正します。"))
        #expect(!ja.contains("Decided") && !ja.contains("by "))

        let ko = MeetingRecap.body(actions: actions("Pro 요금제로 결정", "계약서 보내기", owner: "김민수"),
                                   language: MeetingRecap.Language(locale: "ko"))
        #expect(ko.hasPrefix("결정 사항:\n• Pro 요금제로 결정"), "\(ko)")
        #expect(ko.contains("다음 단계:\n• 계약서 보내기 — 김민수, 10월 3일까지"), "\(ko)")

        let zh = MeetingRecap.body(actions: actions("选择 Pro 套餐", "发送合同", owner: "王伟"),
                                   language: MeetingRecap.Language(locale: "zh"))
        #expect(zh.hasPrefix("决定：\n• 选择 Pro 套餐"), "\(zh)")
        #expect(zh.contains("后续步骤：\n• 发送合同 — 王伟，10月3日前"), "\(zh)")
        #expect(zh.hasSuffix("我来修改。"))

        #expect(MeetingRecap.Language(locale: "zh-Hant") == .chineseTraditional)
        #expect(MeetingRecap.Language(locale: "zh_TW") == .chineseTraditional)
        #expect(MeetingRecap.Language(locale: "zh-Hans") == .chineseSimplified)
        #expect(MeetingRecap.Language(locale: "ja-JP") == .japanese)
        #expect(MeetingRecap.Language(locale: "ru-RU") == .russian)
        #expect(MeetingRecap.Language(locale: "de") == .german)
    }

    @Test func aLanguageTheSummaryDoesNotKnowStaysEnglish() {
        for locale in ["nl", "auto", "", nil, "xx-YY"] as [String?] {
            #expect(MeetingRecap.Language(locale: locale) == .english, "\(locale ?? "nil")")
        }
        let body = MeetingRecap.body(actions: [ActionItem(text: "Besluit", kind: .decision)],
                                     language: MeetingRecap.Language(locale: "nl"))
        #expect(body.hasPrefix("Decided:\n• Besluit"))
        #expect(body.hasSuffix("let me know and I'll fix it."))
    }

    /// The prompt asks for owner "me"; a model writing every word in
    /// Japanese may write 私. Either way the sender is not named.
    @Test func theSenderIsNotNamedInTheirOwnLanguage() {
        let step = ActionItem(text: "資料を送る", kind: .task, owner: "私")
        #expect(MeetingRecap.stepLine(step, language: .japanese) == "資料を送る")
        let russian = ActionItem(text: "Отправить", kind: .task, owner: "я")
        #expect(MeetingRecap.stepLine(russian, language: .english) == "Отправить")
    }

    /// The Mac's `locale` is the transcription setting, `auto` for most
    /// people. The recap follows the text it carries first, then the
    /// language heard, then the transcript itself.
    @Test func theRecapFollowsItsOwnTextThenTheLanguageHeard() {
        let russian = "Добрый день, коллеги. Сегодня обсуждаем бюджет на следующий квартал и сроки по договору."
        func language(_ actions: [ActionItem], _ detected: String?, _ transcript: String, _ setting: String) -> MeetingRecap.Language {
            MeetingRecap.Language(actions: actions, detectedLocale: detected, transcript: transcript, setting: setting)
        }
        // A Russian meeting summarized in English: the bullets are English.
        let english = [ActionItem(text: "We go with the Pro plan for the whole team", kind: .decision),
                       ActionItem(text: "Send the signed contract to the client", kind: .email)]
        #expect(language(english, "ru", russian, "auto") == .english)
        // Too little text to tell: what was heard, then the transcript, then the setting.
        let short = [ActionItem(text: "Pro", kind: .decision)]
        #expect(language(short, "ja", russian, "auto") == .japanese)
        #expect(language(short, nil, russian, "auto") == .russian)
        #expect(language([], "", russian, "en") == .russian)
        #expect(language([], nil, "", "de") == .german)
        #expect(language([], nil, "", "auto") == .english)
        // A dismissed step is not in the recap and does not vote.
        let dismissed = [ActionItem(text: "We go with the Pro plan for the whole team", kind: .task,
                                    status: .init(state: .dismissed))]
        #expect(language(dismissed, "ru", russian, "auto") == .russian)
    }
}
