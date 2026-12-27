// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MainTopBar.swift
//  Daisy
//
//  The main window's one bar, in the row of the traffic lights (Egor,
//  27.12.2026). It took the place of the sidebar:
//
//    ● ● ●  [Daisy]        [ Home  Library  Dictation  My style ] (⚙)        (model) [Record]
//
//  • «Daisy» opens About. While an update waits, the same spot is the
//    violet «Update» capsule instead.
//  • The capsule in the middle is the window's navigation — a tab bar.
//  • The gear next to it opens Settings.
//  • On the right: the model download as a ring, and Record. While a recording runs the right side is Pause with the
//    timer, Stop, and a ⋯ menu that holds «Stop & discard».
//
//  When the window is narrow the bar gives up words before it gives up
//  controls (`TopBarDensity`): first the titles of the sections that are
//  not selected, then the words on the right.
//
//  `MainTopBar` reads the app's state; `MainTopBarContent` draws from
//  plain values, so tests can draw every state without a recording.
//

import AppKit
import SwiftUI

// MARK: - Metrics

enum TopBarMetrics {
    /// The bar is as tall as a window toolbar, so the traffic lights sit
    /// on its centre line.
    static let height: CGFloat = 52
    /// Every control in the bar.
    static let controlHeight: CGFloat = 34
    /// Where the bar's own content starts: past the traffic lights.
    static let trafficLightsWidth: CGFloat = 88
    /// The same edge in full screen, where there are no traffic lights.
    static let fullScreenLeading: CGFloat = 16
    static let trailingPadding: CGFloat = 14
    /// The least air between the three groups.
    static let groupGap: CGFloat = 12
}

/// How many words the bar can afford, widest first.
enum TopBarDensity: Int, CaseIterable, Comparable {
    /// Everything spelled out.
    case full
    /// Sections that are not selected show only their icons.
    case iconSections
    /// And the controls on the right lose their words (the timer stays).
    case iconControls
    /// And the selected section too. Only when nothing else fits.
    case minimal

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    func showsTitle(of section: MainSection, selected: MainSection) -> Bool {
        switch self {
        case .full: true
        case .iconSections, .iconControls: section == selected
        case .minimal: false
        }
    }

    var showsControlWords: Bool { self < .iconControls }
}

// MARK: - State

/// The update capsule: an update is there to install, or still coming down.
enum TopBarUpdate: Equatable {
    case available(version: String)
    case downloading(version: String)
}

struct MainTopBarState: Equatable {
    var section: MainSection = .home
    var status: RecordingSession.Status = .idle
    var elapsed: TimeInterval = 0
    /// The global record hotkey as text, nil when there is none.
    var hotkeyLabel: String?
    var update: TopBarUpdate?
    var modelLoad: ModelLoadActivity?
    var isFullScreen = false

    var isCapturing: Bool { status == .recording || status == .paused }

    /// The update capsule waits while a recording runs or is paused —
    /// nobody restarts the app in the middle of a call — and the Daisy
    /// capsule is back in its place.
    var shownUpdate: TopBarUpdate? { isCapturing ? nil : update }
}

struct MainTopBarActions {
    var select: (MainSection) -> Void = { _ in }
    var openAbout: () -> Void = {}
    var openSettings: () -> Void = {}
    /// Record, pause or resume — whatever the capsule says.
    var toggleRecording: () -> Void = {}
    var stop: () -> Void = {}
    var discard: () -> Void = {}
    var update: () -> Void = {}
}

// MARK: - Live bar

struct MainTopBar: View {
    @Bindable var session: RecordingSession
    @Bindable var settings: AppSettings
    @Bindable private var nav = AppNavigation.shared
    @Bindable private var updater = SparkleUpdater.shared
    @State private var isFullScreen = false

    var body: some View {
        MainTopBarContent(state: state, actions: actions)
            .background(WindowFinder { isFullScreen = $0?.styleMask.contains(.fullScreen) ?? false })
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
                if (note.object as? NSWindow) === AppNavigation.mainWindow { isFullScreen = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
                if (note.object as? NSWindow) === AppNavigation.mainWindow { isFullScreen = false }
            }
    }

    private var state: MainTopBarState {
        MainTopBarState(
            section: nav.section,
            status: session.status,
            elapsed: session.elapsed,
            hotkeyLabel: settings.recordHotkey.keyCode == nil ? nil : settings.recordHotkey.label,
            update: update,
            modelLoad: ModelLoadActivity.current(settings: settings),
            isFullScreen: isFullScreen
        )
    }

