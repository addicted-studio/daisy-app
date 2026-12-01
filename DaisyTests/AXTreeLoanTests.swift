// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  AXTreeLoanTests.swift
//  DaisyTests
//
//  A Chromium app's accessibility tree, asked for one Daisy-key press:
//  switched on only when it was off, switched off by the last press that
//  needed it, never while VoiceOver runs or when the layout fixer keeps it;
//  and which switch an app takes, read from its bundle.
//

import ApplicationServices
import Foundation
import os
import Testing
@testable import Daisy

/// The system's side, in memory: what each app's switch is, and every set.
private final class FakeSwitches: AXAppSwitches, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (on: [String: Bool](), sets: [String](), refuse: false, timeOut: false))

    func value(_ attribute: AXTreeSwitch, pid: pid_t) -> Bool? {
        state.withLock { $0.on["\(pid).\(attribute.rawValue)"] }
    }

    func set(_ attribute: AXTreeSwitch, to on: Bool, pid: pid_t) -> AXError {
        state.withLock {
            if $0.refuse { return .attributeUnsupported }
            $0.on["\(pid).\(attribute.rawValue)"] = on
            $0.sets.append("\(pid) \(attribute.rawValue) \(on)")
            return $0.timeOut ? .cannotComplete : .success
        }
    }

    func turn(_ attribute: AXTreeSwitch, on: Bool, pid: pid_t) { state.withLock { $0.on["\(pid).\(attribute.rawValue)"] = on } }
    func refuseAll() { state.withLock { $0.refuse = true } }
    func timeOutAll() { state.withLock { $0.timeOut = true } }
    var sets: [String] { state.withLock { $0.sets } }
}

struct AXTreeLoanTests {
    private let launched = Date(timeIntervalSince1970: 1_000)

    @Test func aPressSwitchesTheTreeOnAndBackOff() {
        let fake = FakeSwitches()
        let ledger = AXTreeLedger(switches: fake)
        let loan = ledger.borrow(pid: 42, attribute: .enhancedUserInterface, launchDate: launched, voiceOverRunning: false)
        #expect(loan?.switchedOn == true)
        #expect(fake.value(.enhancedUserInterface, pid: 42) == true)
        loan?.end()
        #expect(fake.value(.enhancedUserInterface, pid: 42) == false)
        loan?.end()
        #expect(fake.sets == ["42 AXEnhancedUserInterface true", "42 AXEnhancedUserInterface false"], "handed back once")
        #expect(ledger.loans(pid: 42) == 0)
    }

    @Test func aTreeThatWasOnIsLeftOn() {
        let fake = FakeSwitches()
        fake.turn(.manual, on: true, pid: 7)
        let ledger = AXTreeLedger(switches: fake)
        let loan = ledger.borrow(pid: 7, attribute: .manual, launchDate: launched, voiceOverRunning: false)
        #expect(loan != nil)
        #expect(loan?.switchedOn == false)
        loan?.end()
        #expect(fake.sets.isEmpty)
        #expect(fake.value(.manual, pid: 7) == true)
    }

    @Test func theLastPressToEndSwitchesItOff() {
        let fake = FakeSwitches()
        let ledger = AXTreeLedger(switches: fake)
        let first = ledger.borrow(pid: 9, attribute: .manual, launchDate: launched, voiceOverRunning: false)
        let second = ledger.borrow(pid: 9, attribute: .manual, launchDate: launched, voiceOverRunning: false)
        #expect(ledger.loans(pid: 9) == 2)
        first?.end()
        #expect(fake.value(.manual, pid: 9) == true, "the second press still needs it")
        second?.end()
        #expect(fake.value(.manual, pid: 9) == false)
    }

    @Test func aLoanLetGoIsHandedBack() {
        let fake = FakeSwitches()
        let ledger = AXTreeLedger(switches: fake)
        do {
            _ = ledger.borrow(pid: 5, attribute: .manual, launchDate: launched, voiceOverRunning: false)
        }
        #expect(fake.value(.manual, pid: 5) == false, "a tap's context thrown away hands the tree back")
    }

    @Test func theLayoutFixersTreeStaysOn() {
        let fake = FakeSwitches()
        let ledger = AXTreeLedger(switches: fake)
        let loan = ledger.borrow(pid: 3, attribute: .manual, launchDate: launched, voiceOverRunning: false)
        ledger.keep(pid: 3, attribute: .manual, launchDate: launched)
        loan?.end()
        #expect(fake.value(.manual, pid: 3) == true)
        // Kept for another switch than the one borrowed: this one goes off.
        let chrome = ledger.borrow(pid: 4, attribute: .enhancedUserInterface, launchDate: launched, voiceOverRunning: false)
        ledger.keep(pid: 4, attribute: .manual, launchDate: launched)
        chrome?.end()
        #expect(fake.value(.enhancedUserInterface, pid: 4) == false)
    }

