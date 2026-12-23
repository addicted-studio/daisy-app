// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NextMeetingLookTests.swift
//  DaisyTests
//
//  The next-meeting block on Home (Egor 01.12) drawn in each of its states
//  into PNG files — its real card fed from made-up states instead of the
//  calendar and the stores. Fictional content only. Does nothing in a
//  normal run — only with a folder to write to:
//
//    TEST_RUNNER_DAISY_LOOK_DIR=/path/to/folder xcodebuild test … \
//      -testLanguage ru -testRegion RU -only-testing:DaisyTests/NextMeetingLookTests
//
//  The width is the day column of Home at its widest: 1040 content − 2 × 24
//  padding − the stats rail (MeetingsHeatmap grid + 32) − the 16 gutter.
//

import AppKit
import SwiftUI
import Testing
@testable import Daisy

// MARK: - Fictional states

private var isRussian: Bool { Locale.current.language.languageCode?.identifier == "ru" }
private func L(_ ru: String, _ en: String) -> String { isRussian ? ru : en }

private enum LookPlan { case absent, present(String, file: String?) }

private struct LookState {
    var phase: NextMeeting.Phase
    var meeting: DaisyMeeting
    var tasks: [TrackedActionItem]
    var brief: PreMeetingBriefCompact.Look?
    var questions: [String] = []
    var plan: LookPlan
    var noHistory: NextMeetingNoHistory? = nil
}

@MainActor
private let lookNow: Date = {
    var c = DateComponents()
    c.year = 2026; c.month = 12; c.day = 2; c.hour = 10; c.minute = 5
    return Calendar.current.date(from: c)!
}()

@MainActor
private func at(_ hour: Int, _ minute: Int, dayOffset: Int = 0) -> Date {
    let day = Calendar.current.date(byAdding: .day, value: dayOffset, to: lookNow)!
    return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
}

private func meeting(_ title: String, _ start: Date, _ end: Date, people: [String]) -> DaisyMeeting {
    DaisyMeeting(externalID: "look-\(title)", localID: title, title: title, startDate: start, endDate: end,
                 location: nil, notes: nil, meetingURL: nil, meetingPlatform: nil, calendarColorHex: nil,
                 attendees: people, attendeeEmails: [])
}

@MainActor
private func task(_ text: String, _ source: String, _ date: Date, done: Bool = false) -> TrackedActionItem {
    TrackedActionItem(id: UUID().uuidString, text: text, sessionID: source, sessionTitle: source,
                      sessionDate: date, doneAt: done ? lookNow : nil, kindKnown: true)
}

