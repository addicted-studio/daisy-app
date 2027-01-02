// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MainView.swift
//  Daisy
//
//  Primary UI. One bar in the row of the traffic lights (MainTopBar.swift:
//  the Daisy capsule, the four sections, the gear, Record) and the
//  selected section's page under it. Until 27.12.2026 the sections were a
//  sidebar of a NavigationSplitView. Settings and About are sheets of
//  this window (SettingsPanel.swift, 01.11.2026): the gear and the Daisy
//  capsule bring them up.
//
//  Section selection is held in `AppNavigation.shared` so that other
//  surfaces (menu bar popover, floating widget) can route to a section
//  via:
//      AppNavigation.shared.section = .library
//      openWindow(id: "main")
//

import AppKit
import EventKit
import SwiftUI

// MARK: - Section enum

enum MainSection: String, Hashable, CaseIterable, Identifiable, Sendable {
    case home, library, dictation, voice

    var id: String { rawValue }

    /// Destinations that hold the user's own material: the items of the
    /// top bar's menu, in order. Settings and About are not sections
    /// since 31.10.2026: they are sheets of this window, opened by the
    /// gear and by the Daisy capsule.
    static var primaryCases: [MainSection] { allCases }

    var title: String {
        switch self {
        case .home:        String(localized: "Home")
        // Visible names since 29.12.2026: «Recordings» (meetings and
        // notes; it was «Library») and «Dictations» (the history only;
        // the vocabulary moved into My style). The cases keep their
        // names: they are saved and linked to.
        case .library:     String(localized: "Recordings")
        case .dictation:   String(localized: "Dictations")
        case .voice:       String(localized: "My style")
        }
    }

    var systemImage: String {
        switch self {
        case .home:        "house"
        // books.vertical reads as "your shelf of past meetings" —
        // matches Apple Books / Music's Library iconography. Was
        // `list.bullet.rectangle` while the section was called
        // History, which framed it as a chronological log; Library
        // reframes it as a curated collection, and the icon follows.
        case .library:     "books.vertical"
        // note.text reads as "a jotted note" — sits below Library as
        // the lighter, quick-capture counterpart (voice notes) to the
        // curated meeting shelf above it.
        // character.cursor.ibeam reads as "type / insert text at the
        // caret" — the universal dictation/typing affordance (same
        // glyph the old Settings → Dictation tab used). Reframes this
        // section as "where your dictated words live" alongside the
        // Library of meetings.
        case .dictation:   "character.cursor.ibeam"
        // waveform reads as "your voice" — pairs with the Voice section
        // that profiles how you speak/write.
        case .voice:       "waveform"
        }
    }
}

// MARK: - Shared navigation state

/// The tabs of Settings. Exposed here so external surfaces (the tour,
/// Home hints, error toasts) can deep-link to a tab — and, with
/// `AppNavigation.openInSettings(_:row:)`, to a row on it.
///
/// Eight tabs since 24.10.2026 (nine since 02.01.2027: the layout
/// fixer has its own, Egor), each answering one question rather
/// than mirroring a layer of code (plan «Настройки Daisy — новая
/// структура», 2026-10-23): General, Shortcuts, Meetings, Dictation,
/// AI, Library, Connections, Privacy. The six before them —
/// recording / transcription / summary / permissions, plus the «My
/// style» page — map onto the new ones by raw value and by the
/// deprecated statics below, so a stored or old-spelled tab still lands.
enum SettingsTab: String, Hashable, Sendable, CaseIterable {
    case general
    case shortcuts
    case meetings
    case dictation
    case layout
    case ai
    case library
    case connections
    case privacy

    /// Old raw values land on the tab that holds their content now.
    init?(rawValue: String) {
        switch rawValue {
        case "general": self = .general
        case "shortcuts": self = .shortcuts
        case "meetings", "recording": self = .meetings
        case "dictation", "transcription": self = .dictation
        case "layout": self = .layout
        case "ai", "summary", "voice": self = .ai
        case "library": self = .library
        case "connections": self = .connections
        case "privacy", "permissions": self = .privacy
        default: return nil
        }
    }

    @available(*, deprecated, renamed: "meetings")
    static var recording: SettingsTab { .meetings }
    @available(*, deprecated, renamed: "dictation")
    static var transcription: SettingsTab { .dictation }
    @available(*, deprecated, renamed: "ai")
    static var summary: SettingsTab { .ai }
    @available(*, deprecated, renamed: "privacy")
    static var permissions: SettingsTab { .privacy }
    @available(*, deprecated, renamed: "ai")
    static var voice: SettingsTab { .ai }

    nonisolated var title: String {
        switch self {
        case .general: String(localized: "settings.tab.general", defaultValue: "General")
        case .shortcuts: String(localized: "settings.tab.shortcuts", defaultValue: "Shortcuts")
        case .meetings: String(localized: "settings.tab.meetings", defaultValue: "Meetings")
        case .dictation: String(localized: "settings.tab.dictation", defaultValue: "Dictation")
        case .layout: String(localized: "settings.tab.layout", defaultValue: "Keyboard layout")
        case .ai: String(localized: "settings.tab.subscription", defaultValue: "Subscription")
        case .library: String(localized: "settings.tab.library", defaultValue: "Recordings")
        case .connections: String(localized: "settings.tab.connections", defaultValue: "Connections")
        case .privacy: String(localized: "settings.tab.privacy", defaultValue: "Privacy")
        }
    }

