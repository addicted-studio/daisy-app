// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  TapHoles.swift
//  Daisy
//
//  A process tap that delivers every buffer on time with holes of digital
//  silence inside them.
//
//  User log 29.11 (1.0.8.55, macOS 26.6.2, a browser call on AirPods Pro,
//  the tap hosted on the built-in speakers): from 27:54 into the recording
//  the other side came in pieces — 72 % of the samples exact zeros, in a
//  mask that repeats every 160 ms (15 IO buffers of 512 frames: about
//  eight with sound shrinking from 6 ms to 1 ms and zeros after it, seven
//  of zeros) — and from 59:12 to the end, 31 minutes, nothing but zeros.
//  Both moments line up with a Core Audio IO overload in the browser's
//  audio process. The frame count was right the whole time (the system
//  track as long as the meeting, the live transcriber's trims on the dot),
//  so nothing that counts buffers saw anything, and the silent-content
//  check had stopped looking once the other side had been heard. Nothing
//  in Daisy writes zeros into a tap buffer: the HAL handed them over so.
//
//  So each buffer the tap hands over is sorted — silent, whole, or with a
//  hole — and watched over 5-second windows for the whole capture:
//   • the holed share of the buffers with sound. Speech has a holed buffer
//     where it starts after digital silence, a few in a second at most;
//     this fault holds the share near one. Two windows in a row over
//     `badShare` rebuild the tap fresh, first hosted on the default output
//     (the device the call plays to), then on the preferred host, then it
//     is left alone and said so. Clean windows earn the budget back.
//   • digital silence after sound. A quiet call looks the same, so it is
//     one fresh build per silent stretch, whose answer is logged: sound
//     back, the tap had gone dead; silence still, a quiet call.
//

import AVFoundation
import Foundation

/// What one IO buffer of a process tap holds.
nonisolated enum TapBufferShape: Equatable, Sendable {
    /// Exact zeros, or a blip too short to be sound.
    case silent
    /// Sound with no run of exact zeros inside it.
    case whole
    /// Sound and, in the same buffer, a run of exact zeros — what a stream
    /// with a hole in it looks like.
    case holed

    /// The shortest run of exact zeros that counts as a hole: 0.7 ms at
    /// 48 kHz. Real sound crosses zero, it doesn't stay on it; a codec's
    /// silence has noise in it, digital silence from an app is whole
    /// buffers of it.
    static let minHole = 32
    /// Fewer samples than this that aren't zero: no sound, a blip.
    static let minSound = 32

    static func of(_ samples: UnsafeBufferPointer<Float>) -> TapBufferShape {
        var sound = 0
        var run = 0
        var longestRun = 0
        for sample in samples {
            if sample == 0 {
                run += 1
                if run > longestRun { longestRun = run }
            } else {
                sound += 1
                run = 0
            }
        }
        guard sound >= minSound else { return .silent }
        return longestRun >= minHole ? .holed : .whole
    }

    static func of(_ samples: [Float]) -> TapBufferShape {
        samples.withUnsafeBufferPointer { of($0) }
    }

    /// A whole buffer, every channel. Interleaved, the samples are one run
    /// of `frameLength × channels` (a hole is every channel at zero); not
    /// interleaved, each channel is sorted and the buffer is holed if one
    /// is, silent if all are. Float32 only: the tap's format; anything
    /// else counts as whole, which is never acted on.
    static func of(_ buffer: AVAudioPCMBuffer) -> TapBufferShape {
        guard let channels = buffer.floatChannelData else { return .whole }
        let frames = Int(buffer.frameLength)
        let count = Int(buffer.format.channelCount)
        guard frames > 0, count > 0 else { return .silent }
        if buffer.format.isInterleaved {
            return of(UnsafeBufferPointer(start: channels[0], count: frames * count))
        }
        // Folded as it goes: this runs on the tap's IO queue for every
        // buffer, so nothing is allocated.
        var allSilent = true
        for channel in 0..<count {
            switch of(UnsafeBufferPointer(start: channels[channel], count: frames)) {
            case .holed: return .holed
            case .whole: allSilent = false
            case .silent: break
            }
        }
        return allSilent ? .silent : .whole
    }
}

/// Buffers a tap has handed over, by shape. Running totals.
nonisolated struct TapShapeCounts: Equatable, Sendable {
    var silent: UInt64 = 0
    var whole: UInt64 = 0
    var holed: UInt64 = 0

    var withSound: UInt64 { whole &+ holed }

    mutating func add(_ shape: TapBufferShape) {
        switch shape {
        case .silent: silent &+= 1
        case .whole: whole &+= 1
        case .holed: holed &+= 1
        }
    }
}