@MainActor
private func states() -> [(String, LookState)] {
    let title = L("Пилот с «Северным ветром»: итоги первой недели", "Northwind pilot: first week review")
    let people = isRussian
        ? ["Анна Белова", "Марк Ли", "Ольга Санина", "Тимур Ахметов", "Ника Дорн"]
        : ["Anna Bell", "Mark Lee", "Olga Sanin", "Tim Ross", "Nika Dorn"]
    let kickoff = L("Пилот: старт", "Pilot kickoff"), olga = L("Созвон с Ольгой", "Call with Olga")
    let tasks = [
        task(L("Прислать Анне смету на второй этап", "Send Anna the quote for phase two"), kickoff, at(11, 0, dayOffset: -7)),
        task(L("Открыть Марку доступ к тестовому стенду", "Give Mark access to the test environment"), kickoff, at(11, 0, dayOffset: -7)),
        task(L("Согласовать даты обучения", "Agree on training dates"), olga, at(15, 0, dayOffset: -5)),
        task(L("Проверить выгрузку отчётов в CSV", "Check the CSV report export"), olga, at(15, 0, dayOffset: -5), done: true),
    ]
    let lede = L("Пилот идёт по плану, но команда Анны ждёт смету на второй этап до пятницы. На прошлой встрече договорились показать отчёты по первой неделе и решить, кто обучает операторов",
                 "The pilot is on track, but Anna’s team is waiting for the phase-two quote by Friday. Last time you agreed to show the first week’s reports and decide who trains the operators")
    let brief = PreMeetingBrief(
        summary: MeetingSummary(summary: lede, sections: [], actionItems: [], clientFollowUp: ""),
        sourceSessionIDs: ["a", "b", "c"], usedOnlineResearch: false, webSources: [], generatedAt: lookNow)
    let questions = [
        L("Кто со стороны клиента принимает отчёты?", "Who signs off the reports on the client side?"),
        L("Нужна ли интеграция с их CRM в пилоте?", "Is the CRM integration part of the pilot?"),
    ]
    let agenda = L("1. Итоги недели: цифры по обращениям\n2. Смета на второй этап\n3. Обучение операторов\n4. Доступы\n5. Отчёты\n6. Сроки\n7. Следующая встреча",
                   "1. Week in numbers: support requests\n2. Phase-two quote\n3. Operator training\n4. Access\n5. Reports\n6. Dates\n7. Next meeting")
    let base = LookState(phase: .upcoming, meeting: meeting(title, at(10, 30), at(11, 15), people: people),
                         tasks: tasks, brief: .ready(brief), questions: questions,
                         plan: .present(agenda, file: "northwind-agenda.pdf"))
    var s: [(String, LookState)] = []
    s.append(("01-today-brief-ready", base))
    var m = base; m.brief = .loading; m.plan = .absent; m.tasks = []
    s.append(("02-today-brief-loading-no-tasks-no-plan", m))
    m = base; m.brief = .consent(provider: "Claude"); m.plan = .absent
    s.append(("03-today-brief-needs-consent", m))
    m = base; m.brief = .off(pastMeetings: 3)
    m.plan = .present(L("Показать отчёты, обсудить смету, назначить обучение\nСпросить про CRM\nДоступы",
                        "Show the reports, go over the quote, set up training\nAsk about the CRM\nAccess"), file: nil)
    s.append(("04-today-briefs-off", m))
    m = base; m.brief = .noModel(reason: ""); m.tasks = Array(tasks.prefix(1))
    s.append(("06-today-no-provider", m))
    m = base; m.brief = .failed; m.tasks = []
    s.append(("06b-today-brief-failed", m))
    m = LookState(phase: .upcoming,
                  meeting: meeting(L("Знакомство с командой «Ориона»", "Intro call with the Orion team"), at(12, 25), at(13, 0),
                                   people: isRussian ? ["Лев Карпов", "Зоя Миронова"] : ["Leo Karp", "Zoe Miro"]),
                  tasks: [], brief: nil, plan: .absent)
    s.append(("07-today-no-history", m))
    // 02.12: no past recordings found — the quiet line, with «Link a
    // recording» when there are recordings to choose from.
    m.noHistory = NextMeetingNoHistory(hasPeople: true, options: linkOptions())
    s.append(("12-no-history-link", m))
    m.noHistory = NextMeetingNoHistory(hasPeople: true, options: [])
    s.append(("13-no-history-nothing-to-link", m))
    m.meeting = meeting(L("Созвон", "Catch-up call"), at(12, 25), at(13, 0), people: [])
    m.noHistory = NextMeetingNoHistory(hasPeople: false, options: linkOptions())
    s.append(("14-no-history-no-people", m))
    // 23.12: «Record» fills in from five minutes before the start.
    m = base; m.meeting = meeting(title, at(10, 9), at(10, 55), people: people); m.plan = .absent
    s.append(("16-today-in-four-minutes", m))
    m = base; m.phase = .tomorrow
    m.meeting = meeting(title, at(10, 0, dayOffset: 1), at(11, 0, dayOffset: 1), people: people)
    s.append(("09-tomorrow-first-meeting", m))
    m = base; m.phase = .started; m.meeting = meeting(title, at(10, 0), at(10, 45), people: people)
    s.append(("10-started-not-recording", m))
    m.phase = .recording
    s.append(("11-recording", m))
    return s
}

