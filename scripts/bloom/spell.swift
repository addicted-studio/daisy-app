// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
import AppKit
// Reads words on stdin, prints 1 if the Russian spellchecker knows the word, else 0.
@main enum Spell {
    static func main() {
        let sc = NSSpellChecker.shared
        _ = sc.setLanguage("ru")
        while let w = readLine() {
            let r = sc.checkSpelling(of: w, startingAt: 0, language: "ru", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
            print(r.location == NSNotFound ? "1" : "0")
        }
    }
}
