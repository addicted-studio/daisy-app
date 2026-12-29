// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationView.swift
//  Daisy
//
//  The «Dictations» page of the main window: the dictation history
//  and the command history. Until 29.12.2026 it was «Dictation», with
//  the vocabulary as its first tab; the vocabulary is the first part
//  of «My style» now (`VocabularyPane`), so this page has no tabs.
//

import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct DictationView: View {
    // Observe history so the "Clear history" capsule appears / disappears
    // as entries are recorded or cleared.
    @Bindable private var history = DictationHistory.shared

    var body: some View {
        historyList
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.daisyBgPrimary)
    }

    private var historyList: some View {
        Form {
            Section {
                DictationHistoryView()
            } header: {
                HStack {
                    Text("Recent dictations")
                    Spacer()
                    if !history.entries.isEmpty {
                        clearHistoryButton
                    }
                }
            }
            DaisyCommandHistorySection()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var clearHistoryButton: some View {
        // Neutral, not destructive-red — clearing the history is low-stakes
        // (it ages out anyway), so the red read as too alarming.
        Button {
            DictationHistory.shared.clear()
            ToastCenter.shared.show(String(localized: "History cleared"), style: .success)
        } label: {
            Label("Clear history", systemImage: "trash")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .buttonBorderShape(.capsule)
        .tint(.secondary)
        .textCase(nil)
    }
}

// MARK: - Vocabulary, in My style

/// The vocabulary's actions: Add word stays a button; Export and Bulk
/// import fold into a ⋯ menu when the row is too narrow for all three.
struct VocabularyActions: View {
    @State private var showingAddWord = false
    @State private var showingBulkImport = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                exportButton
                bulkImportButton
                addWordButton
            }
            HStack(spacing: 8) {
                Menu {
                    exportButton
                    bulkImportButton
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
                .accessibilityLabel(Text("More"))
                addWordButton
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .sheet(isPresented: $showingAddWord) {
            AddVocabularyView()
        }
        .sheet(isPresented: $showingBulkImport) {
            BulkImportVocabularyView()
        }
    }

    private var exportButton: some View {
        Button {
            exportVocabulary()
        } label: {
            Text("Export vocabulary")
                .lineLimit(1)
        }
        .disabled(DictationDictionary.shared.replacements.isEmpty)
        .help("Save the vocabulary as a text file Daisy can import again")
    }

    private var bulkImportButton: some View {
        Button {
            showingBulkImport = true
        } label: {
            Text("Bulk import")
                .lineLimit(1)
        }
        .help("Paste a list or import a file of words / corrections")
    }

    private var addWordButton: some View {
        Button {
            showingAddWord = true
        } label: {
            Text("Add word")
                .lineLimit(1)
        }
        .fixedSize()
        .help("Add a word to your dictation vocabulary")
    }

    /// One text file, in the same shape Bulk import reads — so the
    /// vocabulary can move to another Mac or into a teammate's Daisy.
    private func exportVocabulary() {
        let entries = DictationDictionary.shared.replacements
        guard !entries.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Daisy vocabulary.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try DictationDictionary.exportText(entries).write(to: url, atomically: true, encoding: .utf8)
            ToastCenter.shared.show(
                String(localized: "Exported \(entries.count) vocabulary entries"),
                style: .success
            )
        } catch {
            ToastCenter.shared.show(error.localizedDescription, style: .error)
        }
    }
}
