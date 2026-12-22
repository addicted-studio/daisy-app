// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LowMemoryMac.swift
//  Daisy
//
//  The light mode for Macs with 8 GB of memory (Egor, 15.12.2026).
//
//  A tester's MacBook Air (M2, 8 GB) stalled during and after calls: the
//  live transcript re-ran Whisper over the last 30 s of both channels every
//  3.5 s for the whole call, next to Parakeet, the diarizer and Zoom. The
//  Mac swapped, and everything slowed down at once — the microphone took
//  10 s to start, a 0.8 s dictation took 14 s in Parakeet, a Silero pass
//  that takes 30 ms took 6.4 s (log report 15.12, thread «Ускорить Daisy
//  на 8 ГБ Маках»).
//
//  On such a Mac Daisy offers no heavy choices at all: the live transcript
//  is off (the transcript comes after the meeting, full quality), there is
//  no Nemotron live preview, no 1.5 GB Whisper and no separate speaker
//  split for the microphone. The settings are forced, not just defaulted,
//  and the rows that would offer them are hidden.
//
//  Debug: `defaults write app.essazanov.Daisy daisy.debug.lowMemoryMode
//  -bool YES` turns the mode on on a bigger Mac (NO turns it off on an
//  8 GB one); `defaults delete …` goes back to the real memory size.
//

import Foundation

nonisolated enum LowMemoryMac {
    /// Below this the mode is on. Apple silicon Macs come with 8, 16, 18,
    /// 24 GB and up, so 12 GB cleanly separates the 8 GB ones.
    static let thresholdBytes: UInt64 = 12 << 30

    static let debugOverrideKey = "daisy.debug.lowMemoryMode"

    /// Pure: whether a Mac with `physicalMemory` bytes gets the light mode.
    static func applies(physicalMemory: UInt64, override: Bool? = nil) -> Bool {
        override ?? (physicalMemory < thresholdBytes)
    }

    /// This Mac, read once per launch: the setting rows and the forced
    /// values must not change under a running app.
    static let isActive: Bool = applies(
        physicalMemory: ProcessInfo.processInfo.physicalMemory,
        override: UserDefaults.standard.object(forKey: debugOverrideKey) as? Bool)

    /// For the log report header.
    static var diagnosticsLabel: String {
        let gb = Double(ProcessInfo.processInfo.physicalMemory) / Double(1 << 30)
        return String(format: "ram=%.0fGB lowMemoryMode=%@", gb, isActive ? "true" : "false")
    }
}

/// One line about memory for the log: how much this process holds, how
/// much the Mac has swapped and the system's pressure level. Added after
/// the 15.12 report, where everything slowed down at once and nothing in
/// the log could say whether the Mac was swapping.
nonisolated enum MemoryDiagnostics {
    static func line() -> String {
        var parts = [LowMemoryMac.diagnosticsLabel]
        if let footprint = processFootprintBytes() {
            parts.append("daisy=\(megabytes(footprint))MB")
        }
        if let swap = swapUsedBytes() {
            parts.append("swapUsed=\(megabytes(swap))MB")
        }
        parts.append("pressure=\(pressureLabel())")
        return parts.joined(separator: " ")
    }

    /// The figure Activity Monitor shows as «Memory» for this process.
    static func processFootprintBytes() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    static func swapUsedBytes() -> UInt64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return usage.xsu_used
    }

    /// 1 normal, 2 warning, 4 critical (`kern.memorystatus_vm_pressure_level`).
    static func pressureLabel() -> String {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return "?" }
        switch level {
        case 1: return "normal"
        case 2: return "warning"
        case 4: return "critical"
        default: return "\(level)"
        }
    }

    private static func megabytes(_ bytes: UInt64) -> UInt64 { bytes / (1 << 20) }
}
