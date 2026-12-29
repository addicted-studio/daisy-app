// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SpectrumAnalyzer.swift
//  Daisy
//
//  Reduces a rolling window of mono PCM samples into 6 normalized
//  spectrum bands using a Hann-windowed 2048-point FFT (vDSP).
//
//  Tuned for the daisy widget — not scientific analysis:
//    • Voice-friendly Hz band edges (80, 160, 320, 640, 1280, 2560, 5120)
//    • Power within each band, whatever its width
//    • A scale that follows the voice: 1 is how loud this voice gets on
//      this microphone, not a fixed number of decibels (see `Scale`)
//    • A gate on the voice as a whole, held against the room's own noise
//    • Asymmetric attack/decay smoothing for "petals bloom and settle"
//    • Pre-allocated working buffers (no allocations per call)
//    • Lock around mutable state — `reset()` is safe to call from any
//      thread while `bands(…)` is mid-flight on the audio render thread
//

import Foundation
import Accelerate
import os.lock

final class SpectrumAnalyzer: @unchecked Sendable {
    static let bandCount = 6
    private static let log2n = 11
    private static let fftN = 1 << log2n  // 2048 — ~23 Hz/bin at 48 kHz

    /// Hz edges separating the 6 bands. Concentrated on the vocal range
    /// (fundamental ~80-300 Hz, formants ~500-3500 Hz). Treble band ends
    /// at 5.12 kHz — anything higher is sibilance / noise.
    private static let bandEdgesHz: [Float] = [80, 160, 320, 640, 1280, 2560, 5120]

    /// `nil` when vDSP FFT setup fails (allocation failure). `bands(from:)`
    /// then degrades gracefully — no crash, the spectrum just stops
    /// updating and the smoothed values stay where they are.
    private let fft: vDSP.FFT<DSPSplitComplex>?
    private let window: [Float]

    // Pre-allocated working buffers — no per-call heap allocation.
    /// Rolling history of the most-recent `fftN` mono samples. PERSISTS
    /// across calls — it's the FFT window itself, not per-call scratch.
    /// See `bands(from:)` step 1 for why a single callback buffer isn't
    /// enough under CoreAudio's small IO slices.
    private var history:    [Float]
    private var windowed:   [Float]
    private var realIn:     [Float]
    private var imagIn:     [Float]
    private var realOut:    [Float]
    private var imagOut:    [Float]
    private var magnitudes: [Float]

    /// Smoothed band values (carry over between calls). Asymmetric
    /// attack/decay so petals snap up but glide down.
    private var smoothed: [Float] = Array(repeating: 0, count: bandCount)
    private let attack: Float = 0.55
    private let decay:  Float = 0.32

