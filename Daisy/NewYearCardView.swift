// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NewYearCardView.swift
//  Daisy
//
//  The New Year card's window and the two pictures «Share» saves: a square
//  and a tall one for stories, drawn here from the same photograph and the
//  same figures (NewYearCard.swift). The card is paper and ink whatever the
//  Mac's appearance, like a card that came by post. The photograph is never
//  cropped or written over.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Paper and ink

private enum Card {
    static let paper = Color(red: 1, green: 254 / 255, blue: 252 / 255)
    static let ink = Color(red: 40 / 255, green: 40 / 255, blue: 36 / 255)
    static let caption = Color(red: 98 / 255, green: 98 / 255, blue: 93 / 255)
    static let note = Color(red: 112 / 255, green: 111 / 255, blue: 105 / 255)
    static let photograph = "NewYearCard2026"

    static func font(_ size: CGFloat, _ weight: CGFloat = 400) -> Font {
        DaisyBrandFont.font(size: size, weight: weight)
    }
}

private struct CardPhotograph: View {
    let width: CGFloat

    var body: some View {
        Image(Card.photograph)
            .resizable()
            .interpolation(.high)
            .aspectRatio(16 / 9, contentMode: .fit)
            // Both sides fixed: beside a column that takes what is left, a
            // picture free to shrink would give up height and show margins.
            .frame(width: width, height: width * 9 / 16)
            .accessibilityHidden(true)
    }
}

// MARK: - The window

struct NewYearCardSheet: View {
    let figures: NewYearCard.Figures
    var copy = NewYearCopy()
    /// The tallest the window may be on this display. A 13-inch MacBook Air
    /// with the Dock shown leaves about 700: the whole card is then drawn
    /// smaller, photograph and all, so nothing scrolls or is cut.
    var maxHeight: CGFloat = .infinity
    var showsWhatsNewLink = NewYearCard.linksToWhatsNew
    var openWhatsNew: @MainActor () -> Void = {}
    var close: @MainActor () -> Void = {}

    static let width: CGFloat = 760

    /// With figures the card is 800 tall. Without them it is the greeting
    /// alone (Egor 27.12: no paragraph in their place), and the window is
    /// cut to it instead of leaving a hole above the buttons.
    static func height(for figures: NewYearCard.Figures) -> CGFloat {
        figures.isEnough ? 800 : 680
    }

    private var height: CGFloat { Self.height(for: figures) }

    /// 1 where the card fits; otherwise what brings its height to the limit.
    nonisolated static func scale(height: CGFloat, maxHeight: CGFloat) -> CGFloat {
        guard maxHeight > 0, maxHeight < height else { return 1 }
        return maxHeight / height
    }

