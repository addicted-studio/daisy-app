// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SoundEffectsTests.swift
//  DaisyTests
//
//  Daisy's own cues ship inside the app: «Капля» (31.10) for a meeting's
//  finish, and Egor's sounds for the start and for text sent (02.12).
//

import Foundation
import Testing
@testable import Daisy

struct SoundEffectsTests {
    @Test("Daisy's own cues are in the app bundle", arguments: ["DaisyRecordStart", "DaisyTextSent", "DaisyDropDone"])
    func bundled(name: String) {
        let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds")
            ?? Bundle.main.url(forResource: name, withExtension: "wav")
        #expect(url != nil)
    }

    @Test("Every cue loads from the bundle and plays below full volume except the drop")
    @MainActor func cuesLoad() {
        #expect(SoundEffects.recordStart.sound != nil)
        #expect(SoundEffects.textSent.sound != nil)
        #expect(SoundEffects.dropDone.sound != nil)
        #expect(SoundEffects.recordStart.volume < 0.3)
        #expect(SoundEffects.textSent.volume < 0.3)
        #expect(SoundEffects.dropDone.volume == 1.0)
    }
}