    /// How the petals are scaled to the voice.
    ///
    /// Until 29.12.2026 a band read 0 at −55 dBFS and 1 at −20 dBFS, fixed,
    /// «tuned for typical mic input where conversational speech peaks
    /// around −25 to −20». Nothing holds a microphone to that: on Egor's
    /// MacBook Air (built-in mic, input volume 28 of 100) every dictation
    /// kept in his folders peaks near −36 dBFS, so the bands spent their
    /// life in the bottom quarter of the scale — two side pairs of petals
    /// moved 8% of their length and the other four not at all, however
    /// loudly he spoke («лепестки фактически не двигаются»). The earlier
    /// answers to the same complaint (24.09 a longer swing, 09.10 a gain
    /// of 1.3) multiplied what was left of the signal and kept the fixed
    /// scale, so it came back with the next quiet microphone.
    ///
    /// A band was also the mean power of its FFT bins, which costs a wide
    /// band 10·log₁₀ of its width: the same sound read 14 dB lower at
    /// 2.5–5 kHz than at 80–160 Hz, on top of the natural tilt of speech.
    /// The petals of the upper bands had no chance at any volume.
    ///
    /// Now the scale is measured, not assumed:
    ///   • `reference` follows the loudest the whole voice has been
    ///     lately — up at once, down by `referenceFall` a second — and
    ///     never sits closer to the room's noise than `referenceAboveNoise`;
    ///   • each band keeps its own reference the same way while the voice
    ///     sounds, within `bandBelowVoice` of the whole, so a band this
    ///     voice is weak in still uses its petal's full length;
    ///   • the room's noise is the quietest the input has been over the
    ///     last few seconds;
    ///   • nothing moves until the input stands out of that noise and is
    ///     within reach of the voice (`gateAboveNoise`,
    ///     `gateBelowReference`): the room alone leaves the flower at rest,
    ///     in every band.
    /// What the voice taught the scale outlives `reset()`, so the next
    /// recording starts where this one ended.
    ///
    /// Numbers set on Egor's dictations of 25–29.12 (−42 dBFS RMS): on
    /// speech a petal's amplitude now runs 0.5 / 0.7 / 0.85 (10th, 50th,
    /// 90th percentile) where the fixed scale gave 0.12 / 0.12 / 0.29,
    /// and the same recording made 14 dB louder or 10 dB quieter reads
    /// the same.
    private enum Scale {
        /// A band this far under its reference reads 0.
        static let range: Float = 20
        /// A band has to pass its reference by this much to read 1: the
        /// reference is where the voice peaks, and peaks should look like
        /// peaks, not like a ceiling the petals lean on.
        static let headroom: Float = 8
        /// Where the references start before any voice was heard (dBFS).
        static let startReference: Float = -36
        static let startNoise: Float = -62
        /// How far under the whole voice each band starts: speech on a
        /// laptop microphone. Each band then finds its own.
        static let startBandBelowVoice: [Float] = [8, 4, 2, 8, 9, 14]
        static let quietestReference: Float = -58
        static let referenceAboveNoise: Float = 18
        /// dB a second.
        static let referenceFall: Float = 2
        /// Share of the way up a second: a peak is taken in ~70 ms.
        static let referenceRise: Float = 15
        static let bandBelowVoice: Float = 20
        static let gateAboveNoise: Float = 8
        static let gateBelowReference: Float = 22
        static let gateHysteresis: Float = 4
        /// The input level is smoothed this fast before its minimum is
        /// taken, so one dip between two samples is not «the room».
        static let levelFollow: Float = 15
        /// The noise is the minimum over the last one to two of these (s).
        static let noiseWindow: Float = 2
        /// Under this the device gave nothing at all (padding, a muted
        /// input): not a room to learn the noise from.
        static let digitalSilence: Float = -90
    }

    private var reference: Float = Scale.startReference
    private var bandReference: [Float] = Scale.startBandBelowVoice.map { Scale.startReference - $0 }
    private var noise: Float = Scale.startNoise
    private var level: Float = Scale.startNoise
    private var windowLow: Float = Scale.startNoise
    private var previousLow: Float = Scale.startNoise
    private var windowAge: Float = 0
    /// Samples appended since the last `bands` — the time that passed.
    private var pendingSamples = 0
    private var gateIsOpen: Bool = false
    /// What a recording's voice looked like to the scale, for the log.
    private var heardTicks = 0
    private var voiceTicks = 0

    /// One line for the log when a recording stops: the level the voice
    /// came in at, the room's noise, and how much of the time the petals
    /// had a voice to follow.
    var scaleDescription: String {
        lock.lock()
        defer { lock.unlock() }
        let share = heardTicks > 0 ? Int((100 * Double(voiceTicks) / Double(heardTicks)).rounded()) : 0
        return String(format: "voice reference %.0f dBFS, room noise %.0f dBFS, voice heard %d%% of the time", reference, noise, share)
    }

    /// Locks all mutable state for safe cross-thread `reset()`.
    private let lock = OSAllocatedUnfairLock()

    init() {
        let n = Self.fftN
        let half = n / 2
        fft = vDSP.FFT(
            log2n: vDSP_Length(Self.log2n),
            radix: .radix2,
            ofType: DSPSplitComplex.self
        )
        window = vDSP.window(
            ofType: Float.self,
            usingSequence: .hanningDenormalized,
            count: n,
            isHalfWindow: false
        )
        history    = Array(repeating: 0, count: n)
        windowed   = Array(repeating: 0, count: n)
        realIn     = Array(repeating: 0, count: half)
        imagIn     = Array(repeating: 0, count: half)
        realOut    = Array(repeating: 0, count: half)
        imagOut    = Array(repeating: 0, count: half)
        magnitudes = Array(repeating: 0, count: half)
    }

    /// Take samples into the rolling window without computing anything.
    /// Every buffer of a recording goes through here; `bands(sampleRate:)`
    /// is then called at the widget's cadence. (Until 29.12.2026 only the
    /// buffer that happened to arrive at that cadence was kept — one in
    /// three — so the window was three slices cut from different moments
    /// and glued together, and every seam rang across all the bands.)
    func append(_ samples: UnsafeBufferPointer<Float>) {
        lock.lock()
        defer { lock.unlock() }
        appendLocked(samples)
    }