    /// «Settings → Meetings» — see `SettingsRow.path`, which messages use
    /// whenever the place has a row.
    nonisolated var path: String {
        String(localized: "Settings") + " → " + title
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "keyboard"
        case .meetings: "person.2.wave.2"
        case .dictation: "mic"
        case .layout: "globe"
        case .ai: "person.crop.circle"
        case .library: "books.vertical"
        case .connections: "link"
        case .privacy: "hand.raised"
        }
    }
}

/// Sub-section inside the Connections page. Lets external CTAs
/// (FirstRun, Home destination prompts) deep-link to a specific
/// card on the page — Calendar / Auto-routing / MCP server.
///
/// Notion briefly lived in Settings → General → Storage (1.0.5) but
/// came back to Connections in 1.0.7.16 — it's an outbound send-to
/// destination, so it renders as a "Notion" Section at the top of the
/// Auto-routing tab rather than getting its own case.
enum ConnectionSection: String, Hashable, Sendable {
    /// Where Daisy reads meetings from: Apple Calendar (EventKit) and
    /// Google Calendar (OAuth), side by side. In Permissions from build
    /// 42 until the Settings restructure (S3, Egor 24.10.2026) brought
    /// them here — they are connections, not a macOS permission.
    case calendar
    case autoRouting
    case mcpServer
}

@Observable
@MainActor
final class AppNavigation {
    static let shared = AppNavigation()
    /// The main window's page. Going to one — a link, Open Library, a
    /// toast's «Open», an import — closes a Settings or About sheet over
    /// it, even when the page is the one already showing; otherwise the
    /// page would change unseen under the sheet. Not when Daisy goes there
    /// by itself (`openInLibrary(_:userInitiated: false)`): a sheet the
    /// person is working in stays.
    var section: MainSection = .home {
        didSet { if panel != nil, !navigatingInBackground { panel = nil } }
    }
    @ObservationIgnored private var navigatingInBackground = false
    /// One-shot session selection request. HomeView (and any other
    /// surface that needs to deep-link into a transcript) sets this
    /// together with `section = .library`; LibraryView consumes and
    /// clears it on appear / when it observes the change. nil means
    /// "let the view pick its own default" — usually the first row.
    var pendingLibrarySelection: StoredSession.ID?
    /// One-shot project request (a `daisy://project/…` link): the Library
    /// list consumes it into its project filter and clears it.
    var pendingLibraryFolderSlug: String?
    /// The sheet of the main window — Settings or About — if any
    /// (SettingsPanel.swift). Settings' search goes whenever Settings do,
    /// however they close.
    var panel: MainPanel? {
        didSet {
            if oldValue != nil, panel == nil { PanelKeys.didClose() }
            if panel != .settings {
                if !settingsSearch.isEmpty { settingsSearch = "" }
                settingsSearchFocused = false
            }
        }
    }
    /// The tab of the Settings sheet. Kept here rather than in the sheet,
    /// so a link sets it whether or not the sheet is up, and ⌘, reopens on
    /// the tab it was left on — the macOS convention.
    var settingsTab: SettingsTab = .general
    /// The search over Settings' row titles (SettingsPanel). Here so the
    /// sheet's keys see it: Escape clears it before anything else.
    var settingsSearch = ""
    /// The search field has the cursor.
    @ObservationIgnored var settingsSearchFocused = false
    /// Bumped by every link into Settings, so the panel drops a search
    /// in progress even when the link's page is the one already open.
    private(set) var settingsLinkCount = 0
    /// One-shot row request riding with `settingsTab`: the form of the
    /// row's tab takes it, scrolls to it and lights it
    /// (`settingsScrollTarget`, SettingsRows.swift).
    var pendingSettingsRow: SettingsRow?
    /// The row wearing the highlight wash right now; cleared ~2 s after.
    var highlightedSettingsRow: SettingsRow?
    @ObservationIgnored private var highlightToken = 0
    /// One-shot «My style» tab request (the meeting card's «Manage
    /// templates…»). VoiceView reads + clears it.
    var pendingStyleTab: MyStyleTab?
    /// One-shot Connections deep-link: which segment of Settings →
    /// Connections a link wants. ConnectionsView reads + clears on
    /// appear; the section scrolls to the matching anchor.
    var pendingConnectionsSection: ConnectionSection?
    /// «What's New in Daisy» is on screen (WhatsNew.swift) — set after an
    /// update, or from the Help menu. One sheet at a time: a Settings or
    /// About sheet steps aside for it.
    var showsWhatsNew = false {
        didSet {
            if showsWhatsNew {
                panel = nil
                showsNewYearCard = false
            }
        }
    }
    /// The New Year card is on screen (NewYearCard.swift): once in its
    /// season, or from the Help menu. One sheet at a time, as above.
    var showsNewYearCard = false {
        didSet {
            if showsNewYearCard {
                panel = nil
                showsWhatsNew = false
            }
        }
    }
    private init() {}