    /// Installs what is downloaded; while Sparkle is still fetching it,
    /// says so and waits — a click then did nothing (29.09).
    private var update: TopBarUpdate? {
        guard let available = updater.availableUpdate else { return nil }
        if updater.stagedVersion == nil, let downloading = updater.downloadingVersion {
            return .downloading(version: downloading)
        }
        return .available(version: available.shortVersion)
    }

    private var actions: MainTopBarActions {
        MainTopBarActions(
            select: { nav.section = $0 },
            openAbout: { nav.openAbout() },
            openSettings: { nav.openSettings() },
            toggleRecording: {
                switch session.status {
                case .recording: Task { await session.pause() }
                case .paused: Task { await session.resume() }
                case .idle, .finished, .failed: Task { await session.start() }
                case .preparing, .stopping, .summarizing: break
                }
            },
            stop: { Task { await session.stop() } },
            // Never without the confirmation alert — the same one the
            // widget's right-click menu raises.
            discard: { DiscardRecordingPrompt.confirmAndDiscard(session) },
            update: { updater.checkOrInstall() }
        )
    }
}

// MARK: - Drawn bar

struct MainTopBarContent: View {
    let state: MainTopBarState
    let actions: MainTopBarActions

    var body: some View {
        // The first row that fits wins; the last one is drawn even when it
        // does not, and `TopBarLayout` keeps its groups from overlapping.
        ViewThatFits(in: .horizontal) {
            ForEach(TopBarDensity.allCases, id: \.self) { density in
                row(density)
            }
        }
        .frame(height: TopBarMetrics.height)
        .frame(maxWidth: .infinity)
        // The empty stretches of the bar move the window, as a title bar
        // does: the bar lies where the title bar was.
        .background(WindowDragArea())
        // Above the page: a page's background reaches up under the title
        // bar (backgrounds ignore the safe area) and would cover the bar.
        .zIndex(1)
    }

    private func row(_ density: TopBarDensity) -> some View {
        TopBarLayout {
            // The Daisy capsule turns into «Update» while there is one to
            // install (Egor, 27.12.2026): one spot, never two capsules.
            // About stays in the Daisy menu meanwhile.
            Group {
                if let update = state.shownUpdate {
                    UpdateCapsule(update: update, showsWords: density.showsControlWords, action: actions.update)
                } else {
                    BrandCapsule(action: actions.openAbout)
                }
            }
            .padding(.leading, state.isFullScreen ? TopBarMetrics.fullScreenLeading : TopBarMetrics.trafficLightsWidth)
            HStack(spacing: 8) {
                SectionMenu(selected: state.section, density: density, select: actions.select)
                TopBarRoundButton(
                    systemImage: "gearshape",
                    motion: .rotate,
                    title: String(localized: "Settings"),
                    action: actions.openSettings
                )
            }
            HStack(spacing: 8) {
                if let load = state.modelLoad {
                    ModelLoadRing(activity: load)
                }
                RecordControls(state: state, showsWords: density.showsControlWords, actions: actions)
            }
            .padding(.trailing, TopBarMetrics.trailingPadding)
        }
    }
}

/// Three groups in a row: the first at the left edge, the last at the
/// right, the middle one centred in the window while there is room and
/// pushed off-centre — never over a neighbour — when there is not.
struct TopBarLayout: Layout {
    var gap: CGFloat = TopBarMetrics.groupGap

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        let needed = widths.reduce(0, +) + gap * CGFloat(max(subviews.count - 1, 0))
        return CGSize(width: proposal.width ?? needed, height: TopBarMetrics.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let x = Self.middleX(width: bounds.width, leading: sizes[0].width, middle: sizes[1].width,
                             trailing: sizes[2].width, gap: gap)
        let y = bounds.midY
        subviews[0].place(at: CGPoint(x: bounds.minX, y: y), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.minX + x, y: y), anchor: .leading, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: y), anchor: .trailing, proposal: .unspecified)
    }

    /// Left edge of the middle group: centred, then kept clear of the
    /// right group, then — above all — of the left one.
    static func middleX(width: CGFloat, leading: CGFloat, middle: CGFloat, trailing: CGFloat, gap: CGFloat) -> CGFloat {
        let centred = (width - middle) / 2
        let rightLimit = width - trailing - gap - middle
        let leftLimit = leading + gap
        return max(min(centred, rightLimit), leftLimit)
    }
}

// MARK: - Daisy capsule

/// The wordmark, as a button: About. Text only — the daisy is never
/// redrawn here.
private struct BrandCapsule: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: "Daisy")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.daisyTextPrimary)
                .padding(.horizontal, 14)
                .frame(height: TopBarMetrics.controlHeight)
                .background(TopBarSurface(shape: Capsule()))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("About Daisy")
        .accessibilityLabel(Text("About Daisy"))
    }
}

