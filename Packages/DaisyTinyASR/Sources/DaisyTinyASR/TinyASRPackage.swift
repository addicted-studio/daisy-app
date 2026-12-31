// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
import Foundation

/// The TinyASR packages Daisy downloads: seven files for Daisy's twelve
/// languages. Each is one `.tzf` (32–39 MB to download, 37–50 MB on disk)
/// and hears only its own languages.
public enum TinyASRPackage: String, CaseIterable, Sendable {
    case enRuUk = "en-ru-uk"
    case enEsItPt = "en-es-it-pt"
    case frDe = "fr-de"
    case plCsSk = "pl-cs-sk"
    case ja
    case ko
    case zh

    /// The package for a language of Daisy's («ru», «pt-BR», «zh-Hans»);
    /// nil for one TinyASR isn't offered for, and for «auto».
    public static func package(for language: String) -> TinyASRPackage? {
        switch twoLetter(language) {
        case "en", "ru", "uk": .enRuUk
        case "es", "it", "pt": .enEsItPt
        case "fr", "de": .frDe
        case "pl": .plCsSk
        case "ja": .ja
        case "ko": .ko
        case "zh": .zh
        default: nil
        }
    }

    /// The code the package itself uses for a language of Daisy's:
    /// Chinese is «zh-Hans» or «zh-Hant» there, the rest two letters.
    public static func modelCode(for language: String) -> String? {
        guard package(for: language) != nil else { return nil }
        let code = twoLetter(language)
        guard code == "zh" else { return code }
        let lowered = language.lowercased()
        let traditional = ["hant", "-tw", "_tw", "-hk", "_hk", "-mo", "_mo"].contains { lowered.contains($0) }
        return traditional ? "zh-Hant" : "zh-Hans"
    }

    /// Daisy's languages with a package, as two-letter codes.
    public static let languages: Set<String> = ["en", "ru", "uk", "es", "it", "pt", "fr", "de", "pl", "ja", "ko", "zh"]

    /// The first of `preferred` (the Mac's languages, say) that has a
    /// package; English when none has.
    public static func firstSupported(of preferred: [String]) -> String {
        preferred.lazy.map(twoLetter).first { languages.contains($0) } ?? "en"
    }

    /// The file in the model repository and the name it has once unpacked.
    public var archivePath: String { "models/\(rawValue).tzf.gz" }
    public var fileName: String { "\(rawValue).tzf" }

    public static let vadArchivePath = "models/silero_vad.onnx.gz"
    public static let vadFileName = "silero_vad.onnx"

    static func twoLetter(_ language: String) -> String {
        let lowered = language.trimmingCharacters(in: .whitespaces).lowercased()
        return String(lowered.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
    }
}