    var body: some View {
        let scale = Self.scale(height: height, maxHeight: maxHeight)
        return card
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: Self.width * scale, height: height * scale, alignment: .topLeading)
            .background(Card.paper)
        .environment(\.colorScheme, .light)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardPhotograph(width: Self.width)
            VStack(alignment: .leading, spacing: 0) {
                Text(copy.text("title"))
                    .font(Card.font(56, 600))
                    .tracking(-0.037 * 56)
                    .accessibilityAddTraits(.isHeader)
                Text(copy.text("thanks"))
                    .font(Card.font(22))
                    .padding(.top, 6)
                if figures.isEnough {
                    HStack(alignment: .top, spacing: 44) {
                        ForEach(figures.shown) { figure in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(copy.value(figure.kind, figure.value, in: .window))
                                    .font(Card.font(44, 600))
                                    .tracking(-0.02 * 44)
                                Text(copy.caption(figure.kind, figure.value, in: .window))
                                    .font(Card.font(15))
                                    .foregroundStyle(Card.caption)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.top, 30)
                    Text(copy.text("note"))
                        .font(Card.font(14))
                        .foregroundStyle(Card.note)
                        .padding(.top, 18)
                }
                Spacer(minLength: 20)
                HStack(spacing: 12) {
                    Text(copy.text("signature"))
                        .font(Card.font(16, 500))
                    Spacer()
                    if figures.isEnough {
                        Menu {
                            Button(copy.text("square")) { NewYearShare.save(.square, figures: figures, copy: copy) }
                            Button(copy.text("story")) { NewYearShare.save(.story, figures: figures, copy: copy) }
                        } label: {
                            Text(copy.text("share"))
                                .font(Card.font(15, 500))
                                .foregroundStyle(Card.ink)
                                .padding(.horizontal, 20)
                                .frame(height: 40)
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Card.ink.opacity(0.28)))
                                .contentShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    } else if showsWhatsNewLink {
                        Button(action: openWhatsNew) {
                            Text(copy.text("whatsNew"))
                                .font(Card.font(15, 500))
                                .underline()
                                .foregroundStyle(Card.ink)
                                .padding(.horizontal, 8)
                                .frame(height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button(action: close) {
                        Text(copy.text("continue"))
                            .font(Card.font(15, 500))
                            .foregroundStyle(Card.paper)
                            .padding(.horizontal, 22)
                            .frame(height: 40)
                            .background(Card.ink, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .foregroundStyle(Card.ink)
            .padding(.horizontal, 48)
            .padding(.top, 30)
            .padding(.bottom, 36)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: Self.width, height: height, alignment: .top)
    }
}

// MARK: - The pictures to share

/// Daisy's mark and name on the photograph, top left (Egor 27.12): white,
/// the flower's centre orange, as a daisy is. Nothing under it: no plate,
/// no shadow, the photograph's sky is dark enough. The mark is the app's own
/// vector; the name is set in the brand typeface, as on the site.
private struct PhotographLogo: View {
    let markSize: CGFloat
    let wordSize: CGFloat
    private static let centre = Color(red: 245 / 255, green: 161 / 255, blue: 75 / 255)

    var body: some View {
        HStack(spacing: markSize * 0.24) {
            DaisyMark(size: markSize, tint: Card.paper)
                // The core of the vector is a circle of 10.5 in a 100 box.
                .overlay(Circle().fill(Self.centre).frame(width: markSize * 0.215, height: markSize * 0.215))
            Text(verbatim: "Daisy")
                .font(Card.font(wordSize, 600))
                .tracking(-0.03 * wordSize)
                .foregroundStyle(Card.paper)
        }
        .fixedSize()
        .accessibilityHidden(true)
    }
}

private struct SharePictureTitle: View {
    let copy: NewYearCopy
    let size: CGFloat

    var body: some View {
        Text(copy.text("myYear"))
            .font(Card.font(size, 600))
            .tracking(-0.037 * size)
            .lineLimit(1)
            .foregroundStyle(Card.ink)
    }
}

struct NewYearSharePicture: View {
    enum Format: String, CaseIterable, Sendable {
        case square, story

        var size: CGSize {
            switch self {
            case .square: CGSize(width: 1080, height: 1080)
            case .story: CGSize(width: 1080, height: 1920)
            }
        }
    }

    let format: Format
    let figures: NewYearCard.Figures
    let copy: NewYearCopy

    var body: some View {
        Group {
            switch format {
            case .square: square
            case .story: story
            }
        }
        .frame(width: format.size.width, height: format.size.height, alignment: .top)
        .background(Card.paper)
        .environment(\.colorScheme, .light)
    }

    private var square: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardPhotograph(width: 1080)
                .overlay(alignment: .topLeading) {
                    PhotographLogo(markSize: 52, wordSize: 46).padding(.leading, 72).padding(.top, 56)
                }
            VStack(alignment: .leading, spacing: 0) {
                SharePictureTitle(copy: copy, size: 72)
                HStack(alignment: .top, spacing: 56) {
                    ForEach(figures.shown) { figure in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(copy.value(figure.kind, figure.value, in: .picture))
                                .font(Card.font(96, 600))
                                .tracking(-0.03 * 96)
                                .lineLimit(1)
                            Text(copy.caption(figure.kind, figure.value, in: .picture))
                                .font(Card.font(32))
                                .foregroundStyle(Card.caption)
                                .lineLimit(1)
                        }
                        .fixedSize()
                    }
                }
                .padding(.top, 44)
            }
            .foregroundStyle(Card.ink)
            .padding(.horizontal, 72)
            .padding(.top, 60)
        }
    }

    /// Nothing below 1580: the bottom of a story is the app's own controls.
    private var story: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardPhotograph(width: 1080)
                .overlay(alignment: .topLeading) {
                    PhotographLogo(markSize: 60, wordSize: 52).padding(.leading, 100).padding(.top, 64)
                }
                .padding(.top, 250)
            // Lines are boxed at their type size, so the gaps are the
            // mock-up's: 72 under the photograph, 64 under the title, 60
            // between the figures, the last one ending above 1580.
            SharePictureTitle(copy: copy, size: 96)
                .frame(height: 96)
                .padding(.horizontal, 100)
                .padding(.top, 72)
            VStack(spacing: 60) {
                ForEach(figures.shown) { figure in
                    HStack(alignment: .firstTextBaseline, spacing: 24) {
                        Text(copy.value(figure.kind, figure.value, in: .picture))
                            .font(Card.font(112, 600))
                            .tracking(-0.03 * 112)
                            .lineLimit(1)
                            .foregroundStyle(Card.ink)
                        Spacer(minLength: 0)
                        Text(copy.caption(figure.kind, figure.value, in: .picture))
                            .font(Card.font(40))
                            .foregroundStyle(Card.caption)
                            .lineLimit(1)
                    }
                    .frame(height: 112)
                }
            }
            .padding(.horizontal, 100)
            .padding(.top, 64)
        }
    }
}