    /// Convenience for `Open this session in Library`. Sets both
    /// section and the pending selection so the Library view jumps
    /// straight to the correct row.
    ///
    /// `userInitiated: false` for Daisy going there by itself — the
    /// session it just finished (`showSessionAfterStop`), the session an
    /// import made once it is done: a Settings or About sheet stays open
    /// over the change. Every other caller is a
    /// click, a toast's or bubble's button, a file opened with Daisy, the
    /// end of a dialog the person ran — and closes it.
    func openInLibrary(_ id: StoredSession.ID, userInitiated: Bool = true) {
        pendingLibrarySelection = id
        navigatingInBackground = !userInitiated
        defer { navigatingInBackground = false }
        section = .library
    }

    /// The Library filtered to one project, nothing else narrowing it — a
    /// `daisy://project/…` link.
    func openProjectInLibrary(_ folder: SessionFolder) {
        pendingLibraryFolderSlug = folder.slug
        section = .library
    }

    /// Files handed to the app from outside the Library drop target —
    /// Finder "Open With", a drop on the Dock icon. The Library column
    /// consumes them into the import dialog; while a dialog is up or an
    /// import runs they wait here, and later opens join them.
    var waitingImport = WaitingImportFiles()

    func importFiles(_ urls: [URL]) {
        waitingImport.add(urls)
        section = .library
    }

    /// «File → Import from Link…» (LinkImportPrompt.swift): the Library
    /// opens the link dialog, its field filled with this text ("" for
    /// none). Nothing is fetched until the person presses Download.
    var pendingLinkImport: String?
    /// The Library shows the link dialog or an import dialog; File →
    /// Import from Link… is off meanwhile (LibraryView keeps it current).
    var isImportDialogOpen = false

    func importFromLink(_ text: String = "") {
        pendingLinkImport = text
        section = .library
        showMainWindow()
    }

    /// Opens the main window's scene (`"main"`). Lent by the SwiftUI views
    /// that own an `openWindow` action — the main window, the menu-bar
    /// popover and compact menu, the widget, the app-menu items — because
    /// that action is the only way to bring back a `Window` scene once it
    /// was closed. Tests swap it for a recorder.
    @ObservationIgnored var windowOpener: (@MainActor (String) -> Void)?

    func lendWindowOpener(_ openWindow: OpenWindowAction) {
        windowOpener = { id in
            openWindow(id: id)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// The Settings sheet of the main window, on the tab it was left on.
    /// «Daisy → Settings…» ⌘,, the top bar's gear, the menu
    /// bar and the widget; the main window comes up first if it is closed
    /// or behind another app.
    func openSettings() {
        present(.settings)
    }

    /// One sheet at a time: «What's New» gives way to the one asked for;
    /// any other sheet is waited out (MainPanelSheet).
    private func present(_ sheet: MainPanel) {
        if showsWhatsNew { showsWhatsNew = false }
        if showsNewYearCard { showsNewYearCard = false }
        panel = sheet
        showMainWindow()
    }

    /// The About sheet: «About Daisy» in the app menu and the Daisy
    /// capsule of the top bar.
    func openAbout() {
        present(.about)
    }

    /// Escape, ⌘W or the ×.
    func closePanel() {
        panel = nil
    }

    /// The main window brought up (or back, once closed).
    func showMainWindow() {
        if let windowOpener {
            windowOpener("main")
            return
        }
        // Nothing lent an opener yet (no SwiftUI view has appeared):
        // surface the window if AppKit still has it.
        NSApp.activate(ignoringOtherApps: true)
        Self.mainWindow?.makeKeyAndOrderFront(nil)
    }

    /// Convenience for `Open Settings → <tab>`. FirstRun + onboarding
    /// CTAs use this so the user lands exactly where the action they
    /// just read about is configured, not on the default General tab.
    /// Opens the Settings sheet on that tab, on the main window.
    ///
    /// With `row`, the tab is the row's own (a row knows where it lives)
    /// and the page scrolls to it and lights it for a couple of seconds.
    func openInSettings(_ tab: SettingsTab, row: SettingsRow? = nil) {
        if let section = row?.connectionSection { pendingConnectionsSection = section }
        pendingSettingsRow = row
        settingsLinkCount &+= 1
        settingsTab = row?.tab ?? tab
        openSettings()
    }

    /// A link nobody clicked (a refused start): the Settings sheet comes
    /// up only while Daisy is the active app, so it never lands over what
    /// the person is typing in elsewhere. Callers offer the link on a
    /// button too.
    func openInSettingsIfActive(_ tab: SettingsTab, row: SettingsRow? = nil) {
        guard NSApp.isActive else { return }
        openInSettings(tab, row: row)
    }

    /// The main window if AppKit still has it, found by its scene id —
    /// not any other window that can become main.
    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }
    }