/// Recordings «Link a recording» offers, most likely first.
@MainActor
private func linkOptions() -> [NextMeetingLinkOption] {
    [
        NextMeetingLinkOption(id: "a", title: L("Знакомство с «Орионом»", "Orion intro"),
                              startedAt: at(12, 30, dayOffset: -7), durationSec: 2_460),
        NextMeetingLinkOption(id: "b", title: L("Созвон", "Call"), startedAt: at(23, 0, dayOffset: -2), durationSec: 3_120),
        NextMeetingLinkOption(id: "c", title: L("Встреча 2026-11-27 16:00", "Meeting 2026-11-27 16:00"),
                              startedAt: at(16, 0, dayOffset: -5), durationSec: 1_500),
        NextMeetingLinkOption(id: "d", title: L("Обед с командой", "Team lunch"), startedAt: at(13, 0, dayOffset: -8), durationSec: 640),
        NextMeetingLinkOption(id: "e", title: L("Разбор заявок", "Support review"), startedAt: at(11, 0, dayOffset: -12), durationSec: 1_830),
        NextMeetingLinkOption(id: "f", title: L("Планирование спринта", "Sprint planning"), startedAt: at(10, 0, dayOffset: -14), durationSec: 3_600),
        NextMeetingLinkOption(id: "g", title: L("Ретро", "Retro"), startedAt: at(17, 0, dayOffset: -16), durationSec: 2_700),
    ]
}

/// The block's real card, drawn from a state instead of the stores.
private struct LookCard: View {
    let state: LookState
    @State private var text: String
    @FocusState private var focused: Bool

    init(state: LookState) {
        self.state = state
        if case .present(let plan, _) = state.plan { _text = State(initialValue: plan) } else { _text = State(initialValue: "") }
    }

    var body: some View {
        NextMeetingCard(
            meeting: state.meeting, phase: state.phase, now: lookNow, tasks: state.tasks,
            showsBrief: state.brief != nil,
            briefIsLoading: state.brief == .loading,
            noHistory: state.noHistory,
            brief: {
                if let look = state.brief { PreMeetingBriefCompact(look: look, questions: state.questions) }
            },
            plan: { NextMeetingPlanSection(planText: $text, fileName: file, focused: $focused) }
        )
    }

    private var file: String? {
        if case .present(_, let name) = state.plan { return name }
        return nil
    }
}

// MARK: - Rendering

@Suite("Next meeting look", .serialized)
@MainActor
struct NextMeetingLookTests {
    /// HomeView: maxWidth 1040 − 2 × 24 − (MeetingsHeatmap.defaultGridWidth + 32) − 16.
    static let width: CGFloat = 1040 - 48 - (MeetingsHeatmap.defaultGridWidth + 32) - 16

    private var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DAISY_LOOK_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func write<V: View>(_ view: V, name: String, scheme: ColorScheme, width: CGFloat = NextMeetingLookTests.width) throws {
        guard let directory = outputDirectory else { return }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let root = view
            .padding(16)
            .frame(width: width + 32)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color.daisyBgPrimary)
            .tint(Color.daisyTextPrimary)
            .environment(\.colorScheme, scheme)
        let hosting = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width + 32, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = hosting
        let fitting = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: CGSize(width: width + 32, height: fitting.height))
        window.setContentSize(hosting.frame.size)
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("\(name)-\(language)-\(scheme == .dark ? "dark" : "light").png"))
    }

    @Test func drawEveryState() throws {
        guard outputDirectory != nil else { return }
        for (name, state) in states() {
            for scheme in [ColorScheme.light, .dark] {
                try write(LookCard(state: state), name: name, scheme: scheme)
            }
        }
        // The list «Link a recording» opens, as its popover holds it.
        for scheme in [ColorScheme.light, .dark] {
            try write(NextMeetingLinkList(options: linkOptions()).background(Color.daisyBgElevated),
                      name: "15-link-list", scheme: scheme, width: 324)
        }
    }
}
