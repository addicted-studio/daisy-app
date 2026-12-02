// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SoundEffects.swift
//  Daisy
//
//  Tiny audio cues for recording lifecycle events. Daisy's own sounds
//  (bundled WAVs in Resources/Sounds) for the start of a meeting or a
//  dictation, for dictated text landing and for a meeting's finish;
//  macOS built-in `NSSound`-named system sounds for the rest
//  (`/System/Library/Sounds/`, the same names since the System 7 era).
//
//  History: `Tink` once signalled "armed" for meeting starts but read as
//  a system-edge ping (volume max, unhandled key), so every hotkey tap
//  felt like a mis-press; `Purr` replaced it, then «Капля» replaced Purr
//  (dictation 31.10, meetings 01.11). Voice notes keep `Pop` so quick
//  taps stay audibly distinct from the longer recording modes.
//
//  Selection (2026-05-31 — pared back after the 4-lens A/V review;
//  02.12.2026 Egor's own sounds for start and for text sent: «мягкий
//  воздух без ударов», 48 kHz mono, replacing the drop on those two):
//   • Start (meeting)    → DaisyRecordStart.wav — since 02.12, was «Капля»
//   • Start (voice note) → "Pop"    — soft accent, neutral
//   • Start (dictation)  → DaisyRecordStart.wav — since 02.12, was «Капля»
//   • Dictation inserted → DaisyTextSent.wav    — since 02.12, was «Капля»
//   • Finished           → «Капля» (DaisyDropDone.wav) — since 01.11, was
//                                     "Glass"; fired the instant `.finished`
//                                     lands so it syncs with the widget's
//                                     celebration pop
//   • Failed             → "Sosumi" — distinct, gentle "something's wrong"
//
//  Pause / Resume cues were REMOVED: they fired mid-capture (the worst
//  leak window — on built-in speakers the loopback records them, and on
//  macOS 26 self-exclusion is off), and the widget colour already carries
//  the state (gray ↔ orange). The old Stop-click cue was likewise dropped —
//  it fired BEFORE capture stopped (tailing the recording) and before any
//  work finished; the "done" signal now lives on `.finished`.
//  `playPause` / `playResume` / `playStop` are kept below, unused, for
//  reference / quick revert.
//
//  ⚠️ KNOWN GAPS (dev / design): the Start cue can still be captured on
//  macOS 26 until the SystemAudioCapture self-exclusion split is restored.
//  Pop and Sosumi are still system placeholders; the error cue would want
//  a drop of its own. See the 2026-05-31 review note.
//
//  Volume (system sounds): each NSSound starts at 1.0; we set 0.4 to keep cues
//  noticeable but not jarring. Recording-app sounds that boom
//  through office speakers are a usability hazard.
//
//  All entry points respect `AppSettings.recordingSoundsEnabled`
//  via the call sites in `RecordingSession`; this file just
//  plays — it doesn't gate.
//

import AppKit

@MainActor
enum SoundEffects {
    static func playStart(for mode: RecordingSession.RecordingMode = .meeting) {
        switch mode {
        case .meeting:   recordStart.play()
        case .voiceNote: play(named: "Pop")
        case .dictation: recordStart.play()
        }
    }

    /// Dictation's text landed in the field (pasted, typed or inserted).
    static func playDictationDone() { textSent.play() }

    /// One of Daisy's own bundled cues and the volume it plays at.
    struct Cue {
        let sound: NSSound?
        let volume: Float

        @MainActor func play() {
            guard let sound else { return }
            sound.stop()
            sound.volume = volume
            sound.play()
        }
    }

    // Egor's sounds of 02.12.2026 (~/Downloads/daisy-sounds, «мягкий
    // воздух без ударов»): mastered about 15 dB louder than «Капля»
    // (RMS -18.4 and -19.0 dBFS against -33.5 and -32.6), which Egor
    // approved on 31.10 as «вообще слегка заметный». Played at the drop's
    // loudness so a meeting's start doesn't boom through office speakers
    // and leaks into the recording no more than the drop did; raise the
    // volume here, not in the files. Loaded once.
    // Later on 02.12 Egor swapped them («которые сейчас при отправке
    // поставим при старте»), so his daisy-record-start is DaisyTextSent.wav.
    //
    // 03.12: the start then made no sound on a MacBook's speakers. That
    // file was almost all sub-bass (centroid 63 Hz, nothing above 300 Hz),
    // which laptop speakers don't reproduce, and its volume had been matched
    // by RMS, which the bass dominates. The start is now Egor's
    // «WHSH-fast_woosh» (ElevenLabs, 03.12) played backwards, so it swells
    // and opens instead of fading (Egor: «инверсия… для раскрытия»),
    // mastered by scripts/sounds/master_cue.py --reverse: trimmed to
    // 0.34 s, rolled off below 100 Hz (gentle 2nd order), and its loudness
    // above 200 Hz (what laptop speakers play, LUFS) matched to the
    // text-sent cue's. So both play at
    // the same volume and sound about equally loud on a MacBook; in
    // headphones the text-sent cue, mostly bass, is about 4 dB louder.
    static let recordStart = Cue(sound: bundledSound("DaisyRecordStart"), volume: 0.18)
    static let textSent = Cue(sound: bundledSound("DaisyTextSent"), volume: 0.18)

    // «Капля» (31.10, Egor: «маленький, тонкий, приятный, вообще слегка
    // заметный»), generated by scripts/sounds/drop.py: a water drop, quiet
    // in the file itself (peak ≈ -17 dBFS), so it plays at full volume.
    // Kept for a meeting's finish.
    static let dropDone = Cue(sound: bundledSound("DaisyDropDone"), volume: 1.0)

    static func bundledSound(_ name: String) -> NSSound? {
        let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds")
            ?? Bundle.main.url(forResource: name, withExtension: "wav")
        return url.flatMap { NSSound(contentsOf: $0, byReference: true) }
    }

    static func playPause()   { play(named: "Pop") }
    static func playResume()  { play(named: "Purr", fallback: "Pop") }
    static func playStop()    { play(named: "Glass") }

    /// Played the instant the session lands in `.finished` (transcript
    /// ready, user unblocked) — lands with the widget's celebration pop.
    /// This is the real "done", replacing the old stop-click cue that
    /// fired before any work finished AND could tail into the recording.
    static func playFinished() { dropDone.play() }

    /// Played when a recording fails / is lost. Distinct from the success
    /// cues so "something went wrong" is unmistakable, but not alarming.
    /// (Provisional system sound — a bespoke error tone is the real fix.)
    static func playError()    { play(named: "Sosumi", fallback: "Funk") }

    private static func play(named name: String, fallback: String? = nil) {
        // `NSSound(named:)` returns nil for unknown names — keep
        // the silent fallback rather than crashing if Apple ever
        // renames a system sound. `Purr` isn't on every macOS 14
        // build, hence its `fallback` ("Pop").
        if let sound = NSSound(named: name) {
            sound.volume = 0.4
            sound.play()
            return
        }
        if let fallback, let sound = NSSound(named: fallback) {
            sound.volume = 0.4
            sound.play()
        }
    }
}