    /// Lights `row` and puts the light out ~2 s later — unless another
    /// highlight took over meanwhile.
    func highlight(_ row: SettingsRow) {
        highlightToken &+= 1
        let token = highlightToken
        highlightedSettingsRow = row
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if highlightToken == token { highlightedSettingsRow = nil }
        }
    }

    /// Convenience for `Open Connections → <card>`. Used by FirstRun
    /// onboarding CTAs ("Connect Notion", "Set up MCP server") and
    /// the Home destination-discovery banner.
    func openInConnections(_ card: ConnectionSection) {
        pendingConnectionsSection = card
        openInSettings(.connections)
    }
}

// MARK: - MainView

struct MainView: View {
    @Bindable var session: RecordingSession
    @Bindable var settings: AppSettings
    @Bindable var nav = AppNavigation.shared
    /// Shared Library selection state, hoisted out of the (now split)
    /// list + detail columns so both can read/write one selection. Owned
    /// here, above the page switch, so the selection, query and filters
    /// survive the user navigating away and back.
    @State private var libraryModel = LibraryModel(scope: .all)
    @State private var showsTapPermission = false
    @Bindable private var tour = OnboardingTourController.shared

    var body: some View {
        // The app-lifecycle modifiers below sit out HERE on the stable
        // body so they survive both a change of section and the one-time
        // onboarding → shell swap: state owned by MainView
        // (`libraryModel`) lives above the branch. (The tour's
        // dictation-key picker re-registers the key through
        // `SettingsWiring`, which outlives every window.)
        Group {
            if !OnboardingTourController.showsTour(hasShownFirstRun: settings.hasShownFirstRun,
                                                   isActive: tour.isActive) {
                shell
            } else {
                // The first-run tour owns the WHOLE window — no top bar:
                // showing navigation that can't be used yet is worse than
                // showing none. A replay from Help / About takes it the
                // same way. `OnboardingTourController.finish()` flips
                // `hasShownFirstRun` (and ends a replay), and this branch
                // swaps to the ordinary shell in place. MainWindowChrome
                // (the shell's floor) stays off here on purpose:
                // the tour has no toolbar, suppresses the window title
                // itself, and allows a narrower window.
                OnboardingTourView(session: session, settings: settings)
                    .navigationTitle("")
                    .frame(minWidth: 560, minHeight: 520)
                    .daisyWindowBackground(Color.daisyBgPrimary)
            }
        }
        // Settings and About, sheets of this window (SettingsPanel.swift),
        // with the window's toasts.
        .modifier(MainPanelSheet(
            settings: settings,
            showsTour: OnboardingTourController.showsTour(hasShownFirstRun: settings.hasShownFirstRun,
                                                          isActive: tour.isActive)))
        .modifier(LendsWindowOpener())
        // Review 24.09: the process tap's permission, asked on Daisy's own
        // sheet — after onboarding, before any call.
        .sheet(isPresented: $showsTapPermission) { TapPermissionSheet() }
        .modifier(WhatsNewPresenter(settings: settings, tapPermissionShowing: showsTapPermission))
        .modifier(NewYearCardPresenter(settings: settings, tapPermissionShowing: showsTapPermission))
        .task(id: settings.hasShownFirstRun) {
            guard settings.hasShownFirstRun else { return }
            // «What's New» opened from the Help menu is already up: one
            // sheet at a time; the question waits for the next launch.
            // Not in the test host: nobody is there to answer, and the
            // sheet would take every click a look test sends the window.
            if ProcessTapPermission.shouldAsk, !TestHost.isActive, !nav.showsWhatsNew, !nav.showsNewYearCard {
                // A Settings link that brought Daisy up goes first.
                guard await SheetQueue.waitForNoPanel(), !nav.showsWhatsNew, !nav.showsNewYearCard else { return }
                showsTapPermission = true
            } else {
                ProcessTapPermission.recheckIfDenied()
            }
        }
        // "Help make Daisy better" (2026-10-18): yesterday's counts go out,
        // hourly retries. The question itself is a row on Home and in
        // onboarding since 21.10 (`ImprovementConsentRow`), not a popup.
        .task(id: settings.hasShownFirstRun) {
            guard settings.hasShownFirstRun else { return }
            try? await Task.sleep(for: .seconds(120))
            while !Task.isCancelled {
                await ImprovementStats.sendDue()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
        // A changed setting is applied by `SettingsWiring`, which lives as
        // long as the app, whichever windows are open. What stays here is
        // the main window's own: the Daisy-key introduction, the Library
        // auto-open and the MCP client refresh.
        .modifier(MainWindowWiring(settings: settings, session: session))
    }

    // MARK: Shell

    /// The bar, and under it the page of the selected section. The bar
    /// lies in the title-bar row, so the shell runs to the window's top
    /// edge; the pages start under the bar.
    private var shell: some View {
        VStack(spacing: 0) {
            MainTopBar(session: session, settings: settings)
            MainPage(section: nav.section, session: session, settings: settings, libraryModel: libraryModel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 2026-09-19 — inherited tint is ink, not amber: it lands on
                // every plain/bordered button in the page, and buttons are
                // black and gray. Controls that genuinely signal live capture
                // (progress bars, the record capsule) tint themselves.
                .tint(Color.daisyTextPrimary)
        }
        .ignoresSafeArea(.container, edges: .top)
        .modifier(MainWindowChrome(minWidth: MainWindowShellFloor.width(for: nav.section)))
    }

    // MARK: Detail
}

/// The page of a section, under the top bar.
struct MainPage: View {
    let section: MainSection
    let session: RecordingSession
    let settings: AppSettings
    let libraryModel: LibraryModel

    var body: some View {
        switch section {
        case .home:
            HomeView(session: session)
        case .library:
            library
        case .dictation:
            DictationView()
        case .voice:
            VoiceView(settings: settings)
        }
    }

    /// Library: [session list] | [session detail]. Each column carries
    /// its own controls — the tag filter above the list, the session's
    /// actions on its title row — now that there is no window toolbar to
    /// put them in.
    private var library: some View {
        HStack(spacing: 0) {
            LibraryListColumn(model: libraryModel, recording: session)
                // Fixed width, not draggable: the list stays put. No line
                // between the list and the detail either, the columns' own
                // padding separates them (Egor, 28.12.2026).
                .frame(width: MainWindowShellFloor.libraryListWidth)
            LibraryDetailColumn(model: libraryModel, recording: session)
                // Sane minimum so the transcript pane isn't over-narrow at
                // the window's floor; flexes to fill the remaining width.
                .frame(minWidth: MainWindowShellFloor.libraryDetailMinWidth, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Main window chrome

/// The shell's window floor. A named, internal constant (not inlined in
/// MainWindowChrome, which is private) because onboarding reads it too:
/// the tour allows a narrower window (560pt) and pre-grows the window to
/// THIS floor before handing over to the shell — one source, so the two
/// can't drift apart and reintroduce the snap on finishing first run.
///
/// 620 since the sidebar went (27.12.2026; it was 860): a full-width page
/// needs no more, and the top bar folds its words away to fit. The
/// Library asks for what its two columns need.
enum MainWindowShellFloor {
    static let width: CGFloat = 620
    static let height: CGFloat = 560

    static let libraryListWidth: CGFloat = 320
    static let libraryDetailMinWidth: CGFloat = 420

    static func width(for section: MainSection) -> CGFloat {
        switch section {
        case .library: libraryListWidth + libraryDetailMinWidth
        case .home, .dictation, .voice: width
        }
    }
}

/// Window-level chrome of the shell.
private struct MainWindowChrome: ViewModifier {
    let minWidth: CGFloat

    func body(content: Content) -> some View {
        content
            // No title text: the bar's Daisy capsule is the name.
            .navigationTitle("")
            // The traffic lights go down onto the bar's centre line. No
            // window toolbar does it for us: even an empty one puts a
            // title container over the bar that takes its clicks
            // (measured in MainTopBarLookTests, 27.12.2026).
            .background(TrafficLightsOnTheBar())
            // No title-bar background: SwiftUI turns it on by itself when
            // a page scrolls under the title bar, and it showed as a grey
            // block behind the traffic lights (Egor, 27.12.2026).
            .daisyWindowToolbarHidden()
            .frame(minWidth: minWidth, minHeight: MainWindowShellFloor.height)
            // Warm ivory window background — matches mydaisy.io and defeats
            // macOS's default cool-gray windowBackgroundColor.
            .daisyWindowBackground(Color.daisyBgPrimary)
    }
}

/// Keeps the window's close, minimise and zoom buttons centred on the
/// top bar while the shell is in the window. The title bar is made as
/// tall as the bar and only as wide as the buttons, which are put on its
/// centre line; the
/// system lays the title bar out again on a resize, a change of key
/// window or of appearance, so the placement is repeated whenever the
/// title bar's frame moves.
private struct TrafficLightsOnTheBar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView as? Probe)?.place() }

    final class Probe: NSView {
        /// Where the system puts the first button beside a window toolbar.
        private static let leading: CGFloat = 19
        private var observers: [NSObjectProtocol] = []
        private var placing = false
        /// The title bar's own painting views and the watch on each.
        private var watched: [(view: NSView, watch: NSKeyValueObservation)] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            let center = NotificationCenter.default
            let again: (Notification) -> Void = { [weak self] _ in
                MainActor.assumeIsolated { self?.place() }
            }
            for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification,
                         NSWindow.didResignKeyNotification, NSWindow.didExitFullScreenNotification,
                         NSWindow.didEnterFullScreenNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main, using: again))
            }
            if let container = container(of: window) {
                container.postsFrameChangedNotifications = true
                observers.append(center.addObserver(forName: NSView.frameDidChangeNotification,
                                                    object: container, queue: .main, using: again))
            }
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        private func container(of window: NSWindow) -> NSView? {
            window.standardWindowButton(.closeButton)?.superview?.superview
        }

        func place() {
            guard !placing, let window, !window.styleMask.contains(.fullScreen),
                  let container = container(of: window), let frameView = container.superview else { return }
            placing = true
            defer { placing = false }
            let height = TopBarMetrics.height
            var frame = container.frame
            frame.size.height = height
            // No wider than the buttons need: the title bar's view takes
            // every click under it, and the bar's own buttons lie in the
            // same strip (measured with a real click in
            // MainTopBarLookTests, 27.12.2026).
            frame.origin.x = 0
            frame.size.width = TopBarMetrics.trafficLightsWidth
            frame.origin.y = frameView.isFlipped ? 0 : frameView.bounds.height - height
            if container.frame != frame { container.frame = frame }
            // The title bar paints nothing of its own: only the buttons
            // show. The system shows its background view again by itself
            // (a page scrolled under the title bar), so each such view is
            // watched and hidden again.
            let titlebar = window.standardWindowButton(.closeButton)?.superview
            for view in container.subviews where view !== titlebar {
                if !view.isHidden { view.isHidden = true }
                if !watched.contains(where: { $0.view === view }) {
                    let watch = view.observe(\.isHidden) { [weak self] view, _ in
                        guard !view.isHidden else { return }
                        DispatchQueue.main.async { self?.place() }
                    }
                    watched.append((view, watch))
                }
            }
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap(window.standardWindowButton)
            guard let first = buttons.first else { return }
            // The system's own spacing, measured rather than assumed.
            let step = buttons.count > 1 ? abs(buttons[1].frame.minX - first.frame.minX) : 0
            for (index, button) in buttons.enumerated() {
                let origin = NSPoint(x: Self.leading + CGFloat(index) * step,
                                     y: ((height - button.frame.height) / 2).rounded())
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }
    }
}

// MARK: - System audio status pill

/// Tiny status row on the running recording's page (LiveRecordingView).
/// Tells the user what's actually being captured right now, in
/// plain language — no "capture", "stream", "permission" jargon
/// that needs decoding mid-meeting.
///
///   • capturing → "Recording both sides" — green dot, sage tint
///   • denied    → "Only your voice — Screen Recording is off"
///                 (clickable: opens System Settings)
///   • failed    → "Only your voice — couldn't reach the other side"
///                 (full error in tooltip on hover)
///
/// `.disabled` and `.pending` render nothing — the user either
/// turned system audio off on purpose, or recording hasn't started.
struct SystemAudioStatusPill: View {
    @Bindable var session: RecordingSession

    var body: some View {
        switch session.systemAudioStatus {
        case .capturing:
            capturingPill
        case .denied:
            deniedPill
        case .failed(let message):
            failedPill(message)
        case .disabled, .pending:
            EmptyView()
        }
    }

    /// Sage-tinted capsule confirming both sides are being captured.
    /// Matches the visual weight of the warning states below so the
    /// status row stays consistent regardless of state — eye lands
    /// on the same shape, only the colour and copy change.
    ///
    /// 2026-05-25 — opacity recipe synced to the unified banner
    /// family (0.20 fill + 0.20 strokeBorder). Pre-sync this used
    /// 0.10 / 0.25 (the "subtle status pill" recipe) but the
    /// warning siblings below were on the same recipe with no
    /// affordance distinction — eye couldn't pick out that the
    /// warning was clickable. Now all three states share the
    /// banner-family 0.20/0.20 chip, vertical pad bumped 6 → 10 to
    /// give the text room when it wraps to two lines.
    private var capturingPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color.daisySuccess)
                .frame(width: 6, height: 6)
            Text("Recording both sides")
                .font(.caption)
                .foregroundStyle(Color.daisyTextPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            Capsule(style: .continuous).fill(Color.daisySuccess.opacity(0.20))
        )
        .overlay(
            Capsule(style: .continuous).strokeBorder(Color.daisySuccess.opacity(0.20), lineWidth: 0.5)
        )
    }

