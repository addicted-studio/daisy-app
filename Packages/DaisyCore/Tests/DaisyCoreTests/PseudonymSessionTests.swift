// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
import Foundation
import Testing
@testable import DaisyCore

@Suite("Pseudonyms: what leaves the phone for a provider")
struct PseudonymSessionTests {
    @Test func contactsAreReversibleSecretsAndCardsAreGone() {
        var session = PseudonymSession(detectNamedEntities: false)
        let sent = session.protect("""
        Email jane@example.com or call +1 (415) 555-2671.
        Open https://example.com/private and use api_key=supersecretvalue.
        The card is 4111 1111 1111 1111.
        Email jane@example.com again.
        """)
        #expect(!sent.contains("jane@example.com"))
        #expect(!sent.contains("415"))
        #expect(!sent.contains("supersecretvalue"))
        #expect(!sent.contains("4111 1111 1111 1111"))
        #expect(sent.components(separatedBy: "[[DAISY_EMAIL_001]]").count == 3)
        #expect(sent.contains("[[REDACTED_SECRET]]"))
        #expect(sent.contains("[[REDACTED_PAYMENT_CARD]]"))

        let back = session.restore(MeetingSummary(
            summary: "Write [[DAISY_EMAIL_001]]",
            sections: [SummarySection(title: "Contacts", bullets: [SummaryBullet(text: "Call [[DAISY_PHONE_001]]")])],
            actionItems: ["See [[DAISY_URL_001]]"],
            clientFollowUp: ""))
        #expect(back.summary == "Write jane@example.com")
        #expect(back.sections[0].bullets[0].text == "Call +1 (415) 555-2671")
        #expect(back.actionItems[0] == "See https://example.com/private")

        let report = session.report
        #expect(report.redactedOccurrences == 2)
        #expect(report.replacementsByKind[.email] == 1)
        #expect(report.replacementsByKind[.phone] == 1)
    }

    /// The first user's meeting, 23.09 — Russian, where `NLTagger` sees
    /// almost no names. The people Daisy already knows go by dictionary,
    /// in every case form.
    @Test func knownRussianNamesGoInEveryCase() {
        var session = PseudonymSession(detectNamedEntities: false,
                                       knownPeople: ["Влад", "Мария Иванова", "Кирилл", "Алина"])
        let sent = session.protect("""
        Привет, Влад! Я решила тебе отдать этих ребят. Кирилл, добрый день!
        Передай Владу, что с Владом всё согласовали. У Марии есть вопрос к Алине.
        Мария Иванова пришлёт договор Кириллу.
        """)
        for name in ["Влад", "Владу", "Владом", "Кирилл", "Кириллу", "Марии", "Алине", "Мария Иванова"] {
            #expect(!sent.contains(name), "\(name) left the phone")
        }
        // «Владимир» is not «Влад»: a stem is matched with its endings only.
        var other = PseudonymSession(detectNamedEntities: false, knownPeople: ["Влад"])
        #expect(other.protect("Владимир Петрович").contains("Владимир"))

        let back = session.restore("Договорились: [[DAISY_PERSON_001]] и [[daisy_person_002]] созвонятся.")
        #expect(back == "Договорились: Влад и Мария Иванова созвонятся.")
        #expect(!PseudonymSession.containsUnrestoredMarker(back))
    }

