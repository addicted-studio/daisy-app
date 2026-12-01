// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  AXTreeLoan.swift
//  Daisy
//
//  An accessibility tree asked of a Chromium app for one press of the
//  Daisy key, and handed back when the press is done.
//
//  Chromium apps keep their accessibility tree off until a client asks
//  for it, so the focused field of a page or of an Electron window is
//  invisible: the system-wide focused element comes back empty. A Daisy
//  key held in such a field was taken for "no field" — a command's text
//  went to the card instead of the field (Egor 01.12: the ChatGPT app,
//  which on this Mac is built on Chromium, not Electron).
//
//  Two switches, and which app takes which is read from the bundle, not
//  tried in turn:
//    • Electron apps (Claude, Slack, Notion, Discord) take
//      `AXManualAccessibility`, Electron's own switch: it builds the tree
//      and does nothing else.
//    • Other Chromium apps (Chrome, Edge, Brave, Arc, the ChatGPT app)
//      don't know that attribute — their framework has no such string —
//      and answer only `AXEnhancedUserInterface`, the flag VoiceOver
//      sets. It has side effects: the app maintains a full tree for every
//      visible page (CPU on a heavy page), and window managers that move
//      windows through Accessibility see them animate while it is on.
//  So the switch is turned on only for the press — from the key going
//  down until the command's text is in — only for the app in front, only
//  when it showed no field, never while VoiceOver runs (the tree is there
//  already), and turned back off when the last press that needed it is
//  done — unless it was on before, or the layout fixer has asked for the
//  tree for good (`AXFocus.requestAccessibilityTree`).
//  Native apps are never touched: `AXEnhancedUserInterface` changes how
//  some AppKit apps behave, and they have their tree anyway.
//

import AppKit
import ApplicationServices
import Foundation
import os

/// How an app's accessibility tree is switched on, by what the app is
/// built on.
nonisolated enum AXTreeSwitch: String, Sendable, Equatable {
    /// Electron's own switch: a tree, nothing else.
    case manual = "AXManualAccessibility"
    /// The VoiceOver flag, the only switch Chrome and other Chromium
    /// browsers answer.
    case enhancedUserInterface = "AXEnhancedUserInterface"

    /// The switch for the app at `bundleURL`, or nil for an app that has
    /// its tree without asking (native AppKit, WebKit, Firefox).
    static func forApp(at bundleURL: URL?) -> AXTreeSwitch? {
        guard let bundleURL else { return nil }
        let key = bundleURL.standardizedFileURL.path
        if let known = cache.withLock({ $0[key] }) { return known.value }
        let found = read(bundleURL)
        cache.withLock { $0[key] = Cached(value: found) }
        return found
    }

    /// What the bundle's frameworks say: an Electron framework, or a
    /// Chromium framework with its renderer helper.
    static func read(_ bundleURL: URL) -> AXTreeSwitch? {
        let fm = FileManager.default
        let frameworks = bundleURL.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        guard let names = try? fm.contentsOfDirectory(atPath: frameworks.path) else { return nil }
        if names.contains("Electron Framework.framework") { return .manual }
        for name in names where name.hasSuffix(".framework") {
            let framework = frameworks.appendingPathComponent(name, isDirectory: true)
            for helpers in ["Versions/Current/Helpers", "Helpers"] {
                let folder = framework.appendingPathComponent(helpers, isDirectory: true)
                if let inside = try? fm.contentsOfDirectory(atPath: folder.path),
                   inside.contains(where: { $0.hasSuffix("(Renderer).app") }) {
                    return .enhancedUserInterface
                }
            }
        }
        return nil
    }

    private struct Cached { let value: AXTreeSwitch? }
    private static let cache = OSAllocatedUnfairLock<[String: Cached]>(initialState: [:])
}

/// Reads and sets a switch on an app's accessibility element; a stand-in
/// in tests.
nonisolated protocol AXAppSwitches: Sendable {
    /// The switch's value, or nil when the app doesn't say.
    func value(_ attribute: AXTreeSwitch, pid: pid_t) -> Bool?
    func set(_ attribute: AXTreeSwitch, to on: Bool, pid: pid_t) -> AXError
}