    /// Screen Recording permission denied — recording continues with
    /// mic only. The WHOLE pill is the tap target (opens System
    /// Settings → Privacy → Screen Recording); there is no separate
    /// "Fix" button. At the sidebar's ~200pt width the label plus a
    /// trailing CTA clipped to "Screen Recording is…", so the copy is
    /// now compact and the affordance is the pill itself (Egor,
    /// 2026-06-04). Cinnamon daisyAccent 0.20/0.20 chip; the warning
    /// reads from the glyph + the "click to fix" hint, full detail in
    /// the hover tooltip.
    private var deniedPill: some View {
        Button {
            ScreenRecordingPermission.openSystemSettings()
        } label: {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.daisyAccent)
                Text("Only your voice — click to fix")
                    .font(.caption)
                    .foregroundStyle(Color.daisyTextPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous).fill(Color.daisyAccent.opacity(0.20))
            )
            .overlay(
                Capsule(style: .continuous).strokeBorder(Color.daisyAccent.opacity(0.20), lineWidth: 0.5)
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Daisy needs Screen Recording permission to capture the other side of meetings. Click to open System Settings.")
    }

    /// System audio capture started but errored out mid-stream
    /// (display gone, ScreenCaptureKit threw, etc). The recording
    /// keeps going with mic only — full error in the help tooltip
    /// for the curious; the user-facing label stays simple.
    ///
    /// 2026-05-25 — same banner-family treatment as `deniedPill`.
    /// 2-line allowance + cinnamon 0.20/0.20 chip. No trailing CTA
    /// since there's nothing to click — the error is informational
    /// (the recording continues with mic only anyway).
    private func failedPill(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(Color.daisyAccent)
            Text("Only your voice — couldn't reach the other side")
                .font(.caption)
                .foregroundStyle(Color.daisyTextPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            Capsule(style: .continuous).fill(Color.daisyAccent.opacity(0.20))
        )
        .overlay(
            Capsule(style: .continuous).strokeBorder(Color.daisyAccent.opacity(0.20), lineWidth: 0.5)
        )
        .help(message)
    }
}

