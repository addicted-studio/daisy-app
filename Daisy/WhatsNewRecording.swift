// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WhatsNewRecording.swift
//  Daisy
//
//  «What's New in Daisy», the edition of 25.12 (Egor: «онлайн-транскрипт
//  встреч переехал из того окошка в основное окно»): one animated scene
//  and two lines. The scene is a small Mac: the window under the menu-bar
//  icon holds a transcript, the transcript flies into the main window,
//  the recording's row lights up at the top of the Library's list and the
//  lines go on arriving there.
//
//  What it says is what the app does today (LiveRecordingView.swift): a
//  running meeting is a Library entry from its first second, with the live
//  transcript on its page. The window under the icon still exists, so
//  nothing here says it is gone. On a Mac in the light mode (8 GB,
//  LowMemoryMac) the transcript comes after the meeting, and the lines say
//  that instead of promising a live one.
//
//  27.12: the window has more pages than this one (WhatsNewPages.swift);
//  the sheet here turns them, and this scene is the transcript's page.
//
//  When it opens is in WhatsNew.swift.
//

import AppKit
import SwiftUI

// MARK: - The words

/// The window's lines, keyed (`whatsNew.recording.*`), both languages in
/// Localizable.xcstrings as manual entries.
nonisolated enum WhatsNewRecordingCopy {
    enum Key: String, CaseIterable {
        case title = "whatsNew.recording.title"
        case line = "whatsNew.recording.line"
        /// The light mode: there is no live transcript to promise.
        case titleLowMemory = "whatsNew.recording.lowMemory.title"
        case lineLowMemory = "whatsNew.recording.lowMemory.line"
        /// What VoiceOver hears in place of the scene.
        case scene = "whatsNew.recording.scene"
    }

    static func text(_ key: Key) -> String {
        String(localized: String.LocalizationValue(stringLiteral: key.rawValue))
    }

    static func title(lowMemory: Bool) -> Key { lowMemory ? .titleLowMemory : .title }
    static func line(lowMemory: Bool) -> Key { lowMemory ? .lineLowMemory : .line }
}

// MARK: - The window

struct WhatsNewRecordingSheet: View {
    private let audience: WhatsNewAudience
    private let pages: [WhatsNewPage]
    private let still: WhatsNewRecordingScene.Phase?
    private let openSettings: @MainActor () -> Void
    private let tryLight: @MainActor () -> Void
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss

    static let width: CGFloat = 640

    /// `audience`: nil is this Mac and this account. `start`: the page it
    /// opens on, the first by default. `still`: the scenes stand instead
    /// of playing, the transcript's at that moment (the tests' pictures).
    /// `openSettings`: nil is Settings at the subscription's block, where
    /// the cloud's switches are.
    init(audience: WhatsNewAudience? = nil, start: WhatsNewPage? = nil,
         still: WhatsNewRecordingScene.Phase? = nil, openSettings: (@MainActor () -> Void)? = nil,
         tryLight: (@MainActor () -> Void)? = nil) {
        let audience = audience ?? .current
        self.audience = audience
        pages = audience.pages
        self.still = still
        self.openSettings = openSettings ?? { AppNavigation.shared.openInSettings(.ai, row: .daisySubscription) }
        // nil: Light becomes the dictation model and its pack downloads.
        self.tryLight = tryLight ?? { LightModelOffer.accept() }
        _index = State(initialValue: start.flatMap { audience.pages.firstIndex(of: $0) } ?? 0)
    }

    private var page: WhatsNewPage { pages[min(index, pages.count - 1)] }
    private var isLast: Bool { index == pages.count - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(WhatsNewPagesCopy.title(page, for: audience))
                    .font(.daisyDisplay(size: 26))
                    .tracking(-0.6)
                    .foregroundStyle(Color.daisyTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                // Two lines' room on every page: the window keeps its
                // height from one page to the next.
                Text(WhatsNewPagesCopy.line(page, for: audience))
                    .font(.system(size: 14))
                    .foregroundStyle(Color.daisyTextSecondary)
                    .lineLimit(2, reservesSpace: true)
            }
            // Clear of the close button.
            .padding(.trailing, 36)
            .padding(.bottom, 18)
            .id(page)
            .transition(.opacity)

            scene
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(WhatsNewPagesCopy.scene(page)))
                .id(page)
                .transition(.opacity)
                .padding(.bottom, 16)

