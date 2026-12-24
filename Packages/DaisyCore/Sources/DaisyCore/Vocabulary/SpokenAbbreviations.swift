// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SpokenAbbreviations.swift
//  DaisyCore
//
//  Russian abbreviations said aloud, written the way they are written
//  (Egor, 30.11.2026: «Мне надо заполнить ИНН и ОГРНИП» came out as
//  «Мне надо заполнить НН и Огорниб»).
//
//  A recogniser hears letter names, not an abbreviation. Parakeet v3
//  writes most of them in capitals by itself («НДС», «ИП», «НДФЛ») and
//  misses in a few regular ways, measured on 32 clips the same day:
//    • the case: «Кпп», «усн», «Мрот», «Пао»;
//    • the cut between words: «О ГРН», «ИННОГРН ИП», «КБ КОКТМО»;
//    • a letter of a long one: «Огорниб», «НН».
//  Whisper makes the same kinds of mistakes less often («ИННОГРНИП»,
//  «КБКО КТМО», «оквыд»). FluidAudio's vocabulary boosting can't carry a
//  Cyrillic term (its keyword spotter is the English parakeet-ctc-110m),
//  so for Parakeet a rule over the text is the only route, as it is for
//  product names (`BrandCorrections`). What a recogniser turned into
//  ordinary words («СНИЛС и» → «снился», «ОКВЭД» → «опыт») is not
//  something a rule can know; that is left alone.
//
//  The table is the whole of the data; every form a rule accepts is built
//  from it, and a wrong capital is worse than a missed one:
//    • only whole words, never a part of one («Инна», «Бикбаев»,
//      «принцип», «ипотека» are not touched);
//    • a form that is also a Russian word is not in the table at all
//      («по» for ПО, «кэп» for КЭП, «гости» for ГОСТ + «и»), and «ооо»
//      is never capitalised: it is also a sigh;
//    • letter names said apart («и эн эн») count only with two consonant
//      names in them, so «и пэ», «а о» stay as they are;
//    • capitals are re-cut only around a run of capitals that is not an
//      abbreviation itself («ИННОГРН», «ГРН»), never between two that
//      are («О АО», «С НДС», «ОГРН ИП», «ОК ПО»), never from a
//      preposition that opens a sentence («С ТС», «К ПП»), and one word
//      only into pieces of three letters or more («КПРФ» is not КП РФ);
//    • a name is not an abbreviation: «Парк Инн» in the middle of a
//      sentence stays, and so do «налог.рф» and the initial in «КП П.
//      Иванову»;
//    • text that is plainly not Russian (Ukrainian, Belarusian, Serbian,
//      Kazakh letters, a Bulgarian «ъ») is not touched: «бик» is a bull
//      there and «гост» a guest;
//    • the person's own vocabulary wins: a word they have a rule or a
//      term for is theirs, and the built-in entry stands down.
//
//  Everything runs on the device; no model is involved.
//

import Foundation

