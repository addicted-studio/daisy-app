// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SpokenDomains.swift
//  DaisyCore
//
//  A site's address said aloud, written as one (12.12.2026: Egor dictated
//  «GitHub дотком» and got it pasted that way). Recognisers write the zone
//  as words: «дотком», «дот ком», «точка ком», «dot com». After a name in
//  Latin letters, or a word of Latin letters and digits, that is an
//  address, so the zone is joined to it: «GitHub дотком» → «GitHub.com».
//  The name keeps the spelling it has: the brand layer has already put it
//  right («гитхаб» → GitHub).
//
//  Only after a Latin word: «точка ру» after a Russian word is often just
//  speech («в этой точке ру…» is not an address), and the zone «рф» after
//  a Cyrillic name is the one exception, since nobody says «точка рф» for
//  anything else.
//
//  An e-mail address said aloud (26.12.2026: Egor dictated an address and
//  got «Hello собака dot my» pasted, the name of the site lost on the way).
//  «hello собака pidgo дот май» is hello@pidgo.my: a name, «собака», a
//  site in Latin letters and its zone, all four there. Lowercase, no
//  spaces. A part that is missing is not made up: «Hello собака dot my»
//  has no site between «собака» and the zone and stays as it was said,
//  and so does a site written as a Russian word. «at» and «эт» are the
//  sign only in a phrase that speaks of mail («почта», «e-mail», «адрес»):
//  «look at example.com» is not an address. A dog stays a dog: «моя
//  собака точка» has neither a name in Latin letters nor a site.
//

import Foundation

