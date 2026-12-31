// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WhatsNewPages.swift
//  Daisy
//
//  «What's New in Daisy» as a few pages in one window (Egor 27.12: «надо
//  рассказать про переезд меню, про переезд этого мини-окна, про нашу
//  модель Bloom, про работу через облако и диктовку»). Each page is a
//  heading, a line or two and a wordless scene that moves.
//
//  A page is shown only to someone it is true for:
//    - the menu: only in a build that has the top bar (`WhatsNew.hasTopMenu`);
//    - the transcript: everyone (WhatsNewRecording.swift);
//    - Bloom: Macs where it runs (Apple silicon);
//    - the cloud: a subscriber the server offers it to, with dictation in
//      the words only when dictation is offered too; and someone without
//      the subscription, as what the subscription has.
//

import DaisyCore
import SwiftUI

extension WhatsNew {
    /// The main window has the top bar in place of the sidebar (branch
    /// claude/top-menu). False takes the page about it out and draws the
    /// transcript's scene with the sidebar: the one switch to flip if a
    /// release goes out without the top bar.
    nonisolated static let hasTopMenu = true

    /// Library is Recordings and the dictionary is in My style (the branch
    /// that moves them). False leaves the edition before: the one switch
    /// to flip, with `edition` put back, if a release goes out without it.
    nonisolated static let hasMovedSections = true
}

nonisolated enum WhatsNewPage: String, Equatable, CaseIterable {
    /// This edition: the Light dictation model, offered (WhatsNewLight.swift).
    case light
    /// The edition before: what moved where (WhatsNewSections.swift).
    case records, dictionary
    /// The edition before.
    case menu, transcript, bloom, cloud
}

/// Who is looking: what decides the pages and their words.
nonisolated struct WhatsNewAudience: Equatable {
    /// Light is offered to this person (`LightModelOffer.offers`), in
    /// `lightLanguage` (two letters), as a download of `lightMegabytes`.
    var light = false
    var lightLanguage = "ru"
    var lightMegabytes = 35
    /// The sections moved in this build.
    var sections = true
    /// They never saw the sections' edition: its pages follow Light's.
    var missedSections = false
    /// They never saw the recording's edition either: its pages follow.
    var missedLast = false
    var topMenu = true
    var lowMemory = false
    var bloom = true
    var subscribed = true
    var cloudMeetings = true
    var cloudDictation = true

    var pages: [WhatsNewPage] {
        var pages: [WhatsNewPage] = []
        if light { pages.append(.light) }
        // The moves: to someone who missed them, and when Light isn't
        // offered (the window opened from Help is never empty).
        if sections, missedSections || missedLast || !light { pages += [.records, .dictionary] }
        guard !sections || missedLast else { return pages }
        // The moves' scenes show the top bar themselves.
        if topMenu && !sections { pages.append(.menu) }
        pages.append(.transcript)
        if bloom { pages.append(.bloom) }
        if !subscribed || cloudMeetings || cloudDictation { pages.append(.cloud) }
        return pages
    }

    /// There is something this person hasn't seen: the window opens by
    /// itself after the update.
    var hasNews: Bool { light || (sections && (missedSections || missedLast)) || !sections }

    /// Dictation is named beside meetings: to a subscriber only when the
    /// server offers it to them; to anyone else as part of the subscription.
    var cloudNamesDictation: Bool { !subscribed || cloudDictation }

    @MainActor static var current: WhatsNewAudience {
        let store = DaisyAccountStore.shared
        let offer = LightModelOffer.current
        return WhatsNewAudience(
            light: offer != nil,
            lightLanguage: offer?.language ?? "ru",
            lightMegabytes: offer?.megabytes ?? 35,
            sections: WhatsNew.hasMovedSections,
            missedSections: WhatsNew.missedSectionsAtLaunch,
            missedLast: WhatsNew.missedPreviousAtLaunch,
            topMenu: WhatsNew.hasTopMenu,
            lowMemory: LowMemoryMac.isActive,
            bloom: DaisyLLMClient.runsOnThisMac,
            subscribed: store.isSignedIn && store.subscription?.active == true,
            cloudMeetings: CloudTranscription.shared.isAvailable,
            cloudDictation: CloudDictation.shared.isAvailable)
    }
}

// MARK: - The words