public nonisolated enum SpokenAbbreviations {

    // MARK: - The table

    /// One abbreviation and how it is said.
    public struct Entry: Sendable {
        enum Reading: Sendable {
            /// Said letter by letter: «и-эн-эн». The spoken forms are
            /// built from the letters' names.
            case letters
            /// Said as a word: «снилс», «бик».
            case word
            /// Written in capitals by the recognisers already, and its
            /// lowercase is not safe to capitalise («ооо»). Known only so
            /// that a run of capitals can be cut at it.
            case known
        }

        /// How it is written: «ОГРНИП».
        public let written: String
        let reading: Reading
        /// Case endings it takes when said as a word: «снилса» → «СНИЛСа».
        let endings: [String]
        /// Other ways a recogniser has written it, one word each. All
        /// lowercase: matched in any case. With a capital in it: matched
        /// exactly as written («НН» is ИНН, «нн» is nothing).
        let heardAs: [String]
        /// A whole lowercase word, as an ICU pattern, for the one long
        /// abbreviation recognisers spell a new way every time.
        let pattern: String?
    }

    private static func letters(_ written: String, heardAs: [String] = [], pattern: String? = nil) -> Entry {
        Entry(written: written, reading: .letters, endings: [], heardAs: heardAs, pattern: pattern)
    }

    private static func word(_ written: String, endings: [String] = [], heardAs: [String] = []) -> Entry {
        Entry(written: written, reading: .word, endings: endings, heardAs: heardAs, pattern: nil)
    }

    private static func known(_ written: String) -> Entry {
        Entry(written: written, reading: .known, endings: [], heardAs: [], pattern: nil)
    }

    /// «СНИЛСа, СНИЛСу, СНИЛСом…»: after a hard consonant.
    private static let hardEndings = ["а", "у", "ом", "е", "ы", "ов", "ам", "ами", "ах"]
    /// «БИКи»: «и», not «ы», after к.
    private static let velarEndings = ["а", "у", "ом", "е", "и", "ов", "ам", "ами", "ах"]

    /// Business and paperwork abbreviations. To add one: a line here, and
    /// a look at `SpokenAbbreviationsTests` — the table is checked there
    /// for forms that two entries share and for forms that are words.
    public static let entries: [Entry] = [
        // Реквизиты
        letters("ИНН", heardAs: ["НН", "ЕНН"]),
        letters("КПП"),
        letters("ОГРН", heardAs: ["АГРН"]),
        // «огрнип», «огорниб», «огэрэнип», «агрнип»: о, г, р, н, и, п in
        // this order, a reduced vowel between the consonants, the last
        // one voiced or not. No Russian word fits.
        letters("ОГРНИП", pattern: "[оа]г[оаэеы]?р[оаэеы]?н[иы][пб]э?"),
        word("БИК", endings: velarEndings),
        letters("ОКПО"),
        word("ОКВЭД", endings: hardEndings, heardAs: ["оквед", "оквыд"]),
        letters("ОКТМО"),
        word("ОКАТО"),
        letters("КБК"),
        word("СНИЛС", endings: hardEndings),
        word("ФИО"),
        // Формы
        letters("ИП"),
        known("ООО"),
        word("АО"),
        word("ПАО"),
        word("ЗАО"),
        word("ОАО"),
        letters("НКО"),
        // Налоги
        letters("НДС"),
        letters("НДФЛ"),
        letters("УСН"),
        // «с OSNO на PSN»: the cloud stream writes it in Latin letters when it
        // is told no names (24.12.2026), and Bloom then offered УСН for it.
        word("ОСНО", heardAs: ["osno"]),
        letters("НПД"),
        letters("ЕНС"),
        letters("ЕНП"),
        word("МРОТ", endings: hardEndings),
        // Ведомства и реестры
        letters("ФНС", heardAs: ["фээнэс", "фэнээс"]),
        letters("ИФНС", heardAs: ["ифээнэс"]),
        letters("СФР", heardAs: ["сэфээр", "сэфэр"]),
        letters("ПФР", heardAs: ["пэфээр", "пэфэр"]),
        letters("ФСС", heardAs: ["фээсэс", "фэсэс"]),
        word("ЕГРЮЛ", endings: hardEndings, heardAs: ["егриул"]),
        word("ЕГРИП", endings: hardEndings),
        letters("ЕГРН"),
        letters("МФЦ", heardAs: ["эмфэцэ"]),
        word("ЗАГС", endings: hardEndings),
        letters("РФ"),
        // Документы
        letters("УПД"),
        word("ЭДО"),
        letters("ЭЦП"),
        letters("ТЗ"),
        letters("КП"),
        // No «е»: «о госте» is about a guest.
        word("ГОСТ", endings: ["а", "у", "ом", "ы", "ов", "ам", "ами", "ах"]),
        word("ОСАГО"),
        letters("ОМС"),
        letters("ДМС"),
        letters("ВНЖ"),
        letters("ПТС"),
        letters("СТС"),
    ]

    /// How the letters are named aloud. A letter with no entry (й, ъ, ы,
    /// ь) has no name here, and an abbreviation with one gets no spelled
    /// forms.
    private static let letterNames: [Character: [String]] = [
        "а": ["а"], "б": ["бэ"], "в": ["вэ"], "г": ["гэ"], "д": ["дэ"], "е": ["е"], "ж": ["жэ"],
        "з": ["зэ"], "и": ["и"], "к": ["ка"], "л": ["эл", "эль"], "м": ["эм"], "н": ["эн"], "о": ["о"],
        "п": ["пэ"], "р": ["эр"], "с": ["эс"], "т": ["тэ"], "у": ["у"], "ф": ["эф"], "х": ["ха"],
        "ц": ["цэ"], "ч": ["че", "чэ"], "ш": ["ша"], "щ": ["ща"], "э": ["э"], "ю": ["ю"], "я": ["я"],
    ]

    /// Capital letters that are words by themselves: at the start of a
    /// sentence «О», «С», «В» are prepositions, not letters of something.
    private static let oneLetterWords: Set<String> = ["А", "В", "И", "К", "О", "С", "У", "Я"]

    /// Abbreviations that are not in the table and are real all the
    /// same: beside one of these a run of capitals is not re-cut. «ОК ПО
    /// обновим» is not ОКПО, «по НК ОАО обязано» is not НКО АО.
    private static let otherAbbreviations: Set<String> = [
        "ОК", "ПО", "ВЭД", "НК", "ГК", "ТК", "УК", "ОСН", "ТС", "ПП", "МС", "БК", "ПД", "ОС", "ЦБ",
        "ПФ", "ЖК", "ПК", "СК", "ИТ", "ИИ", "ЕС", "ФЗ", "ЧП", "ДС", "СН", "УСНО",
    ]

    /// Cyrillic letters Russian doesn't have: Ukrainian, Belarusian,
    /// Serbian and Macedonian, Kazakh.
    private static let lettersOfOtherLanguages = Set("іїєґўјљњћђџѓќѕәғқңөұүһ")

    /// The names of consonants: «бэ», «ка», «эл»… A letter-name form with
    /// one of these right beside it is a piece of a longer spelling.
    /// So is one with «э», «е» or «ю» beside it, which are no words by
    /// themselves: «ка пэ э» is КПЭ.
    private static let namesOfOtherLetters: Set<String> =
        Set(letterNames.values.joined().filter { $0.count >= 2 }).union(["э", "е", "ю"])

    // MARK: - Apply

    /// Rewrite spoken and miswritten abbreviations in `text`.
    ///
    /// `userOwned`: the person's own vocabulary, lowercased — what their
    /// rules look for and what they write. A match that is one of those
    /// words, or whose abbreviation is, is left to them (their rules have
    /// already run).
    ///
    /// Returns the new text and how many places changed. Running it again
    /// over its own output changes nothing: a fix can uncover another one
    /// beside it («кп П» → «КП П» → «КПП»), so the pass is repeated until
    /// it has nothing to do. Every edit writes a spelling from the table
    /// and none is ever taken back, so the passes end; the bound is for
    /// a text nobody has thought of.
    public static func apply(to text: String, userOwned: Set<String> = []) -> (text: String, fixes: Int) {
        guard !text.isEmpty, looksRussian(text) else { return (text, 0) }
        var result = text
        var fixes = 0
        for _ in 0..<maxPasses {
            let pass = onePass(over: result, userOwned: userOwned)
            guard pass.fixes > 0 else { break }
            result = pass.text
            fixes += pass.fixes
        }
        return (result, fixes)
    }

    private static let maxPasses = 16

    /// False for a text with letters Russian doesn't have, or with «ъ»
    /// before a letter Russian never writes it before (Bulgarian «път»,
    /// «със»; «объём» and «Коммерсантъ» are Russian).
    public static func looksRussian(_ text: String) -> Bool {
        var previous: Character?
        for character in text.lowercased() {
            if lettersOfOtherLanguages.contains(character) { return false }
            if previous == "ъ", character.isLetter, !"еёюя".contains(character) { return false }
            previous = character
        }
        return true
    }

    /// The same for a meeting's lines, decided once: a short line of
    /// Ukrainian or Bulgarian may have none of the letters that tell
    /// («це великий бик», «имаме гост»), and the lines around it do. A
    /// tenth of the lines is enough to say the meeting isn't Russian; a
    /// name or a phrase in a Russian one isn't.
    public static func looksRussian(lines: [String]) -> Bool {
        let spoken = lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !spoken.isEmpty else { return true }
        let foreign = spoken.filter { !looksRussian($0) }.count
        return foreign * 10 < spoken.count
    }

    private static func onePass(over text: String, userOwned: Set<String>) -> (text: String, fixes: Int) {
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return (text, 0) }

        var edits: [(range: Range<String.Index>, replacement: String)] = []
        var position = 0
        while position < tokens.count {
            guard let match = match(at: position, in: tokens, text: text) else {
                position += 1
                continue
            }
            let range = tokens[position].range.lowerBound..<tokens[position + match.count - 1].range.upperBound
            let matched = String(text[range])
            let owned = userOwned.contains(matched.lowercased())
                || match.written.contains { userOwned.contains($0.lowercased()) }
            if !owned, matched != match.replacement, !isInsideAddress(range, in: text) {
                edits.append((range, match.replacement))
            }
            position += match.count
        }
        guard !edits.isEmpty else { return (text, 0) }

        var result = ""
        result.reserveCapacity(text.utf8.count + edits.count * 4)
        var cursor = text.startIndex
        for edit in edits {
            result += text[cursor..<edit.range.lowerBound]
            result += edit.replacement
            cursor = edit.range.upperBound
        }
        result += text[cursor...]
        return (result, edits.count)
    }

    /// «налог.рф», «ип-иванов@почта.рф», «сайт.рф/инн»: a piece of an
    /// address. Told by what it is written together with, up to the
    /// spaces on both sides: an «@», a «://», or a dot with a letter
    /// after it and a letter or a digit before («авто24.рф»).
    private static func isInsideAddress(_ range: Range<String.Index>, in text: String) -> Bool {
        var start = range.lowerBound
        while start > text.startIndex, !text[text.index(before: start)].isWhitespace {
            start = text.index(before: start)
        }
        var end = range.upperBound
        while end < text.endIndex, !text[end].isWhitespace { end = text.index(after: end) }
        let run = text[start..<end]
        if run.contains("@") || run.contains("://") { return true }
        var previous: Character?
        var dotAfterLetter = false
        for character in run {
            if character == "." {
                dotAfterLetter = previous?.isLetter == true || previous?.isNumber == true
            } else {
                if dotAfterLetter, character.isLetter { return true }
                dotAfterLetter = false
            }
            previous = character
        }
        return false
    }

    // MARK: - Matching

    private struct Token {
        let range: Range<String.Index>
        let text: String
        /// Lowercased, «ё» as «е».
        let folded: String
        /// Every letter a Cyrillic capital: how a recogniser writes what
        /// it took for letters.
        let isCapitals: Bool
        /// A capital and small letters after it: «Инн», «Парк».
        let isTitlecase: Bool
        /// Nothing but spaces may stand between two words of one clause.
        /// The first word of the text, and any word after punctuation or
        /// a line break, may be a preposition with a capital for where it
        /// stands.
        let startsClause: Bool
        /// The first word of the text or of a sentence in it: the one
        /// place a word that is no name has a capital.
        let startsSentence: Bool
        /// A full stop right after it: «П.» is an initial.
        let beforeFullStop: Bool
        /// What stands between this word and the next one.
        var gap: Gap = .other
    }

    private enum Gap {
        /// Spaces only, on one line.
        case space
        /// One hyphen, nothing else.
        case hyphen
        /// Punctuation, a line break, the end.
        case other
    }

    private struct Match {
        /// How many words it takes.
        let count: Int
        let replacement: String
        /// The abbreviations in it, for `userOwned`.
        let written: [String]
    }

    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard isWordCharacter(text[index]) else {
                index = text.index(after: index)
                continue
            }
            var end = index
            while end < text.endIndex, isWordCharacter(text[end]) { end = text.index(after: end) }
            let word = String(text[index..<end])
            var startsClause = true
            var startsSentence = true
            if !tokens.isEmpty {
                let between = text[tokens[tokens.count - 1].range.upperBound..<index]
                let kind = gap(between)
                tokens[tokens.count - 1].gap = kind
                startsClause = kind != .space
                startsSentence = between.contains { ".!?…".contains($0) || $0.isNewline }
            }
            tokens.append(Token(
                range: index..<end,
                text: word,
                folded: word.lowercased().replacingOccurrences(of: "ё", with: "е"),
                isCapitals: word.unicodeScalars.allSatisfy { (0x410...0x42F).contains($0.value) || $0.value == 0x401 },
                isTitlecase: word.count >= 2 && word.first?.isUppercase == true
                    && word.dropFirst().allSatisfy(\.isLowercase),
                startsClause: startsClause,
                startsSentence: startsSentence,
                beforeFullStop: end < text.endIndex && text[end] == "."
            ))
            index = end
        }
        return tokens
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    private static func gap(_ between: Substring) -> Gap {
        if between == "-" { return .hyphen }
        if !between.isEmpty, between.allSatisfy({ $0 == " " || $0 == "\u{00A0}" || $0 == "\t" }) { return .space }
        return .other
    }

    private static func match(at position: Int, in tokens: [Token], text: String) -> Match? {
        let index = Self.index
        if let recut = recutCapitals(at: position, in: tokens) { return recut }

        // Several words: letter names said apart or with hyphens.
        let longest = min(index.longestSequence, tokens.count - position)
        if longest >= 2 {
            for count in stride(from: longest, through: 2, by: -1) {
                let window = tokens[position..<(position + count)]
                let gaps = window.dropLast().map(\.gap)
                let spaced = gaps.allSatisfy { $0 == .space }
                let hyphened = gaps.allSatisfy { $0 == .hyphen }
                guard spaced || hyphened else { continue }
                let key = window.map(\.folded).joined(separator: " ")
                guard let entry = spaced ? index.spaced[key] : index.hyphened[key] else { continue }
                // «ка пэ дэ» is КПД, not КП and a letter left over.
                let kind: Gap = spaced ? .space : .hyphen
                let before = position > 0 && tokens[position - 1].gap == kind
                    && namesOfOtherLetters.contains(tokens[position - 1].folded)
                let after = position + count < tokens.count && tokens[position + count - 1].gap == kind
                    && namesOfOtherLetters.contains(tokens[position + count].folded)
                if before || after { continue }
                return Match(count: count, replacement: entries[entry].written, written: [entries[entry].written])
            }
        }

        // One word. Not the second word of a name: «забронировал Парк
        // Инн», «в отеле «Холидей Инн»», «Парк-Инн». A word before it
        // that is a form from the table is no name: «Инн Кпп Бик».
        let token = tokens[position]
        if token.isTitlecase, !token.startsSentence, position > 0 {
            let previous = tokens[position - 1]
            if previous.gap != .other, previous.isTitlecase, !previous.startsSentence, oneWord(previous) == nil {
                return nil
            }
        }
        guard let hit = oneWord(token) else { return nil }
        let written = entries[hit.entry].written
        return Match(count: 1, replacement: written + hit.ending, written: [written])
    }

    /// The abbreviation one word stands for, if it is a form from the table.
    private static func oneWord(_ token: Token) -> Hit? {
        let index = Self.index
        if let entry = index.singleExact[token.text] { return Hit(entry: entry, ending: "") }
        if let hit = index.single[token.folded] { return hit }
        if token.folded.count >= index.shortestPatternWord {
            let range = NSRange(token.folded.startIndex..., in: token.folded)
            for (regex, entry) in index.patterns
            where regex.firstMatch(in: token.folded, options: [.anchored], range: range)?.range == range {
                return Hit(entry: entry, ending: "")
            }
        }
        return nil
    }

    /// «ИННОГРН ИП» → «ИНН ОГРНИП», «О ГРН» → «ОГРН», «КБ КОКТМО» →
    /// «КБК ОКТМО»: a run of capitals a recogniser cut in the wrong
    /// places, cut again where the abbreviations are.
    ///
    /// Only around a word that is not an abbreviation itself, and only
    /// when the letters come apart into abbreviations with nothing left.
    /// «О АО», «С НДС», «И ИП» stay: each word there is what it says. So
    /// does a sentence or a clause that opens with a preposition: «С ТС
    /// всё в порядке» is about a vehicle and «Тема: К ПП приложить счёт»
    /// about a payment order, and their first letters got a capital for
    /// where they stand, not for being letters of СТС and КПП.
    private static func recutCapitals(at position: Int, in tokens: [Token]) -> Match? {
        guard tokens[position].isCapitals, !isInitial(at: position, in: tokens) else { return nil }
        let index = Self.index
        let opensWithPreposition = tokens[position].startsClause && oneLetterWords.contains(tokens[position].text)
        var end = position + 1
        while end < tokens.count, end - position < maxRecutWords,
              tokens[end - 1].gap == .space, tokens[end].isCapitals, !isInitial(at: end, in: tokens) { end += 1 }

        for count in stride(from: end - position, through: 1, by: -1) {
            let window = tokens[position..<(position + count)]
            let unexplained = window.contains { !index.known.contains($0.text) && !oneLetterWords.contains($0.text) }
            guard unexplained, !window.contains(where: { otherAbbreviations.contains($0.text) }) else { continue }
            // Two lone letters are too little to go on: «К П», «И П».
            let loneLetters = window.allSatisfy { $0.text.count == 1 }
            if count < 3, loneLetters { continue }
            if opensWithPreposition, count > 1, !loneLetters { continue }
            guard let pieces = split(window.map(\.text).joined(), known: index.known, longest: index.longestKnown)
            else { continue }
            // One word comes apart only into long pieces: «КПРФ» is a
            // party, not КП and РФ.
            if count == 1, pieces.contains(where: { $0.count < 3 }) { continue }
            return Match(count: count, replacement: pieces.joined(separator: " "), written: pieces)
        }
        return nil
    }

    private static let maxRecutWords = 4

    /// «П. Иванову»: one capital and a full stop is somebody's initial.
    /// Not after another lone capital: «И Н Н.» is spelled out, and the
    /// full stop ends the sentence.
    private static func isInitial(at position: Int, in tokens: [Token]) -> Bool {
        let token = tokens[position]
        guard token.text.count == 1, token.beforeFullStop else { return false }
        guard position > 0 else { return true }
        let previous = tokens[position - 1]
        return !(previous.gap == .space && previous.isCapitals && previous.text.count == 1)
    }

    /// `letters` as abbreviations from the table with nothing left over,
    /// in as few pieces as it takes; nil when it doesn't come apart.
    static func split(_ letters: String, known: Set<String>, longest: Int) -> [String]? {
        let characters = Array(letters)
        let count = characters.count
        guard count >= 2 else { return nil }
        var pieces = [Int?](repeating: nil, count: count + 1)
        var cutBefore = [Int](repeating: 0, count: count + 1)
        pieces[0] = 0
        for start in 0..<count {
            guard let soFar = pieces[start] else { continue }
            for length in 2...max(2, longest) where start + length <= count {
                guard known.contains(String(characters[start..<(start + length)])) else { continue }
                if pieces[start + length].map({ soFar + 1 < $0 }) ?? true {
                    pieces[start + length] = soFar + 1
                    cutBefore[start + length] = start
                }
            }
        }
        guard pieces[count] != nil else { return nil }
        var result: [String] = []
        var cut = count
        while cut > 0 {
            result.append(String(characters[cutBefore[cut]..<cut]))
            cut = cutBefore[cut]
        }
        return result.reversed()
    }

    // MARK: - Index

    struct Hit: Equatable, Sendable {
        let entry: Int
        let ending: String
    }

    struct Index: @unchecked Sendable {
        /// One lowercase word → the abbreviation and the case ending.
        var single: [String: Hit] = [:]
        /// One word exactly as written.
        var singleExact: [String: Int] = [:]
        /// Lowercase words joined by a space.
        var spaced: [String: Int] = [:]
        /// Lowercase words joined by a hyphen in the text (keyed by a space).
        var hyphened: [String: Int] = [:]
        var patterns: [(NSRegularExpression, Int)] = []
        var known: Set<String> = []
        var longestKnown = 0
        var longestSequence = 0
        var shortestPatternWord = Int.max
        /// Forms two entries both asked for, and patterns that didn't
        /// compile. Empty, or the table is wrong (`SpokenAbbreviationsTests`).
        var conflicts: [String] = []
    }

    static let index: Index = buildIndex(entries)

    static func buildIndex(_ entries: [Entry]) -> Index {
        var index = Index()

        func addSingle(_ form: String, _ hit: Hit) {
            if let existing = index.single[form], existing != hit {
                index.conflicts.append(form)
                return
            }
            index.single[form] = hit
        }
        func addSequence(_ words: [String], to table: WritableKeyPath<Index, [String: Int]>, _ entry: Int) {
            let key = words.joined(separator: " ")
            if let existing = index[keyPath: table][key], existing != entry {
                index.conflicts.append(key)
                return
            }
            index[keyPath: table][key] = entry
            index.longestSequence = max(index.longestSequence, words.count)
        }

        for (offset, entry) in entries.enumerated() {
            let written = entry.written
            let lower = written.lowercased()
            if index.known.contains(written) { index.conflicts.append(written) }
            index.known.insert(written)
            index.longestKnown = max(index.longestKnown, written.count)

            if entry.reading != .known {
                // Its own letters in any case: «инн», «Кпп».
                addSingle(lower, Hit(entry: offset, ending: ""))
                for ending in entry.endings { addSingle(lower + ending, Hit(entry: offset, ending: ending)) }
            }

            if entry.reading == .letters {
                let consonants = lower.filter { !"аеиоуыэюя".contains($0) }.count
                for names in spellings(of: lower) {
                    let joined = names.joined()
                    addSingle(joined, Hit(entry: offset, ending: ""))
                    // «огээрэн» is also written «огэрэн».
                    addSingle(joined.replacingOccurrences(of: "ээ", with: "э"), Hit(entry: offset, ending: ""))
                    guard names.count >= 2 else { continue }
                    addSequence(names, to: \.hyphened, offset)
                    // Apart, only with two consonant names: «и пэ» and
                    // «а о» are also just words one after another.
                    if consonants >= 2 { addSequence(names, to: \.spaced, offset) }
                }
            }

            for form in entry.heardAs {
                if form == form.lowercased() {
                    addSingle(form, Hit(entry: offset, ending: ""))
                } else {
                    if let existing = index.singleExact[form], existing != offset { index.conflicts.append(form) }
                    index.singleExact[form] = offset
                }
            }

            if let pattern = entry.pattern {
                if let regex = try? NSRegularExpression(pattern: pattern) {
                    index.patterns.append((regex, offset))
                    index.shortestPatternWord = min(index.shortestPatternWord, max(2, written.count - 1))
                } else {
                    index.conflicts.append(pattern)
                }
            }
        }
        return index
    }

    /// The ways to say `letters` by their names: «инн» → [[«и», «эн», «эн»]].
    /// Empty when a letter has no name.
    private static func spellings(of letters: String) -> [[String]] {
        var result: [[String]] = [[]]
        for letter in letters {
            guard let names = letterNames[letter] else { return [] }
            result = result.flatMap { prefix in names.map { prefix + [$0] } }
            // «эл»/«эль» twice over is plenty.
            if result.count > 16 { result = Array(result.prefix(16)) }
        }
        return result
    }

    /// Every lowercase one-word form the table accepts, for the test that
    /// checks none of them is a word people say.
    static var singleWordForms: [String] { index.single.keys.sorted() }
}
