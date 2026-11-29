// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MeetingRecap.swift
//  DaisyCore
//
//  Backlog 24 М-1: the recap the people who were there get — decisions,
//  then the steps with who and by when, then one line inviting
//  corrections; in the meeting's language, nothing from the transcript.
//  One text for the phone and the Mac.
//
//  29.11: every language the summary is written in, not only Russian
//  and English. The decisions and steps are the summary's text, in the
//  meeting's language unless the person pinned a summary language
//  (`SummaryPrompt.meetingSystemInstructions`), so a Japanese meeting
//  used to get Japanese bullets under English headings. The words this
//  file adds — the headings, «by», the closing line — now follow the
//  same twelve languages, chosen from that text first
//  (`Language(actions:detectedLocale:transcript:setting:)`); anything
//  else stays English.
//

import Foundation

public nonisolated enum MeetingRecap {
    /// The meeting's language, for text that leaves the device.
    public enum Language: Equatable, Sendable, CaseIterable {
        case english, russian, ukrainian, polish, spanish, french, german, italian, portuguese
        case japanese, korean
        /// Whisper and `LanguageDetector` say only `zh`; that is Simplified.
        /// Traditional only when the identifier names it.
        case chineseSimplified, chineseTraditional

        /// `ru`, `ru-RU`, `ja_JP`, `zh-Hant`… — the meeting's
        /// `detected_locale` or the pinned transcription language. A code
        /// the summary has no branch for, `auto` or nothing is English.
        public init(locale: String?) {
            let parts = (locale ?? "").lowercased()
                .split(whereSeparator: { $0 == "-" || $0 == "_" })
                .map(String.init)
            switch parts.first ?? "" {
            case "ru": self = .russian
            case "uk": self = .ukrainian
            case "pl": self = .polish
            case "es": self = .spanish
            case "fr": self = .french
            case "de": self = .german
            case "it": self = .italian
            case "pt": self = .portuguese
            case "ja": self = .japanese
            case "ko": self = .korean
            case "zh":
                let traditional = parts.dropFirst().contains { ["hant", "tw", "hk", "mo"].contains($0) }
                self = traditional ? .chineseTraditional : .chineseSimplified
            default: self = .english
            }
        }

        /// The language of the recap that carries `actions`. The decisions
        /// and steps are the summary's text, written in the summary
        /// language — the meeting's own unless the person pinned another
        /// one — so the words added around them are taken from that text
        /// first: a Russian meeting summarized in English gets English
        /// headings over its English bullets. Too little text to tell →
        /// what Whisper heard (`detected_locale`), else what the
        /// transcript reads as (sessions from before the field, imports),
        /// else the pinned transcription language. That last one is a
        /// SETTING and reads `auto` for most people: on the Mac it alone
        /// sent every recap in English, Russian meetings included, until
        /// 29.11.
        public init(actions: [ActionItem], detectedLocale: String?, transcript: String, setting: String?) {
            let shown = actions.filter { $0.status?.state != .dismissed && ($0.kind == .decision || $0.kind.isActionable) }
            let heard = detectedLocale?.trimmingCharacters(in: .whitespaces)
            if let written = LanguageDetector.detect(shown.map(\.text).joined(separator: "\n")) {
                self.init(locale: written)
            } else if let heard, !heard.isEmpty {
                self.init(locale: heard)
            } else if let read = LanguageDetector.detect(transcript) {
                self.init(locale: read)
            } else {
                self.init(locale: setting)
            }
        }

        var locale: Locale { Locale(identifier: localeIdentifier) }

        private var localeIdentifier: String {
            switch self {
            case .english: "en_US"
            case .russian: "ru_RU"
            case .ukrainian: "uk_UA"
            case .polish: "pl_PL"
            case .spanish: "es_ES"
            case .french: "fr_FR"
            case .german: "de_DE"
            case .italian: "it_IT"
            case .portuguese: "pt_BR"
            case .japanese: "ja_JP"
            case .korean: "ko_KR"
            case .chineseSimplified: "zh_Hans_CN"
            case .chineseTraditional: "zh_Hant_TW"
            }
        }

        var decidedHeading: String {
            switch self {
            case .english: "Decided:"
            case .russian: "Решили:"
            case .ukrainian: "Вирішили:"
            case .polish: "Decyzje:"
            case .spanish: "Decisiones:"
            case .french: "Décisions\u{00A0}:"
            case .german: "Entscheidungen:"
            case .italian: "Decisioni:"
            case .portuguese: "Decisões:"
            case .japanese: "決定事項："
            case .korean: "결정 사항:"
            case .chineseSimplified: "决定："
            case .chineseTraditional: "決定："
            }
        }

        var nextStepsHeading: String {
            switch self {
            case .english: "Next steps:"
            case .russian: "Дальше:"
            case .ukrainian: "Далі:"
            case .polish: "Dalsze kroki:"
            case .spanish: "Próximos pasos:"
            case .french: "Prochaines étapes\u{00A0}:"
            case .german: "Nächste Schritte:"
            case .italian: "Prossimi passi:"
            case .portuguese: "Próximos passos:"
            case .japanese: "今後の対応："
            case .korean: "다음 단계:"
            case .chineseSimplified: "后续步骤："
            case .chineseTraditional: "後續步驟："
            }
        }

        var closingLine: String {
            switch self {
            case .english: "If anything is off, let me know and I'll fix it."
            case .russian: "Если что-то не так — напишите, поправлю."
            case .ukrainian: "Якщо щось не так — напишіть, виправлю."
            case .polish: "Jeśli coś się nie zgadza, dajcie znać, a poprawię."
            case .spanish: "Si algo no está bien, avísenme y lo corrijo."
            case .french: "Si quelque chose ne va pas, dites-le-moi et je corrigerai."
            case .german: "Wenn etwas nicht stimmt, sagen Sie mir Bescheid, dann korrigiere ich es."
            case .italian: "Se qualcosa non torna, fatemelo sapere e correggo."
            case .portuguese: "Se algo não estiver certo, avisem que eu corrijo."
            case .japanese: "内容に誤りがあればお知らせください。修正します。"
            case .korean: "잘못된 내용이 있으면 알려 주세요. 수정하겠습니다."
            case .chineseSimplified: "如有不对之处，请告诉我，我来修改。"
            case .chineseTraditional: "如有不對之處，請告訴我，我來修改。"
            }
        }

        /// «by 3 Oct», «до 3 окт», «10月3日まで» — the word goes where
        /// the language puts it.
        func due(_ day: String) -> String {
            switch self {
            case .english: "by \(day)"
            case .russian: "до \(day)"
            case .ukrainian: "до \(day)"
            case .polish: "do \(day)"
            case .spanish: "para el \(day)"
            case .french: "d’ici le \(day)"
            case .german: "bis \(day)"
            case .italian: "entro il \(day)"
            case .portuguese: "até \(day)"
            case .japanese: "\(day)まで"
            case .korean: "\(day)까지"
            case .chineseSimplified, .chineseTraditional: "\(day)前"
            }
        }

        /// Between the owner and the date.
        var listSeparator: String {
            switch self {
            case .japanese: "、"
            case .chineseSimplified, .chineseTraditional: "，"
            default: ", "
            }
        }

        /// The owner words that mean the person sending — the prompt asks
        /// for "me", and a model writing every word in the meeting's
        /// language may translate it.
        var selfOwners: Set<String> {
            var words: Set<String> = ["me", "i", "я"]
            switch self {
            case .english, .russian, .ukrainian: break
            case .polish: words.formUnion(["ja", "mnie"])
            case .spanish: words.formUnion(["yo", "mí"])
            case .french: words.formUnion(["moi", "je"])
            case .german: words.formUnion(["ich", "mir", "mich"])
            case .italian: words.formUnion(["io", "me"])
            case .portuguese: words.formUnion(["eu", "mim"])
            case .japanese: words.formUnion(["私", "わたし", "自分", "僕", "俺"])
            case .korean: words.formUnion(["나", "저", "본인"])
            case .chineseSimplified, .chineseTraditional: words.formUnion(["我", "本人"])
            }
            return words
        }
    }

    /// Everyone the event had, minus the person sending; else the people
    /// named in the steps who have an address.
    public static func recipients(eventEmails: [String], ownEmails: [String], leadEmails: [String]) -> [String] {
        let own = Set(ownEmails.map { $0.lowercased() })
        let source = eventEmails.isEmpty ? leadEmails : eventEmails
        var seen = Set<String>()
        return source.filter { !own.contains($0.lowercased()) && seen.insert($0.lowercased()).inserted }
    }

    public static func subject(title: String, date: Date?, language: Language) -> String {
        guard let date else { return title }
        return "\(title) — \(date.formatted(.dateTime.day().month(.wide).locale(language.locale)))"
    }

    public static func body(actions: [ActionItem], language: Language) -> String {
        let decisions = actions.filter { $0.kind == .decision && $0.status?.state != .dismissed }
        let steps = actions.filter { $0.kind.isActionable && $0.status?.state != .dismissed }
        var parts: [String] = []
        if !decisions.isEmpty {
            parts.append(language.decidedHeading + "\n"
                         + decisions.map { "• " + $0.text }.joined(separator: "\n"))
        }
        if !steps.isEmpty {
            parts.append(language.nextStepsHeading + "\n"
                         + steps.map { "• " + stepLine($0, language: language) }.joined(separator: "\n"))
        }
        parts.append(language.closingLine)
        return parts.joined(separator: "\n\n")
    }

    /// «Send the deck — Maria, by 3 Oct».
    public static func stepLine(_ action: ActionItem, language: Language) -> String {
        var tail: [String] = []
        if let owner = action.owner, !language.selfOwners.contains(owner.lowercased()) { tail.append(owner) }
        if let due = action.dueDate {
            let day = due.formatted(.dateTime.day().month(.abbreviated).locale(language.locale))
            tail.append(language.due(day))
        }
        return tail.isEmpty ? action.text : "\(action.text) — \(tail.joined(separator: language.listSeparator))"
    }

    /// The steps alone, as one text, no greeting.
    public static func stepsText(actions: [ActionItem], language: Language) -> String {
        actions.filter { $0.kind.isActionable && $0.status?.state != .dismissed }
            .map { "• " + stepLine($0, language: language) }
            .joined(separator: "\n")
    }
}