/// The pages' lines, keyed, both languages in Localizable.xcstrings as
/// manual entries. The transcript's own are `WhatsNewRecordingCopy`.
nonisolated enum WhatsNewPagesCopy {
    enum Key: String, CaseIterable {
        /// With the megabytes of the download.
        case lightTitle = "whatsNew.light.title"
        /// Russian: measured on a real voice, level with the other models.
        case lightLineRussian = "whatsNew.light.line.russian"
        /// The other languages it is offered for: no claim about accuracy.
        case lightLine = "whatsNew.light.line"
        /// The scene's own words: the three models' names and a size.
        case lightNameStandard = "whatsNew.light.name.standard"
        case lightNameFaster = "whatsNew.light.name.faster"
        case lightNameLight = "whatsNew.light.name.light"
        case lightSize = "whatsNew.light.size"
        case lightScene = "whatsNew.light.scene"
        case lightTry = "whatsNew.light.try"
        case lightSkip = "whatsNew.light.skip"
        case recordsTitle = "whatsNew.records.title"
        case recordsLine = "whatsNew.records.line"
        case recordsScene = "whatsNew.records.scene"
        case dictionaryTitle = "whatsNew.dictionary.title"
        case dictionaryLine = "whatsNew.dictionary.line"
        case dictionaryScene = "whatsNew.dictionary.scene"
        /// The sections' and tabs' names as the scenes write them: one
        /// place to change when a name does.
        case nameHome = "whatsNew.name.home"
        case nameLibrary = "whatsNew.name.library"
        case nameRecordings = "whatsNew.name.recordings"
        case nameDictations = "whatsNew.name.dictations"
        case nameMyStyle = "whatsNew.name.myStyle"
        case nameDictionary = "whatsNew.name.dictionary"
        case nameRecent = "whatsNew.name.recent"
        case nameVoice = "whatsNew.name.voice"
        case menuTitle = "whatsNew.menu.title"
        case menuLine = "whatsNew.menu.line"
        case menuScene = "whatsNew.menu.scene"
        case bloomTitle = "whatsNew.bloom.title"
        case bloomLine = "whatsNew.bloom.line"
        case bloomScene = "whatsNew.bloom.scene"
        case cloudTitle = "whatsNew.cloud.title"
        case cloudLine = "whatsNew.cloud.line"
        /// Meetings alone: dictation isn't offered to this subscriber.
        case cloudMeetingsTitle = "whatsNew.cloud.meetings.title"
        case cloudMeetingsLine = "whatsNew.cloud.meetings.line"
        /// Without the subscription.
        case cloudSubscriptionLine = "whatsNew.cloud.subscription.line"
        case cloudScene = "whatsNew.cloud.scene"
        case openSettings = "whatsNew.cloud.openSettings"
        case subscription = "whatsNew.cloud.subscription"
        case next = "whatsNew.next"
        case done = "whatsNew.done"
        case back = "whatsNew.back"
    }

    static func text(_ key: Key) -> String {
        String(localized: String.LocalizationValue(stringLiteral: key.rawValue))
    }

    static func title(_ page: WhatsNewPage, for audience: WhatsNewAudience) -> String {
        switch page {
        case .light: String(format: text(.lightTitle), audience.lightMegabytes)
        case .records: text(.recordsTitle)
        case .dictionary: text(.dictionaryTitle)
        case .menu: text(.menuTitle)
        case .transcript: WhatsNewRecordingCopy.text(WhatsNewRecordingCopy.title(lowMemory: audience.lowMemory))
        case .bloom: text(.bloomTitle)
        case .cloud: text(audience.cloudNamesDictation ? .cloudTitle : .cloudMeetingsTitle)
        }
    }

    static func line(_ page: WhatsNewPage, for audience: WhatsNewAudience) -> String {
        switch page {
        case .light: lightLine(for: audience)
        case .records: text(.recordsLine)
        case .dictionary: text(.dictionaryLine)
        case .menu: text(.menuLine)
        case .transcript: WhatsNewRecordingCopy.text(WhatsNewRecordingCopy.line(lowMemory: audience.lowMemory))
        case .bloom: text(.bloomLine)
        case .cloud: text(cloudLine(for: audience))
        }
    }

    /// Light's line says only what is good and measured (Egor 31.12: «надо
    /// сделать хорошее, сказать, не надо про плохое говорить»): it downloads
    /// in seconds and runs on this Mac; for Russian, that it writes as well
    /// as the model in use; for the others, the language it will write.
    static func lightLine(for audience: WhatsNewAudience) -> String {
        if audience.lightLanguage == "ru" { return text(.lightLineRussian) }
        let name = Locale.current.localizedString(forLanguageCode: audience.lightLanguage) ?? audience.lightLanguage
        return String(format: text(.lightLine), name)
    }

    static func cloudLine(for audience: WhatsNewAudience) -> Key {
        if !audience.subscribed { return .cloudSubscriptionLine }
        return audience.cloudDictation ? .cloudLine : .cloudMeetingsLine
    }

    static func scene(_ page: WhatsNewPage) -> String {
        switch page {
        case .light: text(.lightScene)
        case .records: text(.recordsScene)
        case .dictionary: text(.dictionaryScene)
        case .menu: text(.menuScene)
        case .transcript: WhatsNewRecordingCopy.text(.scene)
        case .bloom: text(.bloomScene)
        case .cloud: text(.cloudScene)
        }
    }
}