    /// 29.11: Chinese and Japanese write words without spaces, so the
    /// letter boundary the Russian forms need kept every known name in
    /// a zh or ja meeting from being found — they went to the cloud as is.
    @Test func chineseNamesAreFoundWithoutSpacesAround() {
        let text = "王伟负责预算，李娜下周把报告发给王伟。"
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["王伟", "李娜"])
        let sent = session.protect(text)
        #expect(!sent.contains("王伟") && !sent.contains("李娜"), "\(sent)")
        #expect(sent.contains("负责预算"))
        #expect(session.restore(sent) == text)
    }

    @Test func japaneseNamesAreFoundBeforeHonorificsAndParticles() {
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["田中 太郎", "佐々木"])
        let sent = session.protect("田中さんが資料を送ります。佐々木さんは田中太郎と話しました。")
        for name in ["田中", "太郎", "佐々木"] {
            #expect(!sent.contains(name), "\(name) left the device: \(sent)")
        }
        #expect(sent.contains("さんが資料を送ります"))
        // The whole name comes back whole; a piece comes back as the
        // whole name, as «Марии» does for «Мария Иванова».
        #expect(session.restore(sent) == "田中 太郎さんが資料を送ります。佐々木さんは田中 太郎と話しました。")
    }

    /// Without spaces a piece of a longer name is matched only before an
    /// honorific: 未来 is a given name and the word «future», and the
    /// piece would come back as the whole name — «田中 未来の計画».
    @Test func aPieceOfAChineseOrJapaneseNameNeedsAnHonorific() {
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["田中 未来", "まい"])
        let sent = session.protect("未来の計画について未来さんと話した。住まいの話。まいさんも来た。")
        #expect(sent.contains("未来の計画") && sent.contains("住まい"), "\(sent)")
        #expect(!sent.contains("未来さん") && !sent.contains("まいさん"), "\(sent)")
        #expect(session.restore(sent).contains("未来の計画について"))
    }

    /// 约翰·史密斯: the middle dot belongs to the name, so the whole
    /// form is matched and restored once, not as two pieces.
    @Test func aChineseNameWithAMiddleDotIsOneName() {
        let text = "我们和约翰·史密斯说好了。"
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["约翰·史密斯"])
        let sent = session.protect(text)
        #expect(!sent.contains("约翰") && !sent.contains("史密斯"), "\(sent)")
        #expect(session.restore(sent) == text)
    }

    /// A foreign name in a CJK sentence is written right against it.
    @Test func aLatinNameRightAgainstCJKTextIsFound() {
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["John", "Anna"])
        let sent = session.protect("John说他明天发合同。Annaさんが来ます。John씨가 왔다.")
        #expect(!sent.contains("John") && !sent.contains("Anna"), "\(sent)")
    }

    /// Whisper writes Korean particles and titles onto the name: 김민수씨가.
    /// Before the name a space is still required, so 민수 is not found
    /// inside 이민수, another person.
    @Test func koreanNamesAreFoundWithParticlesAttached() {
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["김민수"])
        let sent = session.protect("김민수씨가 회의를 시작했습니다. 김민수 씨가 발표했어요. 김민수는 내일 옵니다.")
        #expect(!sent.contains("김민수"), "\(sent)")
        #expect(sent.contains("씨가 회의를"))

        var given = PseudonymSession(detectNamedEntities: false, knownPeople: ["민수"])
        #expect(given.protect("이민수가 왔다").contains("이민수"))
        #expect(!given.protect("어제 민수가 왔다").contains("민수"))
    }

    /// The CJK change must leave Latin and Cyrillic as they were: a name
    /// is never found inside another word, and two letters are no name.
    @Test func latinAndCyrillicNamesStillNeedWordBoundaries() {
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["Anna", "Анна", "Li"])
        let sent = session.protect("Annabel and Joanna met Anna's team. Жанна и Аннета, а Анне позвоню. Li Wei.")
        #expect(sent.contains("Annabel") && sent.contains("Joanna"))
        #expect(!sent.contains("Anna's"))
        #expect(sent.contains("Жанна") && sent.contains("Аннета"))
        #expect(!sent.contains("Анне "))
        #expect(sent.contains("Li Wei"))
    }

    @Test func oneNameSharedByTwoPeopleIsLeftToTheFullForms() {
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["Анна Смирнова", "Анна Козлова"])
        let sent = session.protect("Анна Смирнова и Анна Козлова. Анна опоздала.")
        #expect(!sent.contains("Смирнова") && !sent.contains("Козлова"))
        #expect(sent.contains("Анна опоздала"))
    }

    @Test func aSecretURLIsNeverRestored() {
        let url = "https://example.com/callback?access_token=topsecret123456"
        var session = PseudonymSession(detectNamedEntities: false)
        let sent = session.protect("Open \(url)")
        #expect(!sent.contains(url))
        #expect(!session.restore(sent).contains(url))
        #expect(PseudonymSession.containsUnrestoredMarker(session.restore(sent)))
    }

    @Test func markersComeBackEvenWhenTheModelMangledThem() {
        var session = PseudonymSession(detectNamedEntities: false, knownPeople: ["Влад"])
        _ = session.protect("Влад")
        #expect(session.restore("[[ daisy_PERSON_001 ]] сказал") == "Влад сказал")
    }
}
