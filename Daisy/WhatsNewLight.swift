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
//  Redrawn the same day (Egor: «там не понятно, что это, анимация… никак
//  не связана с новой упрощённой моделью. И текст… надо сделать хорошее,
//  сказать, не надо про плохое говорить»): the title is the size, the
//  picture is the three models by size with their names, and the line
//  keeps only what is good and measured.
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

/// The three dictation models by what they weigh on disk, each with its
/// name and its megabytes: two long bars and the new one, many times
/// shorter (Egor 31.12, of the bars without a word on them: «не понятно,
/// что это… никак не связана с новой упрощённой моделью»).
struct WhatsNewLightScene: View {
    /// False: it stands still (the tests' pictures, Reduce Motion).
    let plays: Bool
    /// Light's download for the person's language.
    var megabytes = 35
    @State private var grown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool { plays && !reduceMotion }
    /// The longest bar, Standard's 626 MB; the others to its scale.
    private static let longest: CGFloat = 236

    private struct Row: Identifiable {
        let id: Int
        let name: String
        let megabytes: Int
        var isLight: Bool { id == 2 }
    }

    private var rows: [Row] {
        [Row(id: 0, name: WhatsNewPagesCopy.text(.lightNameStandard), megabytes: 626),
         Row(id: 1, name: WhatsNewPagesCopy.text(.lightNameFaster), megabytes: 600),
         Row(id: 2, name: WhatsNewPagesCopy.text(.lightNameLight), megabytes: megabytes)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    Text(row.name)
                        .font(.system(size: 13, weight: row.isLight ? .semibold : .regular))
                        .foregroundStyle(row.isLight ? Color.daisyTextPrimary : Color.daisyTextSecondary)
                        .frame(width: 100, alignment: .leading)
                    Capsule()
                        .fill(row.isLight ? Color.daisyAccent : Color.daisyTextPrimary.opacity(0.16))
                        .frame(width: width(row), height: 14)
                    Text(String(format: WhatsNewPagesCopy.text(.lightSize), row.megabytes))
                        .font(.system(size: 13, weight: row.isLight ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(row.isLight ? Color.daisyTextPrimary : Color.daisyTextSecondary)
                        .fixedSize()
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

    private func width(_ row: Row) -> CGFloat {
        if row.isLight, moves, !grown { return 0 }
        return max(14, Self.longest * CGFloat(row.megabytes) / 626)
    }
}
