// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LinkImportPrompt.swift
//  Daisy
//
//  The Mac side of «Import from link» (LinkImport.swift): the small
//  dialog that takes the link, the download state the import dialog
//  shows while the file comes down, and ⌘V on the Library.
//
//  Every way in — File → Import from Link…, ⌘V of a link on the Library,
//  a link dragged from a browser onto the Library — opens this dialog
//  first, with the link filled in when there is one. Nothing is fetched
//  before the person presses Download, and the dialog says where the
//  file comes from and that it is transcribed here.
//

import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - The link dialog

/// One request for the link dialog; `text` prefills the field.
struct LinkImportRequest: Identifiable {
    let id = UUID()
    var text: String
}

struct LinkImportPrompt: View {
    /// Called with a link that passed `LinkResolver.classify`, right
    /// before the dialog closes.
    let onAccept: (LinkImportSource) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var problem: String?
    @FocusState private var fieldFocused: Bool

    init(request: LinkImportRequest, onAccept: @escaping (LinkImportSource) -> Void) {
        self.onAccept = onAccept
        _text = State(initialValue: request.text)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Import from Link")
                    .font(.title2.weight(.semibold))
                Text("A public link to an audio or video file on Google Drive, Yandex Disk or Dropbox, or a direct link to the file")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)

            Divider()

