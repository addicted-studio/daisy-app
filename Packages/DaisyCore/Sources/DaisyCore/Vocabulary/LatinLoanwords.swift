// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LatinLoanwords.swift
//  DaisyCore
//
//  A loanword said in Russian that a recogniser wrote in English: «запиши
//  в backlog», «добавь сюда title», «картинка в Hero мелкая» (the cloud
//  stream, Bench/anglicisms, 24.12.2026: 20 of the 72 loanwords it
//  spoiled were this). The person said «бэклог», «тайтл», «хиро», and
//  that is what gets written.
//
//  Only a word of the list below, and only where it stands alone in a
//  Russian sentence. Left as it is:
//    • a word the person has in their vocabulary (a product called Hero);
//    • English said on purpose: another English word beside it («landing
//      page», «pull request»), or anywhere in the sentence a small-letter
//      English word that isn't of the list («сделай review этого pull
//      request» stays whole: half of it in Cyrillic would be worse than
//      either);
//    • a name of something on the screen or in the code: in quotes, all
//      in capitals, with a capital inside (PayWall), part of «title.png»
//      or «hero-image», or after a word that announces a name («кнопка
//      Submit», «поле title», «нажми Skip»);
//    • a text that isn't Russian. Ukrainian and Bulgarian spell these
//      words their own way («беклог»), so they are not touched.
//
//  Not in the list, though the Russian word exists, because the English
//  spelling is the usual one or is a name too: API, iOS, UI, UX, PR, QA,
//  SDK, URL, ID, PDF, OK, IT, AI, README, email, Wi-Fi, web (always
//  Latin); go, target, sketch, buffer, shift, messenger, stories, reels,
//  shorts, live, signal, notion, focus (a product, a key or a language);
//  case, select, request, screen, profile, branch, main, master, feature,
//  issue (a word of the code or of git more often than a loanword);
//  render (Render is a term of the built-in dictionary); shape (in 687
//  of Egor's dictations the rule made eleven changes, ten right and this
//  one wrong: Shape was a project).
//

import Foundation

