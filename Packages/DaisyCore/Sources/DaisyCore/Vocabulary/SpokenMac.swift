// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SpokenMac.swift
//  DaisyCore
//
//  «На маке» that a recogniser heard as «на майке» (16.12.2026: Egor
//  dictated «платформа на самом деле не iOS, это на маке» and got «на
//  Майке»; «у меня на майке установлена последняя версия» and «на основном
//  Майке» in the week before). Parakeet writes the word itself, and can't
//  be told otherwise; Bloom offers Mac for it at 0.75 and doesn't take it.
//
//  «Майке» is also a T-shirt and a Mike, so only after «на», and only
//  with a sign that it is the computer:
//    • a masculine word before it: «на этом майке», «на основном майке».
//      A T-shirt is feminine («на этой майке»);
//    • or a word about computers in the same sentence (iOS, «версия»,
//      «установлена»), and none about a print on cloth or about relying
//      on someone.
//  Otherwise the word stays as it was heard.
//

import Foundation

public nonisolated enum SpokenMac {
    private static let masculine = [
        "этом", "том", "мо[её]м", "тво[её]м", "сво[её]м", "нашем", "вашем", "основном", "первом", "втором",
        "третьем", "другом", "одном", "новом", "старом", "рабочем", "домашнем", "каждом", "любом",
    ]
    /// Starts of words, so every case counts.
    private static let computer = [
        "ios", "ipados", "macos", "iphone", "ipad", "macbook", "windows", "linux", "android", "xcode",
        "айос", "айфон", "айпад", "макбук", "винд", "линукс", "андроид",
        "верси", "установ", "сборк", "платформ", "приложени", "терминал", "диктовк",
    ]
    private static let notComputer = [
        "принт", "логотип", "лого", "надпис", "написан", "назван", "рисун", "картинк", "слоган", "печат",
        "вышив", "футболк", "ткан", "пятн", "мерч", "держ",
    ]

    private static let regex = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}-])на\\s+(?:(" + masculine.joined(separator: "|") + ")\\s+)?(майке)(?![\\p{L}\\p{N}-])",
        options: [.caseInsensitive])
    private static let computerRegex = starts(computer)
    private static let notComputerRegex = starts(notComputer)

    private static func starts(_ words: [String]) -> NSRegularExpression {
        try! NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(?:" + words.joined(separator: "|") + ")",
                                 options: [.caseInsensitive])
    }

    /// `text` with the Mac put back where it was heard as «майке», and how
    /// many times.
    public static func apply(to text: String) -> (text: String, fixes: Int) {
        let ns = text as NSString
        var out = text
        var fixes = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let isMac = match.range(at: 1).location != NSNotFound
                || isAboutComputers(sentence(around: match.range, in: ns))
            guard isMac, let r = Range(match.range(at: 2), in: out) else { continue }
            out.replaceSubrange(r, with: "маке")
            fixes += 1
        }
        return (out, fixes)
    }

    private static func isAboutComputers(_ sentence: String) -> Bool {
        let whole = NSRange(location: 0, length: (sentence as NSString).length)
        return computerRegex.firstMatch(in: sentence, range: whole) != nil
            && notComputerRegex.firstMatch(in: sentence, range: whole) == nil
    }

    private static func sentence(around range: NSRange, in ns: NSString) -> String {
        let ends = CharacterSet(charactersIn: ".!?…\n")
        let before = ns.rangeOfCharacter(from: ends, options: .backwards,
                                         range: NSRange(location: 0, length: range.location))
        let start = before.location == NSNotFound ? 0 : before.location + before.length
        let tail = range.location + range.length
        let after = ns.rangeOfCharacter(from: ends, range: NSRange(location: tail, length: ns.length - tail))
        let end = after.location == NSNotFound ? ns.length : after.location
        return ns.substring(with: NSRange(location: start, length: end - start))
    }
}