/// The quiet ground the bar's neutral controls sit on, with the hover
/// tint inside it so the label keeps its ink.
private struct TopBarSurface<S: InsettableShape>: View {
    let shape: S
    var hovers = true

    var body: some View {
        // Glass, as the window toolbar's own items had (Egor, 27.12.2026:
        // «не стеклянные вот эти вот капсулы»); the glass draws its own rim.
        DaisyGlassBackdrop(shape: shape)
            .overlay(Color.clear.daisyHover(shape, isEnabled: hovers))
    }
}

// MARK: - Sections

/// The four sections as one capsule: a tab bar.
private struct SectionMenu: View {
    let selected: MainSection
    let density: TopBarDensity
    let select: (MainSection) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MainSection.primaryCases) { section in
                SectionMenuItem(
                    section: section,
                    isSelected: section == selected,
                    showsTitle: density.showsTitle(of: section, selected: selected)
                ) { select(section) }
            }
        }
        .padding(3)
        .frame(height: TopBarMetrics.controlHeight)
        .background(TopBarSurface(shape: Capsule(), hovers: false))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Sections"))
        .accessibilityAddTraits(.isTabBar)
    }
}

private struct SectionMenuItem: View {
    let section: MainSection
    let isSelected: Bool
    let showsTitle: Bool
    let action: () -> Void

    @State private var hoverCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                TopBarSymbol(systemImage: section.systemImage, motion: section.hoverMotion, trigger: hoverCount)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .frame(width: 18)
                if showsTitle {
                    Text(section.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(isSelected ? Color.daisyTextPrimary : Color.daisyTextSecondary)
            .padding(.horizontal, showsTitle ? 12 : 9)
            .frame(maxHeight: .infinity)
            .background(
                Capsule()
                    .fill(isSelected ? Color.daisySidebarSelection : Color.clear)
            )
            .contentShape(Capsule())
            // Nothing lights on the selected item: a second highlight
            // reads as a second selection.
            .daisyHover(Capsule(), isEnabled: !isSelected, overContent: false)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside, !reduceMotion { hoverCount &+= 1 }
        }
        .help(showsTitle ? "" : section.title)
        .accessibilityLabel(Text(section.title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - Animated symbols

/// The small motion a bar icon makes when the pointer arrives.
enum TopBarSymbolMotion {
    case bounce, wiggle, pulse, variableColor, rotate
}

extension MainSection {
    var hoverMotion: TopBarSymbolMotion {
        switch self {
        case .home: .bounce
        case .library: .wiggle
        // The caret blinks.
        case .dictation: .pulse
        case .voice: .variableColor
        }
    }
}

/// An SF Symbol that plays `motion` once each time `trigger` changes.
/// The caller leaves `trigger` alone under Reduce Motion.
struct TopBarSymbol: View {
    let systemImage: String
    let motion: TopBarSymbolMotion
    let trigger: Int

    var body: some View {
        let image = Image(systemName: systemImage).symbolRenderingMode(.monochrome)
        switch motion {
        case .bounce:
            image.symbolEffect(.bounce, value: trigger)
        case .pulse:
            image.symbolEffect(.pulse, options: .repeat(2).speed(2), value: trigger)
        case .variableColor:
            image.symbolEffect(.variableColor.iterative, value: trigger)
        case .wiggle:
            if #available(macOS 15.0, *) {
                image.symbolEffect(.wiggle, value: trigger)
            } else {
                image.symbolEffect(.bounce, value: trigger)
            }
        case .rotate:
            if #available(macOS 15.0, *) {
                image.symbolEffect(.rotate, value: trigger)
            } else {
                image.symbolEffect(.bounce, value: trigger)
            }
        }
    }
}

// MARK: - Round button

/// A round neutral control of the bar: the gear.
private struct TopBarRoundButton: View {
    let systemImage: String
    let motion: TopBarSymbolMotion
    let title: String
    let action: () -> Void

    @State private var hoverCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            TopBarSymbol(systemImage: systemImage, motion: motion, trigger: hoverCount)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Color.daisyTextPrimary)
                .frame(width: TopBarMetrics.controlHeight, height: TopBarMetrics.controlHeight)
                .background(TopBarSurface(shape: Circle()))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside, !reduceMotion { hoverCount &+= 1 }
        }
        .help(title)
        .accessibilityLabel(Text(title))
    }
}

// MARK: - Model download