public nonisolated enum LatinLoanwords {
    /// English spelling, then the word as Russians write it. Every
    /// Russian word here is one Bloom leaves alone
    /// (`BloomCandidates.holdsPlainWord`), so it isn't turned into a term
    /// a step later (`LatinLoanwordsTests`).
    static let pairs = """
    account аккаунт, update апдейт, upgrade апгрейд, approve апрув, upsell апсейл, asset ассет, outsource аутсорс,
    bug баг, bugfix багфикс, banner баннер, backup бэкап, backend бэкенд, backlog бэклог, benchmark бенчмарк,
    build билд, blur блюр, breakpoint брейкпоинт, brainstorm брейншторм, brandbook брендбук, brief бриф,
    briefing брифинг, boost буст, booster бустер, vibe вайб, webhook вебхук, workshop воркшоп, workout воркаут,
    gadget гаджет, guide гайд, guideline гайдлайн, grade грейд, dashboard дашборд, divider дивайдер,
    device девайс, deadline дедлайн, debug дебаг, default дефолт, digital диджитал, draft драфт,
    dropdown дропдаун, event ивент, impact импакт, invite инвайт, invoice инвойс, insight инсайт, input инпут,
    influencer инфлюенсер, campaign кампейн, custdev кастдев, quest квест, commit коммит, comment коммент,
    content контент, copywriter копирайтер, coach коуч, crash краш, creative креатив, cringe кринж, cache кэш,
    like лайк, lifehack лайфхак, laptop лаптоп, level левел, layout лейаут, label лейбл, landing лендинг,
    lead лид, limit лимит, loader лоадер, login логин, longread лонгрид, merge мерж, meetup митап,
    meeting митинг, mockup мокап, mute мьют, naming нейминг, networking нетворкинг, notebook ноутбук,
    overlay оверлей, offer оффер, onboarding онбординг, online онлайн, offline офлайн, padding паддинг,
    pattern паттерн, paywall пейвол, ping пинг, pitch питч, plugin плагин, placeholder плейсхолдер,
    playlist плейлист, podcast подкаст, popup попап, posting постинг, production продакшен, prod прод,
    prompt промпт, promocode промокод, props пропс, push пуш, random рандом, rebase ребейз, release релиз,
    rename ренейм, reply реплай, repost репост, research ресерч, reference референс,
    refactoring рефакторинг, retargeting ретаргетинг, retention ретеншн, roadmap роадмап, rollback роллбэк,
    suggest саджест, support саппорт, submit сабмит, swipe свайп, sale сейл, server сервер, service сервис,
    setup сетап, sync синк, skill скилл, skip скип, scope скоуп, screenshot скриншот, scroll скролл,
    slide слайд, slot слот, spam спам, sprint спринт, startup стартап, stage стейдж, state стейт,
    standup стендап, stream стрим, streamer стример, timeline таймлайн, timecode таймкод, title тайтл,
    tag тег, ticket тикет, teamlead тимлид, token токен, traction трекшн, traffic трафик, thread тред,
    trend тренд, trace трейс, trial триал, track трек, tooltip тултип, tutorial туториал, file файл, fake фейк,
    feed фид, feedback фидбэк, fix фикс, hotfix хотфикс, framework фреймворк, frame фрейм, freelance фриланс,
    frontend фронтенд, footer футер, hype хайп, header хедер, headline хедлайн, hate хейт, hater хейтер,
    hashtag хэштег, hover ховер, hosting хостинг, hostel хостел, hook хук, checkout чекаут, checkup чекап,
    check чек, challenge челлендж, shortcut шорткат, showcase шоукейс, export экспорт,
    import импорт, user юзер, username юзернейм, endpoint эндпоинт, item айтем, cinematic синематик,
    travel трэвел, shopping шопинг, storytelling сторителлинг, badge бейдж, adapter адаптер, addon аддон,
    alert алерт, upstream апстрим, uptime аптайм, output аутпут, bundle бандл, batch батч, baseline бейзлайн,
    billing биллинг, blocker блокер, boilerplate бойлерплейт, bottleneck боттлнек, browser браузер,
    background бэкграунд, widget виджет, workflow воркфлоу, warning варнинг, wrapper враппер,
    gameplay геймплей, glitch глитч, dump дамп, dataset датасет, debugger дебаггер, developer девелопер,
    devops девопс, disclaimer дисклеймер, domain домен, driver драйвер, instance инстанс, interface интерфейс,
    cluster кластер, connector коннектор, container контейнер, contributor контрибьютор, coworking коворкинг,
    callback колбэк, component компонент, config конфиг, cooldown кулдаун, launcher лаунчер, leasing лизинг,
    linter линтер, listing листинг, logout логаут, loot лут, marketplace маркетплейс, management менеджмент,
    merch мерч, middleware мидлвар, modal модал, monitoring мониторинг, overhead оверхед, overflow оверфлоу,
    outline аутлайн, pipeline пайплайн, parser парсер, patch патч, payload пейлоад, performance перформанс,
    picker пикер, player плеер, playbook плейбук, polling поллинг, postmortem постмортем, price прайс,
    pricing прайсинг, presale пресейл, preset пресет, provider провайдер, profit профит, proof пруф,
    pushback пушбэк, runtime рантайм, rendering рендеринг, report репорт, resize ресайз, response респонс,
    retry ретрай, reviewer ревьюер, recap рекап, refund рефанд, refresh рефреш, router роутер, routing роутинг,
    subtask сабтаск, sidebar сайдбар, summit саммит, sandbox сандбокс, scale скейл, slider слайдер,
    snapshot снапшот, snippet сниппет, source сорс, spinner спиннер, split сплит, spoiler спойлер,
    storage сторидж, switcher свитчер, timing тайминг, timeout таймаут, timer таймер, template темплейт,
    toggle тоггл, topic топик, transfer трансфер, trader трейдер, tracker трекер, training тренинг,
    trigger триггер, threshold трешхолд, tuning тюнинг, fundraising фандрайзинг, founder фаундер,
    folder фолдер, fallback фоллбэк, follower фолловер, fork форк, fulfillment фулфилмент, highlight хайлайт,
    hardcode хардкод, handler хендлер, helper хелпер, host хост, chart чарт, changelog чейнджлог,
    checkbox чекбокс, checklist чеклист, checkpoint чекпоинт, sharing шеринг, showroom шоурум, abuse абьюз,
    outreach аутрич, digest дайджест, cashback кэшбэк, collab коллаб, lifestyle лайфстайл, moodboard мудборд,
    openspace опенспейс, recruiter рекрутер, resale ресейл, restyling рестайлинг, speaker спикер,
    teambuilding тимбилдинг, fail фейл, flashmob флешмоб, foodcourt фудкорт, prank пранк, streak стрик,
    teammate тиммейт, bullying буллинг, gaslighting газлайтинг, abuser абьюзер, loser лузер, log лог,
    teamwork тимворк, deploy деплой, hotkey хоткей, pixel пиксель, review ревью, preview превью, emoji эмодзи,
    selfie селфи, smoothie смузи, party пати, good гуд, sorry сорри, please плиз, easy изи, cool кул,
    nice найс, wow вау, legacy легаси, fullstack фулстек, proxy прокси, community комьюнити, hero хиро
    """

    static let table: [String: String] = {
        var table: [String: String] = [:]
        for pair in pairs.split(whereSeparator: { $0 == "," || $0 == "\n" }) {
            let words = pair.split(separator: " ")
            if words.count == 2 { table[String(words[0])] = String(words[1]) }
        }
        return table
    }()

    /// Also a product of the built-in dictionary: the loanword only in
    /// small letters («в backlog»), the product with its capital.
    static let alsoProducts: Set<String> = ["backlog"]

    /// A word before a name of something on the screen or in the code:
    /// starts of words, so every case counts.
    private static let namingWords = [
        "кнопк", "вкладк", "пункт", "поле", "поля", "полю", "полем", "раздел", "меню", "папк", "экран", "страниц",
        "секци", "блок", "слов", "надпис", "назван", "называ", "заголов", "атрибут", "параметр", "свойств",
        "переменн", "функци", "метод", "класс", "компонент", "команд", "ключ", "колонк", "столб", "тег", "ветк",
        "файл", "статус", "режим", "нажм", "нажим", "нажат", "жми", "жмём", "жмем", "кликн", "тапн", "выбер",
        "выбир", "напиш", "введи", "ввест",
    ]

    /// The endings of a noun on a hard consonant, for a word a recogniser
    /// wrote as «backlog'е» or «backlogе».
    private static let endings: Set<String> = ["а", "у", "ом", "е", "ы", "и", "ов", "ам", "ами", "ах"]

    private static let chunkRegex = try! NSRegularExpression(pattern: "\\S+")
    private static let quotes = CharacterSet(charactersIn: "«»\"'`“”„‘’")
    private static let edgePunctuation = CharacterSet(charactersIn: ".,!?;:…—–()[]{}<>«»\"'`“”„‘’")
    private static let sentenceEnds = CharacterSet(charactersIn: ".!?…")

    private enum Kind {
        /// Russian, or anything without Latin letters.
        case other(isWord: Bool)
        /// A small-letter English word that isn't of the list, or a bit
        /// of code: English said on purpose.
        case english
        /// Latin with a capital or a digit: a name.
        case name
        /// A word of the list: what to write, and where its letters are.
        case loanword(written: String, range: NSRange, capital: Bool)
    }

    private struct Chunk {
        var kind: Kind
        var quoted = false
        /// Nothing but a space between this chunk and the one before it.
        var tight = true
        var endsSentence = false
        var lowered = ""
    }

    /// `text` with the listed loanwords a recogniser wrote in English
    /// written as they were said, and how many. `userOwned`: the person's
    /// vocabulary, lowercased (`DictationRules.ownedWords`).
    public static func apply(to text: String, userOwned: Set<String> = []) -> (text: String, fixes: Int) {
        guard text.unicodeScalars.contains(where: { $0.isASCII && $0.properties.isAlphabetic }),
              SpokenAbbreviations.looksRussian(text) else { return (text, 0) }
        // A short line of Ukrainian or Bulgarian may have no letter that tells.
        if let language = LanguageDetector.detect(text), language != "ru" { return (text, 0) }
        let ns = text as NSString
        var sentences: [[Chunk]] = [[]]
        var afterNewline = false
        var last = 0
        for match in chunkRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // A new line ends a sentence too.
            if ns.substring(with: NSRange(location: last, length: match.range.location - last)).contains("\n") {
                afterNewline = true
            }
            last = match.range.location + match.range.length
            if afterNewline, sentences.last?.isEmpty == false { sentences.append([]) }
            afterNewline = false
            let chunk = classify(ns, match.range, userOwned: userOwned)
            sentences[sentences.count - 1].append(chunk)
            if chunk.endsSentence { sentences.append([]) }
        }

        var replacements: [(NSRange, String)] = []
        for sentence in sentences {
            var russian = 0, latin = 0, english = false
            for chunk in sentence {
                switch chunk.kind {
                case .other(let isWord): if isWord { russian += 1 }
                case .english: english = true; latin += 1
                case .name, .loanword: latin += 1
                }
            }
            guard !english, russian >= 2, russian > latin else { continue }
            for (index, chunk) in sentence.enumerated() {
                guard case .loanword(let written, let range, let capital) = chunk.kind, !chunk.quoted else { continue }
                // Another English word right beside it: English said on purpose.
                if index > 0, chunk.tight, isLatin(sentence[index - 1].kind) { continue }
                if index + 1 < sentence.count, sentence[index + 1].tight, isLatin(sentence[index + 1].kind) { continue }
                // «кнопка Submit», «поле title»: a name, not a word.
                if index > 0, chunk.tight,
                   namingWords.contains(where: { sentence[index - 1].lowered.hasPrefix($0) }) { continue }
                // A capital in the middle of a sentence is the recogniser's
                // guess; at the start of one it is the sentence's.
                let word = capital && index == 0 ? written.prefix(1).uppercased() + written.dropFirst() : written
                replacements.append((range, word))
            }
        }
        guard !replacements.isEmpty else { return (text, 0) }
        let out = NSMutableString(string: text)
        for (range, word) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            out.replaceCharacters(in: range, with: word)
        }
        return (out as String, replacements.count)
    }

    private static func isLatin(_ kind: Kind) -> Bool {
        if case .other = kind { return false }
        return true
    }

    private static func classify(_ ns: NSString, _ range: NSRange, userOwned: Set<String>) -> Chunk {
        let raw = ns.substring(with: range) as NSString
        var start = 0, end = raw.length
        while start < end, let s = Unicode.Scalar(raw.character(at: start)), edgePunctuation.contains(s) { start += 1 }
        while end > start, let s = Unicode.Scalar(raw.character(at: end - 1)), edgePunctuation.contains(s) { end -= 1 }
        let lead = raw.substring(to: start), trail = raw.substring(from: end)
        let core = raw.substring(with: NSRange(location: start, length: end - start))
        var chunk = Chunk(kind: .other(isWord: false))
        chunk.quoted = lead.unicodeScalars.contains(where: quotes.contains)
            || trail.unicodeScalars.contains(where: quotes.contains)
        chunk.tight = lead.isEmpty
        chunk.endsSentence = trail.unicodeScalars.contains(where: sentenceEnds.contains)
        chunk.lowered = core.lowercased()
        let scalars = Array(core.unicodeScalars)
        func isLatinLetter(_ s: Unicode.Scalar) -> Bool { s.isASCII && s.properties.isAlphabetic }
        guard scalars.contains(where: isLatinLetter) else {
            chunk.kind = .other(isWord: scalars.contains(where: { $0.properties.isAlphabetic }))
            return chunk
        }
        // The Latin letters at the front, then perhaps a Russian ending.
        let head = scalars.prefix(while: isLatinLetter)
        var rest = Array(scalars.dropFirst(head.count))
        if let mark = rest.first, "'’-".unicodeScalars.contains(mark) { rest.removeFirst() }
        let ending = String(String.UnicodeScalarView(rest))
        let word = String(String.UnicodeScalarView(head))
        let lowered = word.lowercased()
        let hasCapitalInside = word.dropFirst().contains(where: \.isUppercase)
        let isName = hasCapitalInside || scalars.contains(where: { $0.properties.numericType != nil })
        if head.count == scalars.count || endings.contains(ending),
           !hasCapitalInside, !userOwned.contains(lowered), let written = table[lowered],
           !(alsoProducts.contains(lowered) && word != lowered),
           ending.isEmpty || BloomCandidates.isLoanword(written + ending) {
            chunk.kind = .loanword(written: written + ending,
                                   range: NSRange(location: range.location + start, length: end - start),
                                   capital: word.first?.isUppercase == true)
        } else if isName || word.first?.isUppercase == true {
            chunk.kind = .name
        } else {
            chunk.kind = .english
        }
        return chunk
    }
}