@MainActor
enum NewYearShare {
    /// The picture as a PNG at its own size in pixels, whatever the display.
    static func png(_ format: NewYearSharePicture.Format, figures: NewYearCard.Figures,
                    copy: NewYearCopy = NewYearCopy()) -> Data? {
        let renderer = ImageRenderer(content: NewYearSharePicture(format: format, figures: figures, copy: copy))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// The Mac's own save window, the name filled in.
    static func save(_ format: NewYearSharePicture.Format, figures: NewYearCard.Figures, copy: NewYearCopy) {
        guard let data = png(format, figures: figures, copy: copy) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = copy.text("file.\(format.rawValue)") + ".png"
        panel.begin { answer in
            guard answer == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                NSApp.presentError(error)
            }
        }
    }
}

// MARK: - Opening it

/// Opens the card once in its season, after the process-tap question (a
/// sheet of its own) is out of the way, and whenever the Help menu asks.
struct NewYearCardPresenter: ViewModifier {
    let settings: AppSettings
    let tapPermissionShowing: Bool
    @Bindable private var nav = AppNavigation.shared
    @State private var presented = false
    @State private var waiting: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(
                get: { presented },
                set: { shown in
                    presented = shown
                    if !shown { nav.showsNewYearCard = false }
                }
            )) {
                NewYearCardSheet(
                    figures: NewYearCard.figures(days: UsageStats.shared.days),
                    maxHeight: WhatsNewSheet.heightLimit(under: AppNavigation.mainWindow),
                    openWhatsNew: { nav.showsWhatsNew = true },
                    close: { nav.showsNewYearCard = false })
                    // Here, not in the sheet: drawn in a test, the sheet
                    // must not write the person's own preferences.
                    .onAppear {
                        NewYearCard.markSeen()
                        NewYearCard.openedThisRun = true
                    }
            }
            .onChange(of: nav.showsNewYearCard, initial: true) { _, wanted in
                waiting?.cancel()
                guard wanted else {
                    presented = false
                    return
                }
                waiting = Task { @MainActor in
                    guard await SheetQueue.waitUntilClear(), nav.showsNewYearCard else { return }
                    presented = true
                }
            }
            .task(id: settings.hasShownFirstRun) {
                guard NewYearCard.claimsLaunch(hasShownFirstRun: settings.hasShownFirstRun),
                      !ProcessTapPermission.shouldAsk else { return }
                // Let the window settle first, as «What's New» does.
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                await openAtLaunch()
            }
            .onChange(of: tapPermissionShowing) { _, showing in
                if !showing, NewYearCard.claimsLaunch(hasShownFirstRun: settings.hasShownFirstRun),
                   !NewYearCard.settledThisLaunch {
                    Task { @MainActor in await openAtLaunch() }
                }
            }
            // A Daisy that was running before the season began.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                openOnActivation()
            }
    }

    /// Daisy came to the front. Nothing waits here: if now is a bad moment,
    /// the next time it comes to the front is asked again.
    private func openOnActivation() {
        guard !TestHost.isActive, let window = AppNavigation.mainWindow, window.isVisible else { return }
        let sheetUp = window.attachedSheet != nil || nav.panel != nil || nav.showsWhatsNew
            || nav.showsNewYearCard || tapPermissionShowing
        // The launch's own decision is still on its way: leave it to that.
        let launching = NewYearCard.claimsLaunch(hasShownFirstRun: settings.hasShownFirstRun)
            && !NewYearCard.settledThisLaunch
        guard !launching, NewYearCard.opensOnActivation(
            due: NewYearCard.opens(hasShownFirstRun: settings.hasShownFirstRun),
            openedThisRun: NewYearCard.openedThisRun,
            busy: RecordingSession.isRecordingLive || RecordingSession.dictationIsLive,
            sheetUp: sheetUp) else { return }
        nav.showsNewYearCard = true
    }

    private func openAtLaunch() async {
        if await SheetQueue.waitForNoPanel(),
           // Opened from Help meanwhile: seen already.
           NewYearCard.opens(hasShownFirstRun: settings.hasShownFirstRun) {
            nav.showsNewYearCard = true
        }
        NewYearCard.settledThisLaunch = true
    }
}
