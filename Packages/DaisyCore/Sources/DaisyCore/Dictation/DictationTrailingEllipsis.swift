// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationTrailingEllipsis.swift
//  DaisyCore
//
//  The ellipsis a recogniser puts at the very end of a dictation when the
//  voice trails off (Egor, 02.01.2027: «он в конце как будто троеточия
//  добавляет, не всегда это хорошо»). In his history 34 of 1082 dictations
//  end that way, and the text as recognised already has it: the engine
//  writes it, not the person.
//
//  Only the end of the text: «севера... Может, вообще уберём» keeps its
//  pause in the middle. The sentence ends with a full stop like the ones
//  before it. A text that is nothing but an ellipsis is left alone.
//

import Foundation

public nonisolated enum DictationTrailingEllipsis {
    /// «…» or three and more dots (two after «?» and «!», as Russian
    /// writes them), with any spaces after, at the end.
    private static let regex = try! NSRegularExpression(pattern: "[ \\t]*(?:…|\\.{3,}|(?<=[?!])\\.{2})[ \\t\\n]*$")

    /// `text` with the ellipsis at its end turned into a full stop. A text
    /// that ends any other way comes back exactly as it was.
    public static func withoutEllipsis(_ text: String) -> String {
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return text }
        let head = ns.substring(to: match.range.location)
        guard let last = head.last else { return text }
        // «Что?..» and «Да!..» keep their own mark; a comma or a dash left
        // hanging gives way to the full stop.
        if "?!".contains(last) { return head }
        var body = head
        while let tail = body.last, ",;:—–-".contains(tail) || tail == " " { body.removeLast() }
        guard !body.isEmpty else { return text }
        return body + "."
    }
}