nonisolated struct SystemAXAppSwitches: AXAppSwitches {
    func value(_ attribute: AXTreeSwitch, pid: pid_t) -> Bool? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, attribute.rawValue as CFString, &raw) == .success,
              let number = raw as? NSNumber else { return nil }
        return number.boolValue
    }

    func set(_ attribute: AXTreeSwitch, to on: Bool, pid: pid_t) -> AXError {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        return AXUIElementSetAttributeValue(app, attribute.rawValue as CFString,
                                            (on ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
    }
}

/// One press's hold on an app's tree. Handed back by `end()`, or when the
/// last reference goes, or after `AXTreeLedger.longest` — whichever comes
/// first; once.
nonisolated final class AXTreeLoan: @unchecked Sendable, Equatable {
    let pid: pid_t
    let attribute: AXTreeSwitch
    /// This loan switched the tree on (it was off): the last loan to end
    /// switches it off again.
    let switchedOn: Bool
    private let ledger: AXTreeLedger
    private let ended = OSAllocatedUnfairLock(initialState: false)

    fileprivate init(pid: pid_t, attribute: AXTreeSwitch, switchedOn: Bool, ledger: AXTreeLedger) {
        self.pid = pid
        self.attribute = attribute
        self.switchedOn = switchedOn
        self.ledger = ledger
    }

    func end() {
        let first = ended.withLock { done -> Bool in
            defer { done = true }
            return !done
        }
        if first { ledger.handBack(pid: pid) }
    }

    /// Another hold on the same tree, for something that outlives the
    /// press — the card of an inserted edit, whose «Вернуть» needs the
    /// field it went into. nil once this one has ended.
    func share() -> AXTreeLoan? {
        guard !ended.withLock({ $0 }) else { return nil }
        return ledger.share(self)
    }

    deinit { end() }

    static func == (lhs: AXTreeLoan, rhs: AXTreeLoan) -> Bool { lhs === rhs }
}

/// Who holds which app's tree. One ledger for the app (`shared`); tests
/// make their own with a stand-in for the system, handing back at once.
///
/// Calls to other apps (up to 0.2 s each) never run on the main thread or
/// under the lock the main thread takes (`entries`): a borrow runs in the
/// press's background read, a hand-back on `queue`. `serial` keeps a
/// borrow and a switch-off from crossing — a press reading «on» just
/// before the last one switches it off would lose its field.
nonisolated final class AXTreeLedger: @unchecked Sendable {
    static let shared = AXTreeLedger(switches: SystemAXAppSwitches(), handsBackAtOnce: false)

    /// The longest a loan lasts: a five-minute hold, its transcript and a
    /// thirty-second command, with room. Past it the tree is handed back
    /// whatever holds it, so a press that never finished can't leave it on.
    static let longest: TimeInterval = 7 * 60

    private let switches: any AXAppSwitches
    private let handsBackAtOnce: Bool
    private let queue = DispatchQueue(label: "app.essazanov.Daisy.AXTreeLedger", qos: .utility)
    private let serial = NSLock()
    /// Per process (pid and launch date, as pids are reused).
    private struct Entry {
        var launchDate: Date?
        var loans = 0
        /// A loan found it off and switched it on.
        var switchedOn = false
        /// The switch someone wants left on: the layout fixer asked for
        /// the tree for good.
        var kept: AXTreeSwitch?
        var attribute: AXTreeSwitch
    }
    private let entries = OSAllocatedUnfairLock<[pid_t: Entry]>(initialState: [:])

    /// `handsBackAtOnce`: tests; the app hands back on a background queue.
    init(switches: any AXAppSwitches, handsBackAtOnce: Bool = true) {
        self.switches = switches
        self.handsBackAtOnce = handsBackAtOnce
    }

    /// Switches the tree on for a press, or nil when nothing was asked:
    /// the switch refused, or VoiceOver is running (the tree is on). Off
    /// the main thread: it may wait on the app.
    func borrow(pid: pid_t, attribute: AXTreeSwitch, launchDate: Date?, voiceOverRunning: Bool) -> AXTreeLoan? {
        guard pid > 0, !voiceOverRunning else { return nil }
        serial.lock()
        defer { serial.unlock() }
        // Another press holds it: on already, and whoever ends last decides.
        let joined = entries.withLock { entries -> Bool in
            guard var live = entries[pid], live.launchDate == launchDate, live.loans > 0 else { return false }
            live.loans += 1
            entries[pid] = live
            return true
        }
        if joined { return limited(AXTreeLoan(pid: pid, attribute: attribute, switchedOn: false, ledger: self)) }
        let wasOn = switches.value(attribute, pid: pid) == true
        if !wasOn {
            switch switches.set(attribute, to: true, pid: pid) {
            case .success: break
            // Timed out on a busy app, which may still apply it: taken as
            // on, so that it is switched off again.
            case .cannotComplete: break
            default: return nil
            }
        }
        entries.withLock { entries in
            var entry = entries[pid].flatMap { $0.launchDate == launchDate ? $0 : nil }
                ?? Entry(launchDate: launchDate, attribute: attribute)
            entry.attribute = attribute
            entry.loans = 1
            entry.switchedOn = !wasOn
            entries[pid] = entry
        }
        return limited(AXTreeLoan(pid: pid, attribute: attribute, switchedOn: !wasOn, ledger: self))
    }

    fileprivate func share(_ loan: AXTreeLoan) -> AXTreeLoan? {
        let joined = entries.withLock { entries -> Bool in
            guard var live = entries[loan.pid], live.loans > 0 else { return false }
            live.loans += 1
            entries[loan.pid] = live
            return true
        }
        return joined ? limited(AXTreeLoan(pid: loan.pid, attribute: loan.attribute, switchedOn: false, ledger: self)) : nil
    }

    private func limited(_ loan: AXTreeLoan) -> AXTreeLoan {
        if !handsBackAtOnce {
            queue.asyncAfter(deadline: .now() + Self.longest) { [weak loan] in loan?.end() }
        }
        return loan
    }

    /// The layout fixer switched this app's tree on for good with
    /// `attribute`: no loan switches that one off. Quick: the main thread
    /// calls it.
    func keep(pid: pid_t, attribute: AXTreeSwitch, launchDate: Date?) {
        entries.withLock { entries in
            if var entry = entries[pid], entry.launchDate == launchDate {
                entry.kept = attribute
                entries[pid] = entry
            } else {
                entries[pid] = Entry(launchDate: launchDate, kept: attribute, attribute: attribute)
            }
        }
    }

    fileprivate func handBack(pid: pid_t) {
        guard !handsBackAtOnce else { return settle(pid: pid) }
        queue.async { self.settle(pid: pid) }
    }

    private func settle(pid: pid_t) {
        serial.lock()
        defer { serial.unlock() }
        let off: AXTreeSwitch? = entries.withLock { entries in
            guard var entry = entries[pid], entry.loans > 0 else { return nil }
            entry.loans -= 1
            let keptOn = entry.kept == entry.attribute
            defer { entries[pid] = entry.loans == 0 && entry.kept == nil ? nil : entry }
            guard entry.loans == 0, entry.switchedOn, !keptOn else { return nil }
            entry.switchedOn = false
            return entry.attribute
        }
        if let off { _ = switches.set(off, to: false, pid: pid) }
    }

    /// Daisy is quitting: every tree a press switched on goes off now.
    func handBackAll() {
        // After a hand-back already on its way to the app, not across it.
        serial.lock()
        defer { serial.unlock() }
        let off: [(pid_t, AXTreeSwitch)] = entries.withLock { entries in
            let list = entries.compactMap { pid, entry -> (pid_t, AXTreeSwitch)? in
                entry.loans > 0 && entry.switchedOn && entry.kept != entry.attribute ? (pid, entry.attribute) : nil
            }
            entries = [:]
            return list
        }
        for (pid, attribute) in off { _ = switches.set(attribute, to: false, pid: pid) }
    }

    /// Presses holding this app's tree now (tests).
    func loans(pid: pid_t) -> Int { entries.withLock { $0[pid]?.loans ?? 0 } }
}
