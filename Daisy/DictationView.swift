// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DictationView.swift
//  Daisy
//
//  Top-level sidebar page for the dictation user — a focused home for
//  the word-replacement dictionary and the dictation history.
//  Promoted out of the Settings "Dictation" tab in 1.0.7.19 so it sits
//  alongside Home / Library / Connections in the sidebar.
//
//  Split into two tabs (Egor 2026-06-16) — "Vocabulary" and "History".
//  Uses a native `TabView` with `.tabItem` chrome to match Settings
//  (replaced the `.segmented` Picker 2026-06-24). Each tab is a
//  `Form { Section { … } }` whose child view (`DictationDictionaryView`
//  / `DictationHistoryView`) renders rows only. "Add word" lives in the
//  window toolbar (top-right) on BOTH tabs; "Clear history" in the
//  History tab's header.
//

import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct DictationView: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case vocabulary = "Vocabulary"
        case history = "History"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .vocabulary
    @State private var showingAddWord = false
    @State private var showingBulkImport = false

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
    // Observe history so the "Clear history" capsule appears / disappears
    // as entries are recorded or cleared.
    @Bindable private var history = DictationHistory.shared

    var body: some View {
        // The tabs and the page's actions are a row of the page itself,
        // under the window's top bar (27.12.2026; they were items of the
        // window toolbar while there was one to put them in).
        VStack(spacing: 12) {
            pageBar
            Group {
                switch tab {
                case .vocabulary: vocabularyTab
                case .history:    historyTab
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.daisyBgPrimary)
        .sheet(isPresented: $showingAddWord) {
            AddVocabularyView()
        }
        .sheet(isPresented: $showingBulkImport) {
            BulkImportVocabularyView()
        }
    }

    /// [Vocabulary | History] on the left, the vocabulary's actions on
    /// the right. In a window too narrow for all of them, Export and Bulk
    /// import fold into a ⋯ menu; Add word stays a button.
    private var pageBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                tabPicker
                Spacer(minLength: 8)
                if tab == .vocabulary {
                    exportButton
                    bulkImportButton
                }
                addWordButton
            }
            HStack(spacing: 8) {
                tabPicker
                Spacer(minLength: 8)
                if tab == .vocabulary {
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
                }
                addWordButton
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    private var tabPicker: some View {
        GlassSegmentedControl(
            selection: $tab,
            segments: [
                .init(value: .vocabulary, title: String(localized: "Vocabulary")),
                .init(value: .history, title: String(localized: "History")),
            ]
        )
        .accessibilityLabel("Dictation")
    }

    // Export and bulk import — vocabulary tab only (nothing to import
    // into History).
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

    /// "Add word" on BOTH tabs so the affordance never disappears
    /// (Egor 2026-06-24).
    private var addWordButton: some View {
        Button {
            showingAddWord = true
        } label: {
            Text("Add word")
                .lineLimit(1)
        }
        .help("Add a word to your dictation vocabulary")
    }

    // MARK: - Tabs

    private var vocabularyTab: some View {
        Form {
            Section {
                DictationDictionaryView()
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var historyTab: some View {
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