            Form {
                TextField("Link", text: $text, prompt: Text(verbatim: "https://"))
                    .focused($fieldFocused)
                    .onSubmit(accept)
                    .onChange(of: text) { _, _ in problem = nil }
                if let problem {
                    Label {
                        Text(problem)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                Text("Daisy downloads the file from that service straight to this Mac and transcribes it here. It doesn't pass through any Daisy server")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Video sites such as YouTube aren't supported")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                // Its own key: the shared «Download» reads «Загрузить»
                // (upload) in Russian.
                Button(String(localized: "linkImport.download", defaultValue: "Download")) { accept() }
                    .buttonStyle(.daisyPrimary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
            .padding(20)
        }
        .frame(width: 520)
        .onAppear { fieldFocused = true }
    }

    private func accept() {
        guard !trimmed.isEmpty else { return }
        do {
            let source = try LinkResolver.classify(trimmed)
            onAccept(source)
            dismiss()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - Download state shown by the import dialog

/// The download behind a link batch in `AudioImportSheet`: progress for
/// its footer, the error for its body, and who owns the file. Cancelled
/// with the dialog's `.task`; the file is deleted unless the import
/// runner took it over.
@Observable
@MainActor
final class LinkDownloadModel {
    private(set) var isDownloading = false
    private(set) var received: Int64 = 0
    private(set) var expected: Int64?
    private(set) var failure: String?
    private(set) var result: LinkDownloadResult?
    private(set) var serviceName = ""
    /// The runner owns the file now and deletes it after the import.
    var handedOff = false

    var fraction: Double? {
        guard let expected, expected > 0 else { return nil }
        return min(1, Double(received) / Double(expected))
    }

    var statusText: String {
        guard received > 0 else { return String(localized: "Downloading from \(serviceName)…") }
        let got = LinkDownloader.bytes(received)
        guard let expected else { return got }
        return String(localized: "\(got) of \(LinkDownloader.bytes(expected))")
    }

    func run(_ source: LinkImportSource, downloader: LinkDownloader = .live) async -> LinkDownloadResult? {
        serviceName = source.serviceName
        isDownloading = true
        failure = nil
        defer { isDownloading = false }
        do {
            let downloaded = try await downloader.download(source) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.received = progress.received
                    self?.expected = progress.expected
                }
            }
            // The dialog closed while the last bytes came in.
            if Task.isCancelled {
                downloaded.discard()
                return nil
            }
            result = downloaded
            return downloaded
        } catch is CancellationError {
            return nil
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    /// The dialog went away without importing: the download goes too.
    func discardUnlessHandedOff() {
        guard !handedOff, let result else { return }
        result.discard()
        self.result = nil
    }
}

// MARK: - Files opened from Finder while the Library is busy

/// What the Library does with files opened from Finder or the Dock
/// (`AppNavigation.importFiles`), kept out of the view so it can be
/// tested. Nothing here drops them: they wait for their turn.
nonisolated enum PendingFilesStep: Equatable {
    /// Their import dialog opens now.
    case open
    /// The link dialog or an import dialog is up. A new batch would take
    /// its place, and a link's download with it, so the files open once
    /// that dialog closes.
    case waitForDialog
    /// An import is running and their dialog's Import would be refused,
    /// so they open once it is done.
    case waitForRunner

    static func next(linkDialogOpen: Bool, importDialogOpen: Bool, runnerBusy: Bool) -> PendingFilesStep {
        if linkDialogOpen || importDialogOpen { return .waitForDialog }
        return runnerBusy ? .waitForRunner : .open
    }
}

/// Files opened from Finder or the Dock that wait for the Library's import
/// dialog (`AppNavigation.importFiles`). A later open adds to them, so
/// nothing that waits is replaced, and whether the person was told they
/// wait lives here with them — not in a view the Library rebuilds.
nonisolated struct WaitingImportFiles: Equatable {
    private(set) var urls: [URL] = []
    /// Bumped on every open. The Library watches this: an open of as many
    /// files as already wait changes no count.
    private(set) var arrivals = 0
    /// The person was told these files wait for a running import. An open
    /// that adds files clears it, so the newcomers are told too.
    var announced = false

    var isEmpty: Bool { urls.isEmpty }

    mutating func add(_ new: [URL]) {
        arrivals += 1
        var added = false
        for url in new where !urls.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) {
            urls.append(url)
            added = true
        }
        if added { announced = false }
    }

    /// All the waiting files, for their dialog; none wait afterwards.
    mutating func take() -> [URL] {
        defer {
            urls = []
            announced = false
        }
        return urls
    }
}

// MARK: - ⌘V on the Library

/// What a ⌘V on the Library carries: files copied in Finder (the same
/// dialog as a drop) or a link (the link dialog, filled in).
nonisolated enum LibraryPaste: Equatable {
    case files([URL])
    case link(String)

    /// The pasteboard read for the Library: file URLs first, then a web
    /// link as a URL or as plain text that starts with http(s)://. Any
    /// other text is not ours, and the ⌘V goes on as usual.
    static func read(from pasteboard: NSPasteboard) -> LibraryPaste? {
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !files.isEmpty {
            return .files(files)
        }
        if let text = pasteboard.string(forType: .string), let link = link(in: text) {
            return .link(link)
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
           let web = urls.first(where: { !$0.isFileURL }), let link = link(in: web.absoluteString) {
            return .link(link)
        }
        return nil
    }

    /// One link and nothing else: `https://…` or `http://…` (the dialog
    /// explains why http is refused).
    static func link(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://"),
              !trimmed.contains(where: \.isWhitespace) else { return nil }
        return trimmed
    }
}

/// A key monitor for ⌘V while the Library list is on screen. Only when
/// the Library's own window is key with no sheet over it and no text
/// field or text view has the cursor — a paste into the search field, a
/// transcript or a title stays a paste, and so does one in any other
/// Daisy window. Handled pastes are swallowed; everything else goes on
/// to the Edit menu.
@MainActor
final class LibraryPasteMonitor {
    private var token: Any?
    /// The window the Library list sits in (`WindowFinder`); nil until
    /// the list is in one, and then no ⌘V is taken.
    weak var window: NSWindow?

    func install(_ handle: @escaping @MainActor (LibraryPaste) -> Void) {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard Self.isPaste(event),
                  let library = self?.window, let window = event.window, window === library, window.isKeyWindow,
                  window.attachedSheet == nil,
                  !Self.isEditingText(window.firstResponder),
                  let paste = LibraryPaste.read(from: .general) else { return event }
            handle(paste)
            return nil
        }
    }

    func remove() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }

    /// ⌘V by character on Latin layouts (Dvorak included), by the V key
    /// on the others — the same rule the Edit menu's shortcut follows.
    private static func isPaste(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .command else {
            return false
        }
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if chars == "v" { return true }
        return !chars.unicodeScalars.allSatisfy(\.isASCII) && event.keyCode == UInt16(kVK_ANSI_V)
    }

    private static func isEditingText(_ responder: NSResponder?) -> Bool {
        // TextField's field editor and TextEditor are both NSText.
        responder is NSText
    }
}
