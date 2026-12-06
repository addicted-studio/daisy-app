// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
import Foundation
// Reads lines on stdin, writes them with Daisy's built-in rules applied
// (BrandCorrections, then SpokenAbbreviations), the order DictationPaste uses.
@main enum RulesCLI {
    static func main() {
        while let line = readLine() {
            let b = BrandCorrections.apply(to: line, userTriggers: [])
            print(SpokenAbbreviations.apply(to: b.text).text)
        }
    }
}
