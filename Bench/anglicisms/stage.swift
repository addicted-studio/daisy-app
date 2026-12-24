// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
// The text steps of a dictation up to Bloom's classifier, from DaisyCore's own sources:
// stdin `{"id","text"}` lines → stdout `{"id","rules","lang","cands":[…]}`.
// `rules` is the text after DictationPaste.correct's steps (the person's vocabulary when
// ANGL_VOCAB names a JSON export of it, brands, abbreviations, domains, versions, «на маке»,
// compounds). `cands` are DictationBloom.fix's offers for it, each with `blocked` (why
// `isNeverATerm` drops it, or "") so the classifier can be asked about those too; "loan" is a
// span only the loanwords hold (BloomLoanwords.swift), so one run tells with and without them.
//
//     build.sh makes it; usage: stage <bloom-dict.tsv> < in.jsonl > out.jsonl
//     stage --terms <bloom-dict.tsv> <bloom-dict-en.tsv> prints the terms the cloud stream gets.
import Foundation

@main enum Stage {
    static func correct(_ input: String, rules: [DictationReplacement]) -> String {
        var t = DictationRules.applyCounting(to: input, rules: rules).text
        let triggers = Set(rules.map { $0.from.lowercased() })
        t = BrandCorrections.apply(to: t, userTriggers: triggers).text
        t = SpokenAbbreviations.apply(to: t, userOwned: DictationRules.ownedWords(rules)).text
        t = SpokenDomains.apply(to: t).text
        t = SpokenVersions.apply(to: t).text
        t = SpokenMac.apply(to: t).text
        t = SpokenCompounds.apply(to: t).text
        t = LatinLoanwords.apply(to: t, userOwned: DictationRules.ownedWords(rules)).text
        return t
    }

    // DictationBloom.language(of:), Russian and English only: the rest of the 12 are not this bench.
    static func language(of text: String) -> String? {
        if let code = LanguageDetector.detect(text) { return code }
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        let cyrillic = letters.filter { (0x0400...0x04FF).contains($0.value) }.count
        let latin = letters.filter { $0.isASCII }.count
        if cyrillic > latin { return SpokenAbbreviations.looksRussian(text) ? "ru" : nil }
        return latin > 0 && latin == letters.count ? "en" : nil
    }

    /// `holdsPlainWord` as it was before the loanwords (BloomLoanwords.swift, 24.12.2026).
    static func listedPlain(_ span: String) -> Bool {
        span.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).contains { word in
            let w = word.lowercased().replacingOccurrences(of: "ё", with: "е")
            return BloomCandidates.plainWords.contains(w) || BloomCandidates.plainWordPrefixes.contains { w.hasPrefix($0) }
        }
    }

    static func main() throws {
        let args = CommandLine.arguments
        if args.count >= 2, args[1] == "--latin" {
            // LatinLoanwords alone: stdin `{"id","text"}` → the same with `text` as it writes it.
            var rules: [DictationReplacement] = []
            if let path = ProcessInfo.processInfo.environment["ANGL_VOCAB"],
               let data = FileManager.default.contents(atPath: path) {
                rules = try JSONDecoder().decode([DictationReplacement].self, from: data)
            }
            let owned = DictationRules.ownedWords(rules)
            while let line = readLine() {
                guard var row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let text = row["text"] as? String else { continue }
                row["text"] = LatinLoanwords.apply(to: text, userOwned: owned).text
                print(String(decoding: try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self))
            }
            return
        }
        if args.count >= 2, args[1] == "--loanwords" {
            // The words of stdin (one a line) that `isLoanword` takes.
            while let line = readLine() { if BloomCandidates.isLoanword(line) { print(line) } }
            return
        }
        if args.count >= 3, args[1] == "--terms" {
            // CloudDictation.terms: what the cloud stream is told to expect, in the app's order.
            var vocabulary: [String] = []
            if let path = ProcessInfo.processInfo.environment["ANGL_VOCAB"],
               let data = FileManager.default.contents(atPath: path) {
                for rule in try JSONDecoder().decode([DictationReplacement].self, from: data) {
                    let to = rule.to.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !to.isEmpty, !vocabulary.contains(where: { $0.lowercased() == to.lowercased() }) { vocabulary.append(to) }
                }
            }
            var trained: [String] = []
            for path in args[2...] {
                for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") {
                    let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                    if parts.count == 2 { trained.append(String(parts[1])) }
                }
            }
            var seen = Set<String>(), out: [String] = []
            for term in vocabulary + trained + BloomCandidates.spokenPlainTerms
                + BrandCorrections.entries.map(\.latin) + SpokenAbbreviations.entries.map(\.written) {
                let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty, t.count <= 64, seen.insert(t.lowercased()).inserted else { continue }
                out.append(t)
                if out.count == 800 { break }
            }
            print(String(decoding: try JSONSerialization.data(withJSONObject: out), as: UTF8.self))
            return
        }
        guard args.count >= 2 else { FileHandle.standardError.write(Data("usage: stage bloom-dict.tsv\n".utf8)); exit(64) }
        var rules: [DictationReplacement] = []
        if let path = ProcessInfo.processInfo.environment["ANGL_VOCAB"],
           let data = FileManager.default.contents(atPath: path) {
            rules = try JSONDecoder().decode([DictationReplacement].self, from: data)
        }
        var entries: [(spoken: String, written: String)] = []
        for line in try String(contentsOfFile: args[1], encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            if parts.count == 2 { entries.append((String(parts[0]), String(parts[1]))) }
        }
        for brand in BrandCorrections.entries { for stem in brand.stems { entries.append((stem, brand.latin)) } }
        for rule in rules {
            let to = rule.to.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !to.isEmpty else { continue }
            let from = rule.from.trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append((from.isEmpty ? to : from, to))
        }
        let dictionary = BloomCandidates(entries: entries)
        while let line = readLine() {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = row["id"] as? String, let text = row["text"] as? String else { continue }
            let fixed = correct(text, rules: rules)
            let lang = language(of: fixed)
            var cands: [[String: Any]] = []
            if lang == "ru", fixed.count <= 600 {
                for c in dictionary.sensibleCandidates(in: fixed) {
                    let why = BloomCandidates.holdsSwearWord(c.span) ? "swear"
                        : listedPlain(c.span) ? "plain"
                        : BloomCandidates.holdsPlainWord(c.span) ? "loan"
                        : BloomCandidates.isOnlyEverydayWords(c.span) ? "everyday" : ""
                    cands.append(["span": c.span, "term": c.term, "sound": c.score, "blocked": why,
                                  "marked": BloomCandidates.mark(fixed, span: c.span)])
                }
            }
            let out: [String: Any] = ["id": id, "rules": fixed, "lang": lang ?? "", "cands": cands]
            let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes])
            print(String(decoding: data, as: UTF8.self))
        }
    }
}