// MARK: - What the scenes share

extension View {
    /// The scene's panel, the same on every page.
    func whatsNewScenePanel() -> some View {
        frame(width: WhatsNewRecordingScene.size.width, height: WhatsNewRecordingScene.size.height)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.daisyBgElevated))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.daisyDivider, lineWidth: 0.5))
    }

    /// A small window or card standing on the panel.
    func whatsNewCard(radius: CGFloat = 10) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.daisyBgPrimary))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.daisyDivider, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
    }
}

func whatsNewBar(width: CGFloat, opacity: Double, height: CGFloat = 6) -> some View {
    Capsule().fill(Color.daisyTextPrimary.opacity(opacity)).frame(width: width, height: height)
}

// MARK: - The menu

/// The main window with the top bar: the selection walks along the
/// sections, and the page under the bar changes with it.
struct WhatsNewMenuScene: View {
    /// False: it stands still (the tests' pictures, Reduce Motion).
    let plays: Bool
    @State private var section = 0
    @State private var dotDimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool { plays && !reduceMotion }
    private static let sections: [CGFloat] = [52, 44, 48, 40]
    /// The page's lines, per section.
    private static let pages: [[CGFloat]] = [[270, 250, 262, 180], [240, 268, 200, 232], [262, 214, 256, 150], [228, 260, 236, 204]]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(0..<4, id: \.self) { row in
                        VStack(alignment: .leading, spacing: 7) {
                            whatsNewBar(width: [96, 84, 100, 76][row], opacity: 0.22)
                            whatsNewBar(width: [60, 70, 52, 64][row], opacity: 0.12)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                .padding(.top, 14)
                .frame(width: 150, alignment: .leading)
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    whatsNewBar(width: 150, opacity: 0.5, height: 8)
                        .padding(.bottom, 3)
                    ForEach(0..<4, id: \.self) { line in
                        whatsNewBar(width: Self.pages[section][line], opacity: 0.2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 18)
                .padding(.top, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 480, height: 196)
        .whatsNewCard()
        .whatsNewScenePanel()
        .task(id: moves) {
            guard moves else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dotDimmed = true }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.spring(duration: 0.45, bounce: 0.2)) { section = (section + 1) % Self.sections.count }
            }
        }
    }

    private var topBar: some View {
        ZStack {
            HStack(spacing: 3) {
                ForEach(Self.sections.indices, id: \.self) { index in
                    Capsule()
                        .fill(Color.daisyTextPrimary.opacity(index == section ? 0.85 : 0.1))
                        .frame(width: Self.sections[index], height: 14)
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.daisyBgElevated))
            .overlay(Capsule().strokeBorder(Color.daisyDivider, lineWidth: 0.5))
            HStack(spacing: 8) {
                Capsule().fill(Color.daisyTextPrimary.opacity(0.85)).frame(width: 46, height: 16)
                Spacer(minLength: 0)
                Circle().fill(Color.daisyTextPrimary.opacity(0.18)).frame(width: 16, height: 16)
                HStack(spacing: 5) {
                    Circle().fill(Color.daisyRecording).frame(width: 6, height: 6)
                        .opacity(moves && dotDimmed ? 0.35 : 1)
                    Capsule().fill(Color.daisyBgPrimary).frame(width: 30, height: 5)
                }
                .padding(.horizontal, 9)
                .frame(height: 20)
                .background(Capsule().fill(Color.daisyTextPrimary.opacity(0.85)))
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 38)
    }
}

