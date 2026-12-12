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
    ]

    /// `text` with the addresses said aloud written as addresses, and how
    /// many it wrote.
    public static func apply(to text: String) -> (text: String, fixes: Int) {
        var out = text
        var fixes = 0
        // A name: Latin letters, digits, hyphens, dots inside («my-site»,
        // «docs.github»).
        let name = "([A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?)"
        for (zone, said) in zones {
            for form in said {
                let pattern = "(?<![\\p{L}\\p{N}.-])" + name + "\\s+" + form + "(?![\\p{L}\\p{N}])"
                fixes += replace(pattern, in: &out) { "\($0).\(zone)" }
            }
        }
        // «.рф» after a Cyrillic name too: «мойсайт точка рф».
        let cyrillicName = "([\\p{L}0-9](?:[\\p{L}0-9-]*[\\p{L}0-9])?)"
        fixes += replace("(?<![\\p{L}\\p{N}.-])" + cyrillicName + "\\s+(?:точка|дот)\\s+(?:рф|эр\\s*эф)(?![\\p{L}\\p{N}])",
                         in: &out) { "\($0).рф" }
        return (out, fixes)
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