// MARK: - Model download pill

/// The single most relevant speech-model load in flight, unified across
/// the three ASR engines (whose `LoadState` enums are distinct types).
/// `ModelLoadRing` (the main window top bar), `ModelDownloadPill` and the popover's progress
/// bar in `ContentView` both resolve through this, so the two surfaces
/// always describe the same download.
///
/// Priority when several engines load at once: Whisper > Parakeet >
/// Nemotron. Whisper is the engine every recording blocks on
/// (`RecordingSession.start()` awaits it); the other two are optional
/// dictation extras, so they only count while their settings toggles
/// are on — a disabled engine sits in `.notLoaded` forever and would
/// otherwise be permanent noise. One activity, never a stack.
enum ModelLoadActivity: Equatable {
    /// Engine reports `.downloading` but no bytes have moved yet —
    /// resolving the HF repo / checking the on-disk cache. Showing
    /// "Downloading… 0%" here is misleading (a cached model never
    /// downloads anything); surfaces render this as "Checking
    /// models…" with an indeterminate bar.
    case checking
    case downloading(progress: Double, totalMB: Int?)
    /// CoreML does not publish unit progress. Whisper supplies a
    /// determinate estimate; optional engines without one pass nil.
    case loading(estimatedProgress: Double?)

    /// True while real bytes are moving — the only phase with a
    /// meaningful fraction. `totalMB` (when known) lets the label show
    /// "X / Y MB" instead of a bare percentage.
    private static func classify(_ progress: Double, totalMB: Int?) -> ModelLoadActivity {
        progress > 0.001 ? .downloading(progress: progress, totalMB: totalMB) : .checking
    }