            footer
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.daisyBgPrimary)
        .overlay(alignment: .topTrailing) { closeButton }
    }

    @ViewBuilder private var scene: some View {
        switch page {
        case .light: WhatsNewLightScene(plays: still == nil, megabytes: audience.lightMegabytes)
        case .records: WhatsNewRecordsScene(plays: still == nil, stillMoved: still != .window)
        case .dictionary: WhatsNewDictionaryScene(plays: still == nil, stillMoved: still != .window)
        case .menu: WhatsNewMenuScene(plays: still == nil)
        case .transcript:
            WhatsNewRecordingScene(still: still, showsTranscript: !audience.lowMemory, topMenu: audience.topMenu)
        case .bloom: WhatsNewBloomScene(plays: still == nil)
        case .cloud: WhatsNewCloudScene(plays: still == nil)
        }
    }

    /// The cloud's way on at the left, the pages' dots in the middle,
    /// «Next» at the right; on the last page it is «Done».
    private var footer: some View {
        ZStack {
            if pages.count > 1 {
                HStack(spacing: 6) {
                    ForEach(pages.indices, id: \.self) { dot in
                        Circle()
                            .fill(Color.daisyTextPrimary.opacity(dot == index ? 0.85 : 0.18))
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityHidden(true)
            }
            HStack(spacing: 8) {
                if page == .cloud {
                    Button {
                        openSettings()
                        dismiss()
                    } label: {
                        Text(WhatsNewPagesCopy.text(audience.subscribed ? .openSettings : .subscription))
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.daisySecondary)
                }
                Spacer(minLength: 0)
                // The left arrow goes a page back; nothing to see.
                Button { go(to: index - 1) } label: { Text(WhatsNewPagesCopy.text(.back)) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .buttonStyle(.plain)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .disabled(index == 0)
                if page == .light {
                    // An offer, so two answers: «Skip» changes nothing,
                    // «Try it» is the yes. Both go on to the next page.
                    Button { advance() } label: {
                        Text(WhatsNewPagesCopy.text(.lightSkip))
                            .frame(minWidth: 72)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.daisySecondary)
                    Button {
                        tryLight()
                        advance()
                    } label: {
                        Text(WhatsNewPagesCopy.text(.lightTry))
                            .frame(minWidth: 72)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.daisyPrimary)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button { advance() } label: {
                        Text(WhatsNewPagesCopy.text(isLast ? .done : .next))
                            .frame(minWidth: 72)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.daisyPrimary)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func advance() {
        if isLast { dismiss() } else { go(to: index + 1) }
    }

    private func go(to target: Int) {
        guard pages.indices.contains(target) else { return }
        withAnimation(.easeInOut(duration: 0.25)) { index = target }
    }

    /// Where a window's way out is looked for; Esc does the same.
    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.daisyTextSecondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.daisyBgElevated))
                .overlay(Circle().strokeBorder(Color.daisyDivider, lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help(String(localized: "Close"))
        .accessibilityLabel(Text("Close"))
        .padding(16)
    }
}

// MARK: - The scene

/// A small Mac, drawn with no words: the menu bar with Daisy's icon and
/// its window, and the main window with the Library in it.
struct WhatsNewRecordingScene: View {
    /// The moments of one pass.
    nonisolated enum Phase: Equatable {
        /// The transcript is in the window under the icon.
        case window
        /// It has flown into the main window; the recording's row is lit.
        case moved
        /// And goes on there, line by line.
        case live
    }

    /// Nil: it plays, over and over. A phase: it stands at that moment.
    /// With Reduce Motion on it stands at the end.
    let still: Phase?
    /// False in the light mode: the recording moves, with no lines of
    /// transcript to show while it runs.
    let showsTranscript: Bool
    /// The main window as it is with the top bar: no sidebar, the
    /// sections in the title row.
    var topMenu = false

    @State private var phase: Phase = .window
    @State private var lines = Self.firstLines
    @State private var dotDimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let size = CGSize(width: 592, height: 252)
    nonisolated static let firstLines = 3
    nonisolated static let allLines = 6

    private var plays: Bool { still == nil && !reduceMotion }
    private var shown: Phase { still ?? (reduceMotion ? .live : phase) }
    private var shownLines: Int {
        guard plays else { return shown == .live ? Self.allLines : Self.firstLines }
        return lines
    }
    private var inMainWindow: Bool { shown != .window }
    /// The main window takes the middle once the window under the icon
    /// has gone from beside it.
    private var windowShift: CGFloat { inMainWindow ? Layout.centred : 0 }
    private var sidebarWidth: CGFloat { topMenu ? 0 : Layout.sidebar }

    var body: some View {
        ZStack(alignment: .topLeading) {
            menuBar
            mainWindow
                .offset(x: Layout.window.minX + windowShift, y: Layout.window.minY)
            iconWindow
                .offset(x: Layout.popover.minX, y: Layout.popover.minY)
                .opacity(inMainWindow ? 0 : 1)
                .scaleEffect(inMainWindow ? 0.92 : 1, anchor: UnitPoint(x: 0.5, y: 0))
            // What moves: the same block in either place.
            travellingBlock
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.daisyBgElevated))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.daisyDivider, lineWidth: 0.5))
        .task(id: plays) {
            guard plays else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dotDimmed = true }
            do { try await play() } catch {}
        }
    }

    /// One pass after another, until the window closes.
    private func play() async throws {
        while true {
            try await Task.sleep(for: .seconds(1.6))
            withAnimation(.spring(duration: 0.8, bounce: 0.18)) { phase = .moved }
            try await Task.sleep(for: .seconds(1.0))
            withAnimation(.easeOut(duration: 0.3)) { phase = .live }
            for count in (Self.firstLines + 1)...Self.allLines {
                try await Task.sleep(for: .seconds(0.65))
                withAnimation(.easeOut(duration: 0.3)) { lines = count }
            }
            try await Task.sleep(for: .seconds(2.6))
            withAnimation(.easeInOut(duration: 0.5)) {
                phase = .window
                lines = Self.firstLines
            }
        }
    }

    // MARK: Where things are

    private enum Layout {
        static let menuBarHeight: CGFloat = 22
        static let iconX: CGFloat = 494
        static let window = CGRect(x: 24, y: 44, width: 380, height: 188)
        static let popover = CGRect(x: 420, y: 30, width: 148, height: 122)
        /// How far the main window moves to stand in the middle.
        static let centred: CGFloat = (WhatsNewRecordingScene.size.width - window.width) / 2 - window.minX
        static let titleBar: CGFloat = 20
        static let sidebar: CGFloat = 62
        static let list: CGFloat = 118
        /// The transcript block's corner and width, under the icon…
        static let blockInPopover = CGRect(x: popover.minX + 14, y: popover.minY + 38, width: 120, height: 0)
        /// …and on the recording's page.
        static let blockInWindow = CGRect(x: window.minX + sidebar + list + 18, y: window.minY + titleBar + 44,
                                          width: 150, height: 0)
        /// How much of the block's width each line takes.
        static let lineWidths: [CGFloat] = [1, 0.78, 0.92, 0.6, 0.96, 0.7]
    }

    // MARK: The menu bar and the window under the icon

    private var menuBar: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.daisyTextPrimary.opacity(0.06))
                .frame(width: Self.size.width, height: Layout.menuBarHeight)
            // The other icons up there.
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(Color.daisyTextPrimary.opacity(0.16))
                    .frame(width: 14, height: 6)
                    .offset(x: Layout.iconX + 30 + CGFloat(index) * 24, y: 8)
            }
            Image(nsImage: DaisyMark.menuBarImage)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(Color.daisyTextPrimary)
                .frame(width: 15, height: 15)
                .offset(x: Layout.iconX - 7.5, y: 3.5)
        }
    }

    private var iconWindow: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                recordingDot
                bar(width: 54, opacity: 0.22)
            }
            .padding(.leading, 14)
            .padding(.top, 14)
            Spacer(minLength: 0)
        }
        .frame(width: Layout.popover.width, height: Layout.popover.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.daisyBgPrimary))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.daisyDivider, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    // MARK: The main window

    private var mainWindow: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(Color.daisyTextPrimary.opacity(0.16)).frame(width: 7, height: 7)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 9)
            .frame(height: Layout.titleBar)
            .overlay {
                if topMenu {
                    HStack(spacing: 4) {
                        ForEach(0..<4, id: \.self) { index in
                            // The Library is the section open.
                            bar(width: 26, opacity: index == 1 ? 0.42 : 0.14)
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: 0) {
                if !topMenu {
                    sidebar
                    Divider()
                }
                list
                Divider()
                page
            }
        }
        .frame(width: Layout.window.width, height: Layout.window.height)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.daisyBgPrimary))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.daisyDivider, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(0..<4, id: \.self) { index in
                // The Library is the section open.
                bar(width: index == 1 ? 40 : 32, opacity: index == 1 ? 0.42 : 0.16)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .padding(.top, 12)
        .frame(width: Layout.sidebar, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(Color.daisyBgSidebar)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            if inMainWindow {
                // The recording that runs, at the top and selected.
                VStack(alignment: .leading, spacing: 6) {
                    bar(width: 70, opacity: 0.5)
                    HStack(spacing: 5) {
                        recordingDot
                        bar(width: 40, opacity: 0.22)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.daisySelectionBackground))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            ForEach(0..<3, id: \.self) { index in
                VStack(alignment: .leading, spacing: 6) {
                    bar(width: [64, 78, 56][index], opacity: 0.22)
                    bar(width: [44, 36, 48][index], opacity: 0.12)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(width: Layout.list, alignment: .leading)
        .frame(maxHeight: .infinity)
        .clipped()
    }

    /// The recording's page: its title and state. The transcript's lines
    /// are the travelling block, drawn over it.
    private var page: some View {
        VStack(alignment: .leading, spacing: 8) {
            bar(width: 96, opacity: 0.5)
            HStack(spacing: 5) {
                recordingDot
                bar(width: 46, opacity: 0.22)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 18)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(inMainWindow ? 1 : 0)
    }

    // MARK: The transcript

    private var travellingBlock: some View {
        let place = inMainWindow
            ? Layout.blockInWindow.offsetBy(dx: sidebarWidth - Layout.sidebar, dy: 0) : Layout.blockInPopover
        return VStack(alignment: .leading, spacing: 9) {
            ForEach(0..<Self.allLines, id: \.self) { index in
                Capsule()
                    .fill(Color.daisyTextPrimary.opacity(0.55))
                    .frame(width: place.width * Layout.lineWidths[index], height: 6)
                    .opacity(index < shownLines ? 1 : 0)
            }
        }
        .offset(x: place.minX + windowShift, y: place.minY)
        .opacity(showsTranscript ? 1 : 0)
    }

    // MARK: Pieces

    private var recordingDot: some View {
        Circle()
            .fill(Color.daisyRecording)
            .frame(width: 7, height: 7)
            .opacity(plays && dotDimmed ? 0.35 : 1)
    }

    private func bar(width: CGFloat, opacity: Double) -> some View {
        Capsule()
            .fill(Color.daisyTextPrimary.opacity(opacity))
            .frame(width: width, height: 6)
    }
}