/// The one-time speech-model download, as a ring with no words: the
/// numbers are in the tooltip and for VoiceOver. Nothing once the models
/// are ready — the bar simply has no ring then.
struct ModelLoadRing: View {
    let activity: ModelLoadActivity

    var body: some View {
        ZStack {
            TopBarSurface(shape: Circle(), hovers: false)
            if let fraction = activity.fraction {
                Circle()
                    .stroke(Color.daisyDivider, lineWidth: 2.5)
                    .frame(width: 18, height: 18)
                Circle()
                    .trim(from: 0, to: max(0.02, fraction))
                    .stroke(Color.daisyAccent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .frame(width: 18, height: 18)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.25), value: fraction)
            } else {
                // No fraction to show (checking the cache, Core ML
                // warming up): the system's own spinner.
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(width: TopBarMetrics.controlHeight, height: TopBarMetrics.controlHeight)
        .help(activity.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(activity.label))
    }
}

// MARK: - Update

/// «Update»: the one violet control in the app, white on it.
private struct UpdateCapsule: View {
    let update: TopBarUpdate
    let showsWords: Bool
    let action: () -> Void

    private var isDownloading: Bool {
        if case .downloading = update { return true }
        return false
    }

    private var tooltip: String {
        switch update {
        case .available(let version):
            String(localized: "Update available: \(version)")
        case .downloading(let version):
            String(localized: "sidebar.updateDownloading", defaultValue: "Downloading \(version)…")
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Group {
                    if isDownloading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                            .colorScheme(.dark)
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 12, weight: .bold))
                    }
                }
                .frame(width: 16)
                if showsWords {
                    Text(String(localized: "sidebar.update", defaultValue: "Update"))
                        .font(DaisyCapsuleMetrics.font)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, showsWords ? 14 : 0)
            .frame(minWidth: TopBarMetrics.controlHeight)
            .frame(height: TopBarMetrics.controlHeight)
            .background(
                DaisyGlassBackdrop(shape: Capsule(), tint: Color.daisyUpdateBadge)
                    .overlay(Color.clear.daisyHover(Capsule(), isEnabled: !isDownloading, ink: .white))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDownloading)
        .help(tooltip)
        .accessibilityLabel(Text(isDownloading ? tooltip : String(localized: "sidebar.update", defaultValue: "Update")))
    }
}

// MARK: - Record

/// Record on the right of the bar and, while a recording runs, what
/// stops it: Pause/Resume with the timer, Stop, and ⋯ with «Stop &
/// discard».
private struct RecordControls: View {
    let state: MainTopBarState
    let showsWords: Bool
    let actions: MainTopBarActions

    var body: some View {
        HStack(spacing: 8) {
            RecordCapsule(
                status: state.status,
                elapsed: state.elapsed,
                hotkeyLabel: state.hotkeyLabel,
                showsWords: showsWords,
                action: actions.toggleRecording
            )
            if state.isCapturing {
                stopButton
                moreMenu
            }
        }
    }

    /// Stop and save. Light: the capsule to its left is the one that
    /// says a microphone is live.
    private var stopButton: some View {
        Button(action: actions.stop) {
            HStack(spacing: 6) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 11, weight: .semibold))
                if showsWords {
                    Text(String(localized: "topbar.stop", defaultValue: "Stop"))
                        .font(DaisyCapsuleMetrics.font)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(Color.daisyTextPrimary)
            .padding(.horizontal, showsWords ? 14 : 0)
            .frame(minWidth: TopBarMetrics.controlHeight)
            .frame(height: TopBarMetrics.controlHeight)
            .background(TopBarSurface(shape: Capsule()))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Stop & save")
        .accessibilityLabel(Text("Stop & save"))
    }

    private var moreMenu: some View {
        Menu {
            Button(role: .destructive, action: actions.discard) {
                Label("Stop & discard", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.daisyTextPrimary)
                .frame(width: TopBarMetrics.controlHeight, height: TopBarMetrics.controlHeight)
                .background(TopBarSurface(shape: Circle()))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel(Text("More"))
    }
}

// MARK: - Moving the window

/// The bar's background: drag it to move the window, double-click it for
/// what the system does on a title bar's double click.
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Handle: NSView {
        // The window is moved by `mouseDown` below, not by the title bar
        // over the bar: a view that says yes here makes the title bar take
        // every click at its place, the bar's buttons' included.
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            guard event.clickCount == 2 else {
                window.performDrag(with: event)
                return
            }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "None": break
            case "Minimize": window.performMiniaturize(nil)
            default: window.performZoom(nil)
            }
        }
    }
}