    /// Highest-priority in-flight load, or `nil` when every relevant
    /// engine is `.notLoaded` / `.ready` / `.failed`. Failures stay
    /// out on purpose — they already surface via the Settings badge
    /// and the session status label, and a permanent red pill in the
    /// sidebar would shout forever with no action attached.
    ///
    /// Reading the engines' `@Observable` state inside a view body is
    /// what makes SwiftUI re-render as the download progresses — no
    /// timers, no polling.
    static func current(settings: AppSettings) -> ModelLoadActivity? {
        switch WhisperEngine.shared.state {
        case .downloading(let progress): return classify(progress, totalMB: WhisperEngine.shared.activeModelSizeMB)
        case .loading:
            // Nobody waits on this load any more — a recording starts
            // without it (`RecordingSession.recordsWhileWhisperLoads`) —
            // so a warm one (seconds) shows nothing at all, and a long one
            // gets an honest line with no percentage: Core ML publishes no
            // progress, and the old estimate sat at «about 98%» for
            // minutes (user report 08.12).
            if WhisperEngine.shared.isSlowLoad { return .loading(estimatedProgress: nil) }
        case .notLoaded, .ready, .failed: break
        }
        if settings.dictationUseParakeet {
            switch ParakeetEngine.shared.state {
            case .downloading(let progress): return classify(progress, totalMB: nil)
            case .loading: return .loading(estimatedProgress: nil)
            case .notLoaded, .ready, .failed: break
            }
        }
        if settings.dictationUseNemotronLive {
            switch NemotronLiveEngine.shared.state {
            case .downloading(let progress): return classify(progress, totalMB: nil)
            case .loading: return .loading(estimatedProgress: nil)
            case .notLoaded, .ready, .failed: break
            }
        }
        return nil
    }
}

extension ModelLoadActivity {
    /// The fraction to draw, nil when there is none to trust (checking
    /// the cache, Core ML warming up with no estimate).
    var fraction: Double? {
        switch self {
        case .checking: nil
        case .downloading(let progress, _): min(max(progress, 0), 1)
        case .loading(let estimatedProgress): estimatedProgress.map { min(max($0, 0), 1) }
        }
    }

