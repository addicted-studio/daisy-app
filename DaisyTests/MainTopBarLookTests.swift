// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  MainTopBarLookTests.swift
//  DaisyTests
//
//  A way to look at the main window with its top bar in every state —
//  a recording, a pause, an update, a model coming down, a narrow window
//  — without a call or a release: drawn into PNG files. Does nothing in a
//  normal run — only with a folder to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -testLanguage ru -testRegion RU -only-testing:DaisyTests/MainTopBarLookTests
//
//  The drawn windows are put together here (the bar over the section's
//  real page), so the traffic lights on them are painted stand-ins. The
//  last test photographs the app's own window, lights and all, when the
//  test host has one open.
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

@Suite("Main top bar look", .serialized)
@MainActor
struct MainTopBarLookTests {
    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private var language: String { Locale.current.language.languageCode?.identifier ?? "en" }

    private func save(_ rep: NSBitmapImageRep, name: String, scheme: ColorScheme) throws {
        guard let directory = outputDirectory else { return }
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("top-menu-\(name)-\(language)-\(scheme == .dark ? "dark" : "light").png"))
    }

    private func write(_ view: some View, size: CGSize, name: String, scheme: ColorScheme, settle: TimeInterval = 1.2) throws {
        guard outputDirectory != nil else { return }
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, scheme))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try save(rep, name: name, scheme: scheme)
    }

    /// The window as MainView builds it: the bar, the page under it.
    private func shell(_ state: MainTopBarState, session: RecordingSession, library: LibraryModel) -> some View {
        VStack(spacing: 0) {
            MainTopBarContent(state: state, actions: MainTopBarActions())
            MainPage(section: state.section, session: session, settings: session.settings, libraryModel: library)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tint(Color.daisyTextPrimary)
        }
        .background(Color.daisyBgPrimary)
        .overlay(alignment: .topLeading) {
            // Stand-ins for the traffic lights, where the window has them.
            HStack(spacing: 8) {
                ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                         Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) { color in
                    Circle().fill(color).frame(width: 12, height: 12)
                }
            }
            .padding(.leading, 20)
            .frame(height: TopBarMetrics.height)
        }
    }

    @Test func drawTheWindow() async throws {
        guard outputDirectory != nil else { return }
        let session = try #require(RecordingSession.current)
        let store = SessionStore.shared
        await store.refresh()
        // The Library needs a session to open: the tour's demo meeting,
        // taken away again unless it was already there.
        let hadDemo = store.sessions.contains { $0.isDemo }
        let demoID = await DemoSession.install(locale: language)
        await store.refresh()
        defer {
            if !hadDemo, let demo = store.sessions.first(where: { $0.id == demoID && $0.isDemo }) {
                try? FileManager.default.removeItem(at: demo.directoryURL)
            }
        }
        let library = LibraryModel(scope: .all)
        library.selectedIDs = [demoID]

        let wide = CGSize(width: 1_080, height: 700)
        let narrow = CGSize(width: MainWindowShellFloor.width, height: 620)
        let hotkey = "⌥⌘R"
        var home = MainTopBarState(section: .home, hotkeyLabel: hotkey)
        var inLibrary = home
        inLibrary.section = .library
        var recording = home
        recording.status = .recording
        recording.elapsed = 724
        var paused = recording
        paused.status = .paused
        var updating = home
        updating.update = .available(version: "1.0.9")
        updating.modelLoad = .downloading(progress: 0.42, totalMB: 626)
        var downloadingUpdate = home
        downloadingUpdate.update = .downloading(version: "1.0.9")
        downloadingUpdate.modelLoad = .checking
        home.modelLoad = nil

        for scheme in [ColorScheme.light, .dark] {
            try write(shell(home, session: session, library: library), size: wide, name: "1-home", scheme: scheme, settle: 2.5)
            try write(shell(inLibrary, session: session, library: library), size: wide, name: "2-library", scheme: scheme, settle: 2.5)
            try write(shell(recording, session: session, library: library), size: wide, name: "3-recording", scheme: scheme)
            try write(shell(paused, session: session, library: library), size: wide, name: "4-paused", scheme: scheme)
            try write(shell(updating, session: session, library: library), size: wide, name: "5-update-and-model", scheme: scheme)
            try write(shell(downloadingUpdate, session: session, library: library), size: wide, name: "6-update-downloading", scheme: scheme)
            try write(shell(home, session: session, library: library), size: narrow, name: "7-narrow", scheme: scheme)
            try write(shell(recording, session: session, library: library), size: narrow, name: "8-narrow-recording", scheme: scheme)
            try write(shell(updating, session: session, library: library), size: narrow, name: "9-narrow-update", scheme: scheme)
            var libraryAtFloor = inLibrary
            libraryAtFloor.status = .recording
            libraryAtFloor.elapsed = 3_725
            try write(shell(libraryAtFloor, session: session, library: library),
                      size: CGSize(width: MainWindowShellFloor.width(for: .library), height: 620),
                      name: "10-library-floor-recording", scheme: scheme, settle: 2)
        }
    }

    /// The app's own main window, as the test host shows it: the bar in
    /// the title-bar row, the traffic lights on its centre line.
    @Test func photographTheRealWindow() async throws {
        guard outputDirectory != nil else { return }
        let nav = AppNavigation.shared
        guard let window = AppNavigation.mainWindow, window.isVisible,
              let frameView = window.contentView?.superview else {
            try? "no main window in the test host".write(
                to: outputDirectory!.appendingPathComponent("top-menu-real-window.txt"), atomically: true, encoding: .utf8)
            return
        }
        let before = (frame: window.frame, section: nav.section, appearance: window.appearance)
        defer {
            window.appearance = before.appearance
            window.setFrame(before.frame, display: true)
            nav.section = before.section
        }
        var notes: [String] = []
        func shoot(_ name: String, scheme: ColorScheme) async throws {
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await Task.sleep(for: .seconds(1.5))
            // The content alone: the title bar's own views (glass) do not
            // draw into a bitmap, they wash the picture grey. The traffic
            // lights are therefore not in these pictures; where they sit
            // is measured below.
            let content = try #require(window.contentView)
            content.layoutSubtreeIfNeeded()
            let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: rep)
            try save(rep, name: "real-\(name)", scheme: scheme)
        }
        func resize(_ size: CGSize) {
            var frame = window.frame
            frame.origin.y += frame.height - size.height
            frame.size = size
            window.setFrame(frame, display: true)
        }
        for scheme in [ColorScheme.light, .dark] {
            nav.section = .home
            resize(CGSize(width: 1_080, height: 700))
            try await shoot("home", scheme: scheme)
            nav.section = .library
            try await shoot("library", scheme: scheme)
            nav.section = .dictation
            try await shoot("dictation", scheme: scheme)
            nav.section = .voice
            try await shoot("my-style", scheme: scheme)
            nav.section = .home
            resize(CGSize(width: 400, height: 500))
            try await shoot("narrow", scheme: scheme)
            notes.append("narrowest window (\(scheme)): \(Int(window.frame.width))×\(Int(window.frame.height))")
        }
        // Where the system put the traffic lights, against the bar.
        if let close = window.standardWindowButton(.closeButton), let zoom = window.standardWindowButton(.zoomButton) {
            let closeFrame = close.convert(close.bounds, to: nil)
            let zoomFrame = zoom.convert(zoom.bounds, to: nil)
            let fromTop = window.frame.height - closeFrame.midY
            notes.append("traffic lights: centre \(fromTop) pt from the top, right edge at \(zoomFrame.maxX) pt")
            notes.append("bar: \(TopBarMetrics.height) pt high, content starts at \(TopBarMetrics.trafficLightsWidth) pt")
            notes.append("toolbar: \(window.toolbar.map { "\($0.identifier), \($0.items.count) item(s), style \(window.toolbarStyle.rawValue)" } ?? "none")")
            #expect(window.toolbar == nil)
            #expect(abs(fromTop - TopBarMetrics.height / 2) <= 3)
            #expect(zoomFrame.maxX + 8 <= TopBarMetrics.trafficLightsWidth)
        }
        // A click in the bar reaches the bar, not the title bar over it:
        // a real mouse down and up, posted to the app and routed by
        // AppKit, on a section of the menu. (`hitTest` on the window's
        // frame is no proof either way: it names the title bar's view
        // even where AppKit hands the click on to the content.)
        window.appearance = before.appearance
        nav.section = .home
        resize(CGSize(width: 1_080, height: 700))
        try await Task.sleep(for: .seconds(1))
        func click(_ point: NSPoint) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .seconds(1))
        }
        // The test host starts in the background, where a click only asks
        // for the window to come forward. `open` on the running app brings
        // it forward the way the Dock would.
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [Bundle.main.bundlePath]
        try? open.run()
        open.waitUntilExit()
        try await Task.sleep(for: .seconds(2))
        NSApp.activate(ignoringOtherApps: true)
        // A sheet on the window (What's New, a permission question) takes
        // every click meant for it: in the test host it is put away.
        if let sheet = window.attachedSheet {
            notes.append("a sheet was up: \(type(of: sheet)), \(Int(sheet.frame.width))×\(Int(sheet.frame.height))")
            window.endSheet(sheet)
            try await Task.sleep(for: .seconds(1))
        }
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(1))
        notes.append("key window: \(NSApp.keyWindow.map { "\(type(of: $0)) «\($0.title)»" } ?? "none"); windows: \(NSApp.windows.filter(\.isVisible).map { "\(type(of: $0)) \(Int($0.frame.width))×\(Int($0.frame.height))" }.joined(separator: ", ")); main can become key: \(window.canBecomeKey)")
        notes.append("window is key: \(window.isKeyWindow), app is active: \(NSApp.isActive)")
        // The control: the same kind of click on a button of the page
        // («Open Library» on Home), to know that such clicks work at all.
        try await click(NSPoint(x: 558, y: window.frame.height - 484))
        notes.append("control click on the page's «Open Library»: section is \(nav.section)")
        let controlWorked = nav.section == .library
        nav.section = .home
        try await Task.sleep(for: .seconds(1))
        let inMenu = NSPoint(x: 457, y: window.frame.height - TopBarMetrics.height / 2)
        try await click(inMenu)
        let hit = frameView.hitTest(frameView.convert(inMenu, from: nil))
        notes.append("click on the menu at x 457: section went from home to \(nav.section); hitTest names \(hit.map { String(describing: type(of: $0)) } ?? "nothing")")
        let barWorked = nav.section != .home
        if let container = window.standardWindowButton(.closeButton)?.superview?.superview {
            notes.append("title bar's frame: \(container.frame)")
            func tree(_ view: NSView, _ depth: Int) {
                notes.append(String(repeating: "  ", count: depth + 1)
                    + "\(type(of: view)) \(view.frame) hidden \(view.isHidden) alpha \(view.alphaValue)")
                if depth < 1 { view.subviews.forEach { tree($0, depth + 1) } }
            }
            tree(container, 0)
            notes.append("titlebarAppearsTransparent: \(window.titlebarAppearsTransparent)")
            // Nothing but the buttons' own view may paint in the title bar.
            let titlebar = window.standardWindowButton(.closeButton)?.superview
            #expect(container.subviews.allSatisfy { $0 === titlebar || $0.isHidden || $0.alphaValue == 0 })
        }
        // A click on the green button's place still belongs to the title bar.
        let onLights = frameView.hitTest(frameView.convert(NSPoint(x: 72, y: window.frame.height - 26), from: nil))
        notes.append("hitTest on the zoom button names \(onLights.map { String(describing: type(of: $0)) } ?? "nothing")")
        notes.append("window moved meanwhile: \(window.frame.minX != before.frame.minX)")
        try notes.joined(separator: "\n").write(
            to: outputDirectory!.appendingPathComponent("top-menu-real-window.txt"), atomically: true, encoding: .utf8)
        // Without a working control the click proves nothing either way.
        #expect(controlWorked)
        #expect(barWorked)
        #expect(nav.section != .home)
        try notes.joined(separator: "\n").write(
            to: outputDirectory!.appendingPathComponent("top-menu-real-window.txt"), atomically: true, encoding: .utf8)
    }
}
