// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LocalPolishAdapter.swift
//  Daisy
//
//  «Fix dictation by context» on the local model (Egor, 13.12.2026: «у нас
//  же есть уже скачивание готовой локальной модели, и можно было бы её как
//  раз заменить на нашу»). The local model is Qwen 3.5 4B already; what
//  turns it into our polish is a LoRA of 31 MB trained on Daisy's own
//  cleanup prompt (scripts/bloom/polish_data.py, 9.3k Russian and English
//  pairs; on Egor's 50 dictated phrases it matched Claude Haiku: 35 of 53
//  terms against 33, the same word error, no plain phrase spoiled). It sits
//  next to the model's folder and goes with it; without it the local model
//  doesn't correct dictation, as before.
//

import DaisyLLMKit
import Foundation

nonisolated enum LocalPolishAdapter {
    /// `~/Library/Application Support/Daisy/Models/llm/daisy/polish-qwen3.5-4b`.
    static var directory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Daisy/Models/llm/daisy/polish-qwen3.5-4b", isDirectory: true)
    }

    /// Its name on our mirror (models.mydaisy.io/daisy/…): ours, with no
    /// upstream to fall back to.
    static let repo = "daisy/polish-qwen3.5-4b"
    static let files = ["adapter_config.json", "adapters.safetensors"]

    /// For a Mac that downloaded the local model before the adapter
    /// existed: fetched once the model is there, quietly (31 MB). A failure
    /// leaves dictation as it was, and the next launch tries again.
    static func fetchIfMissing() {
        guard DaisyLLMClient.runsOnThisMac, LocalSummaryModel.isInstalled, !isInstalled else { return }
        Task.detached(priority: .utility) {
            try? await MacModelHosting.fetch(.polishAdapter)
        }
    }

    /// The adapter is there, and so is the model it was trained on.
    static var isInstalled: Bool {
        guard LocalSummaryModel.isInstalled, let directory else { return false }
        return files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }
}