    /// What is going on, in words — the pill's line, and the tooltip and
    /// VoiceOver label of the top bar's ring.
    var label: String {
        switch self {
        case .checking:
            return String(localized: "Checking models…")
        case .downloading(let progress, let totalMB):
            // "Downloading model… 412 / 626 MB" when the model size is
            // known, else a bare percentage. Bytes give the "it's actually
            // moving" signal a lone percentage can't.
            if let totalMB {
                let done = Int((Double(totalMB) * min(max(progress, 0), 1)).rounded())
                let mb = "\(done) / \(totalMB) MB"
                return String(localized: "modelload.downloading.mb",
                              defaultValue: "Downloading model… \(mb)")
            }
            return String(localized: "Downloading model… \(Int(progress * 100))%")
        case .loading(let estimatedProgress):
            // CoreML does not expose exact specialization progress, so the
            // percentage is marked approximate and reaches 100 only on
            // success.
            if let estimatedProgress {
                let percent = Int((min(max(estimatedProgress, 0), 1) * 100).rounded())
                return String(localized: "Preparing model… about \(percent)%")
            }
            return String(localized: "modelload.preparing.recordable",
                          defaultValue: "Preparing speech recognition — you can already record")
        }
    }
}

/// Progress row for the one-time speech-model download — on the running
/// recording's page; the main window's top bar shows the same load as a
/// ring (`ModelLoadRing`).
/// The one-time speech-model download
/// (Whisper is ~626 MB on a fresh install; Parakeet / Nemotron when
/// those dictation engines are enabled). Until 1.0.7.19 the only
/// surfaces were the widget tooltip and the Settings → Transcription
/// badge — on a fresh install the main window gave no hint that a
/// large download was running (user feedback). Same banner-family
/// chip as `SystemAudioStatusPill` above (0.20 fill + 0.20
/// strokeBorder) with a thin linear bar inside.
///
///   • `.checking`    → "Checking models…" + indeterminate bar
///   • `.downloading` → "Downloading model… 67%" + determinate bar
///   • `.loading`     → approximate percentage + determinate bar when
///                      the engine can provide an estimate
///   • ready / failed / not loaded → renders nothing (steady state;
///     failures keep their existing Settings-badge + status-label paths)
struct ModelDownloadPill: View {
    /// Plain `let` is enough — Observation tracks the `settings.*`
    /// and `*Engine.shared.state` reads inside `body` (made via
    /// `ModelLoadActivity.current`) without `@Bindable`.
    let settings: AppSettings

    var body: some View {
        switch ModelLoadActivity.current(settings: settings) {
        case .checking?:
            // Eyes, not a download arrow — nothing is downloading yet,
            // Daisy is just looking around (cache check / repo resolve).
            pill(label: ModelLoadActivity.checking.label, icon: "eyes", progress: nil)
        case let activity?:
            pill(label: activity.label, icon: "arrow.down.circle", progress: activity.fraction)
        case nil:
            EmptyView()
        }
    }

    /// Banner-family chip — cinnamon accent (informational, not a
    /// warning, so no exclamation glyph), icon + caption on top, thin
    /// bar underneath. `progress == nil` renders the indeterminate
    /// linear bar for the brief CoreML-init phase, where no meaningful
    /// fraction exists.
    private func pill(label: String, icon: String, progress: Double?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(Color.daisyAccent)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(Color.daisyTextPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            // `progress == nil` MUST use ProgressView() (no value) for the
            // ANIMATED indeterminate bar. `ProgressView(value: nil, total:)`
            // renders a STATIC empty track on macOS — the reason the load
            // phase read as frozen/stuck (Egor 2026-07-23).
            Group {
                if let progress {
                    ProgressView(value: progress, total: 1.0)
                } else {
                    ProgressView()
                }
            }
            .progressViewStyle(.linear)
            .controlSize(.small)
            .tint(Color.daisyAccent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        // Rounded rectangle, NOT the banner capsule — with two stacked
        // lines + a progress bar inside, a capsule's fully-round ends
        // swallow the corners (user feedback on first build).
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.daisyAccent.opacity(0.20))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.daisyAccent.opacity(0.20), lineWidth: 0.5)
        )
        .help("One-time setup: Daisy transcribes on-device, so the model has to download first. Recording starts as soon as it's ready.")
    }
}


// MARK: - Main-window wiring

/// What the main window does on its own as the session and settings move.
/// The settings' service re-wiring (hotkeys, auto-start, calendar, MCP…)
/// was here until 31.10.2026 and is `SettingsWiring` now.
private struct MainWindowWiring: ViewModifier {
    let settings: AppSettings
    let session: RecordingSession

    func body(content: Content) -> some View {
        content
            .task { DaisyKeyController.introduceIfNeeded(settings: settings) }
            // A client installed since the server came up gets its entry
            // brought up to date when the window shows again.
            .onAppear {
                if case .running(let port) = MCPServer.shared.state {
                    Task { await ServiceWiring.refreshMCPClients(port: port) }
                }
            }
            // Granola-style auto-open: jump to History on the freshly
            // finished session when the user opted in.
            .onChange(of: session.status) { _, new in
                if case .finished = new,
                   settings.showSessionAfterStop,
                   let id = session.sessionDirectory?.lastPathComponent {
                    // Daisy's own move: a sheet the person is in stays.
                    AppNavigation.shared.openInLibrary(id, userInitiated: false)
                }
            }
    }
}