    @Test func nothingIsAskedWhileVoiceOverRunsOrWhenTheAppRefuses() {
        let fake = FakeSwitches()
        let ledger = AXTreeLedger(switches: fake)
        #expect(ledger.borrow(pid: 11, attribute: .enhancedUserInterface, launchDate: launched, voiceOverRunning: true) == nil)
        #expect(ledger.borrow(pid: 0, attribute: .manual, launchDate: launched, voiceOverRunning: false) == nil)
        fake.refuseAll()
        #expect(ledger.borrow(pid: 12, attribute: .manual, launchDate: launched, voiceOverRunning: false) == nil)
        #expect(ledger.loans(pid: 12) == 0)
        #expect(fake.sets.isEmpty)
    }

    @Test func aReusedPidIsANewApp() {
        let fake = FakeSwitches()
        let ledger = AXTreeLedger(switches: fake)
        ledger.keep(pid: 20, attribute: .manual, launchDate: launched)
        let loan = ledger.borrow(pid: 20, attribute: .manual, launchDate: launched.addingTimeInterval(60), voiceOverRunning: false)
        #expect(loan?.switchedOn == true)
        loan?.end()
        #expect(fake.value(.manual, pid: 20) == false, "the old process's keep is not this one's")
    }

    @Test func aSwitchThatTimedOutIsStillSwitchedOff() {
        let fake = FakeSwitches()
        fake.timeOutAll()
        let ledger = AXTreeLedger(switches: fake)
        let loan = ledger.borrow(pid: 30, attribute: .enhancedUserInterface, launchDate: launched, voiceOverRunning: false)
        #expect(loan?.switchedOn == true, "a busy app may still apply it")
        loan?.end()
        #expect(fake.sets.last == "30 AXEnhancedUserInterface false")
    }

    /// The card of an inserted edit keeps the tree for «Вернуть» after the
    /// press is done.
    @Test func aSharedLoanKeepsTheTreeUntilItEnds() {
        let fake = FakeSwitches()
        let ledger = AXTreeLedger(switches: fake)
        let press = ledger.borrow(pid: 31, attribute: .enhancedUserInterface, launchDate: launched, voiceOverRunning: false)
        let card = press?.share()
        press?.end()
        #expect(fake.value(.enhancedUserInterface, pid: 31) == true)
        card?.end()
        #expect(fake.value(.enhancedUserInterface, pid: 31) == false)
        #expect(press?.share() == nil, "nothing to share once the press has ended")
    }

    @Test func quittingHandsEveryTreeBack() {
        let fake = FakeSwitches()
        fake.turn(.manual, on: true, pid: 41)
        let ledger = AXTreeLedger(switches: fake)
        let chrome = ledger.borrow(pid: 40, attribute: .enhancedUserInterface, launchDate: launched, voiceOverRunning: false)
        let electron = ledger.borrow(pid: 41, attribute: .manual, launchDate: launched, voiceOverRunning: false)
        ledger.handBackAll()
        #expect(fake.value(.enhancedUserInterface, pid: 40) == false)
        #expect(fake.value(.manual, pid: 41) == true, "it was on before the press")
        chrome?.end()
        electron?.end()
        #expect(fake.sets == ["40 AXEnhancedUserInterface true", "40 AXEnhancedUserInterface false"])
    }

    // MARK: Which switch an app takes

    private func bundle(_ paths: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AXTreeSwitch-\(UUID().uuidString)/Some.app", isDirectory: true)
        for path in paths {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path, isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
        return root
    }

    @Test func theSwitchIsReadFromTheBundle() throws {
        let electron = try bundle(["Contents/Frameworks/Electron Framework.framework", "Contents/Frameworks/Claude Helper (Renderer).app"])
        #expect(AXTreeSwitch.read(electron) == .manual)
        let chrome = try bundle(["Contents/Frameworks/Google Chrome Framework.framework/Versions/158.0/Helpers/Google Chrome Helper (Renderer).app",
                                 "Contents/Frameworks/Google Chrome Framework.framework/Versions/Current/Helpers/Google Chrome Helper (Renderer).app"])
        #expect(AXTreeSwitch.read(chrome) == .enhancedUserInterface)
        let native = try bundle(["Contents/Frameworks/Sparkle.framework/Versions/Current", "Contents/MacOS"])
        #expect(AXTreeSwitch.read(native) == nil)
        #expect(AXTreeSwitch.read(try bundle(["Contents/MacOS"])) == nil)
        #expect(AXTreeSwitch.forApp(at: nil) == nil)
    }
}
