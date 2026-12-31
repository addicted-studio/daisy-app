// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WhatsNewLight.swift
//  Daisy
//
//  The Light dictation model, offered once after the update that brings
//  it (Egor 31.12: «тем, у кого уже какие-то модели установлены, я бы не
//  сбивал… в новой версии сделать онбординг и предложить установить её
//  по умолчанию»). A page of «What's New» with two answers: «Try it»
//  makes Light the dictation model and downloads the pack for the
//  person's language; «Skip», the close button and Esc change nothing.
//  The way back is the same row of Settings, «Model: dictation».
//
//  Whom it is offered to: only someone whose dictation language Light
//  writes at least as well as what they have (31.12,
//  ~/Develop/.daisy-bench-tinyasr). Russian, on Egor's own 50 phrases
//  after the rules and Bloom: 11.5% word errors against Parakeet's 13.3%.
//  Ukrainian, French, German, Korean and Chinese, on synthesized voices:
//  level with Parakeet or Whisper, or better (Ukrainian joined after the
//  second measure the same day, with a pause before the speech as a
//  microphone gives: 9.9% against Parakeet's 13.9%). English, Spanish and
//  Italian come out worse than Parakeet's, Portuguese and Polish too
//  close to call, Japanese worse than Whisper's — nobody is invited to a
//  worse dictation; the model is still in Settings for them. The tour of a new install doesn't offer
//  it either: its default stays as it was.
//

import DaisyTinyASR
import SwiftUI

nonisolated enum LightModelOffer {
    /// The dictation languages the page is shown for (two letters).
    static let languages: Set<String> = ["ru", "uk", "fr", "de", "ko", "zh"]

    struct Offer: Equatable {
        /// Two letters: what the page names.
        var language: String
        /// The download: the pack and its VAD, in whole megabytes.
        var megabytes: Int
    }

    /// `language`: the one Light would hear (`TinyASREngine.language`).
    static func offers(engine: DictationEngine, language: String) -> Bool {
        engine != .tinyasr && languages.contains(twoLetter(language))
    }

    static func twoLetter(_ language: String) -> String {
        String(language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
    }

    /// The download for `language`, from the manifest; 35 when it can't say.
    static func megabytes(for language: String, catalog: [MacModelHosting.File]? = nil) -> Int {
        guard let package = TinyASRPackage.package(for: language),
              let files = try? catalog ?? MacModelHosting.catalog(),
              let entries = try? MacModelHosting.entries(for: .tinyASR(package), in: files) else { return 35 }
        let bytes = entries.reduce(Int64(0)) { $0 + $1.file.size }
        return Int((Double(bytes) / 1_000_000).rounded())
    }

    /// The offer for this Mac and these settings, or nil.
    @MainActor static var current: Offer? {
        guard let settings = RecordingSession.current?.settings else { return nil }
        let language = TinyASREngine.language(for: settings)
        guard offers(engine: settings.dictationEngine, language: language) else { return nil }
        return Offer(language: twoLetter(language), megabytes: megabytes(for: language))
    }

    /// «Try it»: Light is the dictation model from now on, and its pack
    /// for the language in use downloads. Until it is there Whisper takes
    /// the dictations, as it does whenever Light can't.
    @MainActor static func accept() {
        guard let settings = RecordingSession.current?.settings else { return }
        settings.dictationEngine = .tinyasr
        let language = TinyASREngine.language(for: settings)
        Task { await TinyASREngine.shared.prepare(language: language) }
    }
}

// MARK: - The scene

/// Three models side by side as what they weigh on disk: two wide bars
/// and a short one, which is the new one.
struct WhatsNewLightScene: View {
    /// False: it stands still (the tests' pictures, Reduce Motion).
    let plays: Bool
    @State private var grown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool { plays && !reduceMotion }
    /// 626, 600 and 35 MB to the same scale.
    private static let widths: [CGFloat] = [330, 316, 20]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Self.widths.indices, id: \.self) { row in
                HStack(spacing: 14) {
                    whatsNewBar(width: [64, 56, 48][row], opacity: row == 2 ? 0.5 : 0.22, height: 7)
                        .frame(width: 70, alignment: .leading)
                    Capsule()
                        .fill(row == 2 ? Color.daisyAccent : Color.daisyTextPrimary.opacity(0.16))
                        .frame(width: row == 2 ? (moves && !grown ? 0 : Self.widths[row]) : Self.widths[row], height: 14)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 28)
        .frame(width: 480, height: 150)
        .whatsNewCard(radius: 12)
        .whatsNewScenePanel()
        .task(id: moves) {
            guard moves else { return }
            while !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.3)) { grown = false }
                try? await Task.sleep(for: .seconds(1.0))
                withAnimation(.spring(duration: 0.5, bounce: 0.4)) { grown = true }
                try? await Task.sleep(for: .seconds(3.0))
            }
        }
    }
}