/// Watches a capture's process taps for holed output and says when to
/// rebuild. Fed the running counts of the live tap every few seconds;
/// `tapReplaced()` whenever another tap takes over. MainActor-confined by
/// its owner; a value type so tests drive it with any clock.
nonisolated struct TapHoleWatch: Sendable {
    /// The silence monitor's tick.
    static let window: TimeInterval = 5
    /// A window needs this much sound to say anything: about 0.4 s of
    /// buffers at 512 frames and 48 kHz. A quiet room proves nothing.
    static let minSoundBuffers: UInt64 = 40
    /// Holed share of the buffers with sound that makes a window bad. The
    /// fault measured ≈ 0.6–0.8 through a lossy copy that blurs the zeros,
    /// near 1 in the tap; speech starting after digital silence a few
    /// times a second stays under 0.1.
    static let badShare = 0.4
    /// Under this a window is clean. Between the two: no change.
    static let cleanShare = 0.15
    /// Bad windows in a row before a rebuild — 10 s, so the moment of a
    /// route flip or a wake passes on its own.
    static let badWindowsToAct = 2
    /// Clean windows with sound that give the budget back — 30 s.
    static let cleanWindowsToRefill = 6
    static let maxRebuilds = 2
    /// A tick this late (a sleep, a stalled main thread) starts the
    /// window over rather than averaging across the gap.
    static let maxWindow: TimeInterval = window * 3

    /// After sound was heard, buffers that keep coming as nothing but
    /// digital silence for this long get one fresh build to tell a quiet
    /// call from a tap that went dead (29.11: the second half of the
    /// fault, 31 minutes of exact zeros to the end of the recording). A
    /// muted call can be this quiet too, so it is one build per silent
    /// stretch, never a verdict, and sound has to come back to re-arm it.
    static let lateSilence: TimeInterval = 60
    /// How long a silence probe's tap gets to bring sound back.
    static let probeVerdictAfter: TimeInterval = 30

    enum Event: Equatable, Sendable {
        /// Rebuild the tap fresh on `host`; `attempt` of `maxRebuilds`.
        case rebuild(host: RouteFlipCheck.FreshHost, share: Double, seconds: TimeInterval, attempt: Int)
        /// The budget is spent and the holes stay: say so once.
        case giveUp(share: Double, seconds: TimeInterval)
        /// A rebuilt tap ran clean long enough: the budget is back.
        case refilled
        /// Digital silence for `seconds` after sound: one fresh build on
        /// the default output to see whether sound comes back.
        case silenceProbe(seconds: TimeInterval)
        /// What the probe's tap answered: sound (the tap had gone dead)
        /// or silence too (a quiet call; nothing more is done).
        case probeAnswered(heard: Bool)
    }

    private var start: (time: TimeInterval, counts: TapShapeCounts)?
    private var badWindows = 0
    private var badSeconds: TimeInterval = 0
    private var cleanWindows = 0
    private(set) var rebuilds = 0
    private(set) var gaveUp = false
    /// Sound in any window of this capture, any tap.
    private var heardSound = false
    private var silentSeconds: TimeInterval = 0
    private var probedThisSilence = false
    private var probeAt: TimeInterval?

    init() {}

    /// The latest window with sound, and whether it was over `badShare`.
    private var lastSoundWindow: (at: TimeInterval, holed: Bool)?
    /// How long a holed window keeps the tap suspect.
    static let suspectFor: TimeInterval = window * 2

    /// The live tap's latest window with sound had holes, and it is
    /// recent: what the route-flip check reads before it calls a tap that
    /// heard something alive. A bad window followed by a clean or a
    /// middling one, an old one, or one from a tap since replaced is not.
    func suspect(at now: TimeInterval) -> Bool {
        guard let window = lastSoundWindow else { return false }
        return window.holed && now - window.at <= Self.suspectFor
    }

    /// Another tap took over; its counts start at zero. The budget, and
    /// what is known about the silence, stay.
    mutating func tapReplaced() {
        start = nil
        lastSoundWindow = nil
        badWindows = 0
        badSeconds = 0
        cleanWindows = 0
    }

    mutating func note(now: TimeInterval, counts: TapShapeCounts) -> Event? {
        guard let begun = start else {
            start = (now, counts)
            return nil
        }
        let elapsed = now - begun.time
        guard elapsed >= Self.window * 0.8 else { return nil }
        start = (now, counts)
        guard elapsed <= Self.maxWindow, counts.withSound >= begun.counts.withSound,
              counts.holed >= begun.counts.holed, counts.silent >= begun.counts.silent else {
            badWindows = 0
            badSeconds = 0
            silentSeconds = 0
            lastSoundWindow = nil
            return nil
        }
        let sound = counts.withSound - begun.counts.withSound
        guard sound >= Self.minSoundBuffers else {
            // Nothing playing: says nothing about holes, and the run of bad
            // windows doesn't break on a pause in the conversation.
            if let probeAt, now - probeAt >= Self.probeVerdictAfter {
                self.probeAt = nil
                return .probeAnswered(heard: false)
            }
            guard heardSound, counts.silent > begun.counts.silent else { return nil }
            silentSeconds += elapsed
            guard silentSeconds >= Self.lateSilence, !probedThisSilence, probeAt == nil else { return nil }
            probedThisSilence = true
            probeAt = now
            return .silenceProbe(seconds: silentSeconds)
        }
        heardSound = true
        silentSeconds = 0
        probedThisSilence = false
        var answered: Event?
        if probeAt != nil {
            probeAt = nil
            answered = .probeAnswered(heard: true)
        }
        let share = Double(counts.holed - begun.counts.holed) / Double(sound)
        lastSoundWindow = (now, share >= Self.badShare)
        if share >= Self.badShare {
            badWindows += 1
            badSeconds += elapsed
            cleanWindows = 0
        } else if share < Self.cleanShare {
            badWindows = 0
            badSeconds = 0
            cleanWindows += 1
            if (rebuilds > 0 || gaveUp), cleanWindows >= Self.cleanWindowsToRefill {
                rebuilds = 0
                gaveUp = false
                return .refilled
            }
            return answered
        } else {
            return answered
        }
        guard badWindows >= Self.badWindowsToAct, !gaveUp else { return answered }
        let seconds = badSeconds
        badWindows = 0
        badSeconds = 0
        guard rebuilds < Self.maxRebuilds else {
            gaveUp = true
            return .giveUp(share: share, seconds: seconds)
        }
        rebuilds += 1
        // First the device the call plays to: the aggregate then runs on
        // the clock the tapped audio does. Then the preferred host, fresh.
        return .rebuild(host: rebuilds == 1 ? .defaultOutput : .preferred,
                        share: share, seconds: seconds, attempt: rebuilds)
    }
}