// MARK: - Bloom

/// A dictated sentence twice: as it was heard, with one word in doubt,
/// and with that word put right.
struct WhatsNewBloomScene: View {
    let plays: Bool
    @State private var fixed = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool { plays && !reduceMotion }

    var body: some View {
        HStack(spacing: 26) {
            sentence(fixed: false)
            Image(systemName: "arrow.right")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.daisyTextSecondary)
                .offset(x: moves && !fixed ? -4 : 0)
            sentence(fixed: fixed)
        }
        .whatsNewScenePanel()
        .task(id: moves) {
            guard moves else { return }
            while !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.3)) { fixed = false }
                try? await Task.sleep(for: .seconds(1.3))
                withAnimation(.spring(duration: 0.5, bounce: 0.35)) { fixed = true }
                try? await Task.sleep(for: .seconds(2.6))
            }
        }
    }

    private func sentence(fixed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                whatsNewBar(width: 52, opacity: 0.3, height: 10)
                ZStack {
                    Capsule()
                        .strokeBorder(Color.daisyTextSecondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        .opacity(fixed ? 0 : 1)
                    Capsule()
                        .fill(Color.daisyAccent)
                        .opacity(fixed ? 1 : 0)
                        .scaleEffect(fixed ? 1 : 0.86)
                }
                .frame(width: 64, height: 10)
                whatsNewBar(width: 38, opacity: 0.3, height: 10)
            }
            HStack(spacing: 8) {
                whatsNewBar(width: 84, opacity: 0.3, height: 10)
                whatsNewBar(width: 60, opacity: 0.3, height: 10)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 26)
        .whatsNewCard(radius: 12)
    }
}

// MARK: - The cloud

/// Sound goes to the cloud and comes back as lines of text.
struct WhatsNewCloudScene: View {
    let plays: Bool
    @State private var beat = false
    @State private var lines = WhatsNewCloudScene.lineWidths.count
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool { plays && !reduceMotion }
    private static let bars: [CGFloat] = [10, 22, 34, 18, 40, 26, 12, 30, 20, 8]
    private static let lineWidths: [CGFloat] = [100, 88, 96, 60]

    var body: some View {
        HStack(spacing: 20) {
            HStack(spacing: 4) {
                ForEach(Self.bars.indices, id: \.self) { index in
                    Capsule()
                        .fill(Color.daisyTextPrimary.opacity(0.85))
                        .frame(width: 4, height: Self.bars[index])
                        .scaleEffect(y: moves && beat ? [0.4, 0.75, 0.55][index % 3] : 1)
                        .animation(moves ? .easeInOut(duration: 0.45).repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.07) : nil, value: beat)
                }
            }
            .frame(width: 132, height: 96)
            .whatsNewCard(radius: 12)
            dots(from: 0)
            Image(systemName: "cloud")
                .font(.system(size: 58, weight: .light))
                .foregroundStyle(Color.daisyTextPrimary)
            dots(from: 3)
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Self.lineWidths.indices, id: \.self) { index in
                    whatsNewBar(width: Self.lineWidths[index], opacity: 0.3)
                        .opacity(index < lines ? 1 : 0)
                }
            }
            .frame(width: 132, height: 96)
            .whatsNewCard(radius: 12)
        }
        .whatsNewScenePanel()
        .task(id: moves) {
            guard moves else { return }
            beat = true
            while !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.3)) { lines = 0 }
                for count in 1...Self.lineWidths.count {
                    try? await Task.sleep(for: .seconds(0.6))
                    withAnimation(.easeOut(duration: 0.3)) { lines = count }
                }
                try? await Task.sleep(for: .seconds(2.2))
            }
        }
    }

    /// Three dots on the way; each lights a little after the one before.
    private func dots(from first: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Color.daisyAccent)
                    .frame(width: 5, height: 5)
                    .opacity(moves && beat ? 0.25 : 1)
                    .animation(moves ? .easeInOut(duration: 0.6).repeatForever(autoreverses: true)
                        .delay(Double(first + index) * 0.2) : nil, value: beat)
            }
        }
    }
}
