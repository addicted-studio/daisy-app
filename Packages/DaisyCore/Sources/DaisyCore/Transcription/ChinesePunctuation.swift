// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  ChinesePunctuation.swift
//  DaisyCore
//
//  30.11 (Egor: «делай»): Whisper large-v3 writes Chinese with ASCII
//  commas — 大家好,今天我们讨论下周的产品发布,王伟负责… — while the
//  sentence-final 。 comes out right. Chinese text takes the full-width
//  marks (，？！：；), so a mark that follows a Han character is turned
//  into its full-width form, and the space Whisper sometimes puts after
//  it goes (the full-width mark carries its own). A mark after a Latin
//  letter or a digit is left alone: 1,000, iPhone, Mac, 10:30.
//
//  Chinese only. Japanese already comes out with 、 and 。, and a
//  Japanese line has no use for ，; Korean writes ASCII punctuation.
//  One function for the phone (`WhisperEngine.segments`) and the Mac
//  (its own WhisperEngine's post-filter).
//

import Foundation

public nonisolated enum ChinesePunctuation {
    /// `text` with ASCII `, ? ! : ;` after a Han character made
    /// full-width, when `language` is Chinese (`zh`, `zh-Hans`, …) or
    /// Cantonese (`yue` — Whisper's own code, written in the same Han
    /// characters); any other language, or none, gets `text` back
    /// unchanged.
    public static func fullWidth(_ text: String, language: String?) -> String {
        guard let language, ["zh", "yue"].contains(LanguageDetector.twoLetterCode(language)) else { return text }
        guard text.unicodeScalars.contains(where: { fullWidthMark[$0] != nil }) else { return text }
        var out = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        var droppingSpaces = false
        for scalar in text.unicodeScalars {
            if droppingSpaces, scalar == " " { continue }
            droppingSpaces = false
            if let wide = fullWidthMark[scalar], let previous, isHanSide(previous) {
                out.append(wide)
                droppingSpaces = true
                // A converted mark is CJK punctuation itself: «好,,» or
                // «吗?!» turns whole.
                continue
            }
            out.append(scalar)
            previous = scalar
        }
        return String(out)
    }

    private static let fullWidthMark: [Unicode.Scalar: Unicode.Scalar] = [
        ",": "，", "?": "？", "!": "！", ":": "：", ";": "；",
    ]

    /// A Han character, or the closing bracket or quote that ends a Han
    /// phrase (《三体》, 他说“好”,).
    private static func isHanSide(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x323AF, 0xF900...0xFAFF, 0x3007:
            true
        case 0x300D, 0x300F, 0x300B, 0x3009, 0x3011, 0x3015, 0xFF09:   // 」』》〉】〕）
            true
        case 0x201D:                                                    // ” — Simplified Chinese quotes
            true
        default:
            false
        }
    }
}