public nonisolated enum SpokenDomains {
    /// A zone and the ways it is said, as ICU patterns of whole words.
    /// Longer forms first: «точка ком» before «ком».
    private static let zones: [(zone: String, said: [String])] = [
        ("com", ["дот\\s*ком", "точка\\s+ком", "dot\\s*com"]),
        ("ru", ["дот\\s+ру", "точка\\s+ру", "dot\\s+ru"]),
        ("org", ["дот\\s+орг", "точка\\s+орг", "dot\\s+org"]),
        ("net", ["дот\\s+нет", "точка\\s+нет", "dot\\s+net"]),
        ("io", ["дот\\s+(?:ио|ай\\s*о)", "точка\\s+(?:ио|ай\\s*о)", "dot\\s+(?:io|i\\s*o)"]),
        ("ai", ["дот\\s+(?:аи|эй\\s*ай)", "точка\\s+(?:аи|эй\\s*ай)", "dot\\s+(?:ai|a\\s*i)"]),
        ("dev", ["дот\\s+дев", "точка\\s+дев", "dot\\s+dev"]),
        ("app", ["дот\\s+(?:ап|эпп?)", "точка\\s+(?:ап|эпп?)", "dot\\s+app"]),
        ("me", ["дот\\s+ми", "точка\\s+ми", "dot\\s+me"]),
        ("my", ["дот\\s+май", "точка\\s+май"]),
    ]

    /// «dot my» is the zone only in a Russian phrase («Pidgo dot my
    /// работает»): in an English one the two words are just words.
    private static let russianOnly: [(zone: String, said: [String])] = [
        ("my", ["dot\\s+my"]),
    ]

    /// `text` with the addresses said aloud written as addresses, and how
    /// many it wrote.
    public static func apply(to text: String) -> (text: String, fixes: Int) {
        var out = text
        var fixes = 0
        // A name: Latin letters, digits, hyphens, dots inside («my-site»,
        // «docs.github»).
        let name = "([A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?)"
        let russian = text.range(of: "[а-яё]", options: [.regularExpression, .caseInsensitive]) != nil
        for (zone, said) in zones + (russian ? russianOnly : []) {
            for form in said {
                let pattern = "(?<![\\p{L}\\p{N}.-])" + name + "\\s+" + form + "(?![\\p{L}\\p{N}])"
                fixes += replace(pattern, in: &out) { "\($0).\(zone)" }
            }
        }
        // «.рф» after a Cyrillic name too: «мойсайт точка рф».
        let cyrillicName = "([\\p{L}0-9](?:[\\p{L}0-9-]*[\\p{L}0-9])?)"
        fixes += replace("(?<![\\p{L}\\p{N}.-])" + cyrillicName + "\\s+(?:точка|дот)\\s+(?:рф|эр\\s*эф)(?![\\p{L}\\p{N}])",
                         in: &out) { "\($0).рф" }
        let addresses = writeAddresses(in: out)
        return (addresses.text, fixes + addresses.fixes)
    }

    // MARK: - E-mail addresses

    /// The names an address begins with that recognisers write in
    /// Russian letters. Short and closed: any other Russian word before
    /// «собака» is speech.
    private static let saidNames: [String: String] = [
        "хеллоу": "hello", "хэллоу": "hello", "хелло": "hello", "хэлло": "hello", "хелоу": "hello",
        "инфо": "info", "саппорт": "support", "сапорт": "support", "суппорт": "support",
        "админ": "admin", "сейлз": "sales", "сейлс": "sales", "тим": "team",
        "мейл": "mail", "мэйл": "mail", "хелп": "help", "хэлп": "help", "биллинг": "billing",
    ]

    /// The zones as they are said after «точка» inside an address.
    private static let saidZones: [String: String] = [
        "ком": "com", "ру": "ru", "орг": "org", "нет": "net", "ио": "io", "май": "my", "ми": "me", "дев": "dev",
    ]

    private static let addressRegex: NSRegularExpression? = {
        let label = "[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?"
        let dot = "\\s+(?:точка|дот|dot)\\s+"
        let name = "(?:" + label + "(?:(?:[._]|" + dot + ")" + label + ")*|"
            + saidNames.keys.sorted().joined(separator: "|") + ")"
        let part = "(?:" + label + "|" + saidZones.keys.sorted().joined(separator: "|") + ")(?![\\p{L}\\p{N}])"
        let site = label + "(?:(?:\\.|" + dot + ")" + part + ")+"
        let pattern = "(?<![\\p{L}\\p{N}@._-])(" + name + ")\\s+(собака|собачка|at|эт)\\s+(" + site + ")(?![\\p{L}\\p{N}@-])"
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// What makes «at» the sign of an address: the phrase speaks of mail.
    private static let mailCue = try? NSRegularExpression(
        pattern: "(?<![\\p{L}])(?:почт|мейл|мэйл|имейл|имэйл|емейл|e-?mail|mail|адрес|address)",
        options: [.caseInsensitive])

    private static let spokenDot = try? NSRegularExpression(pattern: "\\s+(?:точка|дот|dot)\\s+", options: [.caseInsensitive])

    /// `text` with the e-mail addresses said aloud written as addresses.
    static func writeAddresses(in text: String) -> (text: String, fixes: Int) {
        guard let regex = addressRegex,
              text.range(of: "собак|собачк|\\bat\\b|(?<![а-яё])эт(?![а-яё])", options: [.regularExpression, .caseInsensitive]) != nil
        else { return (text, 0) }
        let ns = text as NSString
        var out = text
        var fixes = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let sign = ns.substring(with: match.range(at: 2)).lowercased()
            if sign == "at" || sign == "эт" {
                let before = NSRange(location: 0, length: match.range.location)
                guard mailCue?.firstMatch(in: text, range: before) != nil else { continue }
            }
            let said = ns.substring(with: match.range(at: 1)).lowercased()
            let name = saidNames[said] ?? joined(said)
            // The site: its parts joined by dots, a zone said in Russian
            // written as the zone. It must end in a zone of letters.
            let parts = joined(ns.substring(with: match.range(at: 3)).lowercased()).split(separator: ".").map(String.init)
            let site = parts.enumerated().map { index, part in
                index > 0 ? (saidZones[part] ?? part) : part
            }
            guard site.count >= 2, let zone = site.last, zone.count >= 2,
                  zone.allSatisfy({ ("a"..."z").contains($0) }),
                  !site.contains(where: { $0.isEmpty || $0.unicodeScalars.contains { !$0.isASCII } }),
                  let r = Range(match.range, in: out) else { continue }
            out.replaceSubrange(r, with: name + "@" + site.joined(separator: "."))
            fixes += 1
        }
        return (out, fixes)
    }

    /// «ivan точка petrov» → «ivan.petrov».
    private static func joined(_ said: String) -> String {
        guard let spokenDot else { return said }
        return spokenDot.stringByReplacingMatches(in: said, range: NSRange(location: 0, length: (said as NSString).length),
                                                  withTemplate: ".")
    }

    private static func replace(_ pattern: String, in text: inout String, _ make: (String) -> String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return 0 }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let whole = Range(match.range, in: text), let nameRange = Range(match.range(at: 1), in: text) else { continue }
            text.replaceSubrange(whole, with: make(String(text[nameRange])))
        }
        return matches.count
    }
}