    /// Spectrum bands of the window as it stands. Returns `bandCount`
    /// floats in 0…1.
    func bands(sampleRate: Double) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return bandsLocked(sampleRate: sampleRate)
    }

    /// `append` and `bands(sampleRate:)` in one call.
    ///
    /// **Takes `UnsafeBufferPointer<Float>` directly** so the audio
    /// thread doesn't allocate an intermediate Swift Array per buffer.
    /// The buffer's backing memory is borrowed for the duration of this
    /// call only — we copy what we need into our pre-allocated rolling
    /// `history` window immediately.
    func bands(from samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        appendLocked(samples)
        return bandsLocked(sampleRate: sampleRate)
    }

    private func appendLocked(_ samples: UnsafeBufferPointer<Float>) {
        let n = Self.fftN
        // The FFT runs on the most-recent `n` samples, NOT just one
        // callback's buffer. CoreAudio (AUHAL) hands us small IO slices —
        // typically 512 frames. A lone 512-sample slice zero-padded to
        // 2048 lands under the RISING edge of the Hann window (near-zero
        // weights) → magnitudes collapse → the widget petals sit frozen
        // at baseline. A rolling window fixes this for ANY IO buffer
        // size; a buffer ≥ n just takes the trailing n.
        let total = samples.count
        if total >= n {
            let srcStart = total - n
            for i in 0..<n { history[i] = samples[srcStart + i] }
        } else if total > 0 {
            // Slide the window left by `total` (drop the oldest), then
            // append the new samples at the tail. Forward copy is safe:
            // each read index (i + total) is always ahead of its write (i).
            let keep = n - total
            for i in 0..<keep { history[i] = history[i + total] }
            for i in 0..<total { history[keep + i] = samples[i] }
        }
        pendingSamples += total
    }

    private func bandsLocked(sampleRate: Double) -> [Float] {
        // FFT setup failed at init — degrade gracefully: return the
        // current smoothed values instead of crashing. The widget
        // petals simply don't animate.
        guard let fft else { return smoothed }

        let n = Self.fftN
        let half = n / 2

        // 1. The time since the last call, from the samples that came in.
        //    The scale's rates are per second, whatever the caller's pace.
        let heardSomethingNew = pendingSamples > 0
        let dt = Float(min(0.1, max(1.0 / 120.0, Double(pendingSamples) / sampleRate)))
        pendingSamples = 0

        // 2. Hann window over the rolling history.
        vDSP.multiply(history, window, result: &windowed)

        // 3. Pack windowed reals into split-complex form.
        windowed.withUnsafeBufferPointer { winPtr in
            // baseAddress is non-nil for these fixed-size, non-empty
            // buffers; guard instead of force-unwrapping so an
            // impossible nil skips the FFT pass rather than crashing.
            guard let winBase = winPtr.baseAddress else { return }
            winBase.withMemoryRebound(to: DSPComplex.self, capacity: half) { cplxPtr in
                realIn.withUnsafeMutableBufferPointer { rp in
                    imagIn.withUnsafeMutableBufferPointer { ip in
                        guard let realBase = rp.baseAddress,
                              let imagBase = ip.baseAddress else { return }
                        var split = DSPSplitComplex(realp: realBase, imagp: imagBase)
                        vDSP_ctoz(cplxPtr, 2, &split, 1, vDSP_Length(half))
                    }
                }
            }
        }

        // 4. Forward FFT.
        realIn.withUnsafeMutableBufferPointer { realInPtr in
            imagIn.withUnsafeMutableBufferPointer { imagInPtr in
                realOut.withUnsafeMutableBufferPointer { realOutPtr in
                    imagOut.withUnsafeMutableBufferPointer { imagOutPtr in
                        guard let realInBase  = realInPtr.baseAddress,
                              let imagInBase  = imagInPtr.baseAddress,
                              let realOutBase = realOutPtr.baseAddress,
                              let imagOutBase = imagOutPtr.baseAddress else { return }
                        let inSplit = DSPSplitComplex(
                            realp: realInBase,
                            imagp: imagInBase
                        )
                        var outSplit = DSPSplitComplex(
                            realp: realOutBase,
                            imagp: imagOutBase
                        )
                        fft.forward(input: inSplit, output: &outSplit)
                    }
                }
            }
        }

        // 5. Magnitudes. In Apple's real-FFT packing, realOut[0] = DC
        //    and imagOut[0] = Nyquist (the imaginary slot of bin 0 is
        //    reused for the highest real bin). Handle DC specially; we
        //    don't use Nyquist for any voice band.
        let scale = 2.0 / Float(n)
        magnitudes[0] = abs(realOut[0]) * scale
        for i in 1..<half {
            let r = realOut[i]
            let im = imagOut[i]
            magnitudes[i] = sqrt(r * r + im * im) * scale
        }

        // 6. Power within each voice-tuned Hz band, in dBFS. A Hann
        //    window spreads one tone over three bins whose squares add up
        //    to 1.5 of its own: divide that back out, so a full-scale
        //    sine reads 0 dB in whichever band it falls.
        let binHz = Float(sampleRate) / Float(n)
        var raw = [Float](repeating: 0, count: Self.bandCount)
        var db = [Float](repeating: -120, count: Self.bandCount)
        var totalPower: Float = 0
        for b in 0..<Self.bandCount {
            let loHz = Self.bandEdgesHz[b]
            let hiHz = Self.bandEdgesHz[b + 1]
            let loBin = max(1, Int(loHz / binHz))
            let hiBin = min(half - 1, Int(hiHz / binHz))
            guard hiBin >= loBin else { continue }
            var sumSq: Float = 0
            for i in loBin...hiBin {
                let v = magnitudes[i]
                sumSq += v * v
            }
            let power = sumSq / 1.5
            totalPower += power
            db[b] = 10 * log10(power + 1e-12)
        }
        let total = 10 * log10(totalPower + 1e-12)
        let heard = heardSomethingNew && total > Scale.digitalSilence

        // 7. The room's noise and the voice's reference (see `Scale`).
        if heard {
            level += (total - level) * min(1, dt * Scale.levelFollow)
            windowLow = min(windowLow, level)
            windowAge += dt
            if windowAge >= Scale.noiseWindow {
                previousLow = windowLow
                windowLow = level
                windowAge = 0
            }
            noise = min(windowLow, previousLow)

            if total > reference {
                reference += (total - reference) * min(1, dt * Scale.referenceRise)
            } else {
                reference -= Scale.referenceFall * dt
            }
            reference = max(reference, Scale.quietestReference, noise + Scale.referenceAboveNoise)
        }

        // 8. The gate, on the voice as a whole, with hysteresis so a
        //    syllable's tail doesn't chatter. Closed, every band is 0 and
        //    the decay envelope pulls the petals back to rest.
        let opensAt = max(noise + Scale.gateAboveNoise, reference - Scale.gateBelowReference)
        if gateIsOpen {
            if total < opensAt - Scale.gateHysteresis { gateIsOpen = false }
        } else {
            if total > opensAt { gateIsOpen = true }
        }
        if heard {
            heardTicks += 1
            if gateIsOpen { voiceTicks += 1 }
        }

        for b in 0..<Self.bandCount {
            if gateIsOpen && heard {
                if db[b] > bandReference[b] {
                    bandReference[b] += (db[b] - bandReference[b]) * min(1, dt * Scale.referenceRise)
                } else {
                    bandReference[b] -= Scale.referenceFall * dt
                }
            }
            bandReference[b] = min(reference, max(reference - Scale.bandBelowVoice, bandReference[b]))
            guard gateIsOpen else { continue }
            let lo = bandReference[b] - Scale.range
            raw[b] = max(0, min(1, (db[b] - lo) / (Scale.range + Scale.headroom)))
        }

        // 9. Asymmetric smoothing.
        for i in 0..<Self.bandCount {
            let prev = smoothed[i]
            let next = raw[i]
            let coef = next > prev ? attack : decay
            smoothed[i] = prev + (next - prev) * coef
        }
        return smoothed
    }

    /// A new recording: an empty window and petals at rest. The scale
    /// keeps what the last voice taught it (see `Scale`).
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        // Clear the rolling window too so a new recording doesn't FFT the
        // tail of the previous one for the first few frames.
        for i in 0..<Self.fftN { history[i] = 0 }
        for i in 0..<Self.bandCount {
            smoothed[i] = 0
        }
        pendingSamples = 0
        gateIsOpen = false
        heardTicks = 0
        voiceTicks = 0
    }
}
