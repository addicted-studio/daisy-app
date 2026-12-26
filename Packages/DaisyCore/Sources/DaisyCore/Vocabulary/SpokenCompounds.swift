// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SpokenCompounds.swift
//  DaisyCore
//
//  A two-part word that a recogniser glued into one that doesn't exist
//  (22.12.2026: Egor dictated «к демо-ролику этому вообще не
//  привязывайся» with cloud dictation on and got «к домаролику»: the
//  speech service wrote the unstressed «е» as «о» and the «о» as «а», and
//  neither Bloom nor the polish knew what to make of the word). A word
//  that isn't Russian is put back as the two it was; words that are
//  («дома ролик лежит») stay as heard.
//
//  The other way round, a preposition glued to a name (26.12.2026: Egor
//  said «авторизовался в Cloudflare», this Mac's recogniser wrote «вклад
//  фейер», and the polish, left to guess, wrote Firebase). «Вклад фейер»
//  and «вклад флер» are no Russian either: «в Cloudflare».
//

import Foundation

public nonisolated enum SpokenCompounds {
    /// «демо-ролик»: glued with any of the unstressed vowels, or said
    /// clearly and written apart («демо ролик»). «Дома ролик» apart is
    /// Russian, so only the glued «домаролик» is taken.
    private static let demoReel = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}-])(д)(?:[оеэ]м[оа]|[еэ]мо[ \\-])(ролик(?:а|у|ом|е|и|ов|ам|ами|ах)?)(?![\\p{L}\\p{N}-])",
        options: [.caseInsensitive])

    /// «в Cloudflare» heard as «вклад фейер», «вклад флер», «вклад флэр»,
    /// «вклад флейр».
    private static let inCloudflare = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}-])(в)клад\\s+ф(?:ейер|лер|лэр|лейр|леер)(?![\\p{L}\\p{N}-])",
        options: [.caseInsensitive])

    /// `text` with such words written as they should be, and how many
    /// were changed.
    public static func apply(to text: String) -> (text: String, fixes: Int) {
        var fixes = inCloudflare.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        let text = fixes == 0 ? text : inCloudflare.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "$1 Cloudflare")
        let ns = text as NSString
        var out = text
        for match in demoReel.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let fixed = ns.substring(with: match.range(at: 1)) + "емо-" + ns.substring(with: match.range(at: 2)).lowercased()
            guard fixed != ns.substring(with: match.range), let r = Range(match.range, in: out) else { continue }
            out.replaceSubrange(r, with: fixed)
            fixes += 1
        }
        return (out, fixes)
    }
}
