// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  RecordCapsule.swift
//  Daisy
//
//  The record button of the main window's top bar (MainTopBar.swift).
//  Until 27.12.2026 it was a wide capsule in the sidebar; now it hugs its
//  content, 34 pt high, at the right end of the bar. The colour does the
//  talking — charcoal while idle, orange the moment a microphone is live.
//
//  States:
//   • idle / finished / failed → charcoal capsule, "Record" + hotkey chip
//   • recording                → orange capsule, "Pause · 01:23", all white
//   • paused                   → grey capsule, "Resume · 01:23"
//   • preparing/stopping       → dimmed capsule with hourglass
//   • summarizing              → dimmed capsule with sparkles
//
//  Stop & save and Stop & discard sit next to it in the bar, not in it.
//

import SwiftUI

// `DaisyCapsuleMetrics` lives in the shared DaisyDesign package (E-1).

struct RecordCapsule: View {
    let status: RecordingSession.Status
    let elapsed: TimeInterval
    /// The global record hotkey as text, nil when there is none.
    let hotkeyLabel: String?
    /// False in a narrow window: a round button with the glyph alone —
    /// and, while a recording runs, the glyph and the timer.
    var showsWords = true
    let action: () -> Void

    private var isCapturing: Bool { status == .recording || status == .paused }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 16)
                if showsWords {
                    Text(label)
                        .font(DaisyCapsuleMetrics.font)
                        .lineLimit(1)
                        .fixedSize()
                }
                if isCapturing {
                    Text(Self.formatTime(elapsed))
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .monospacedDigit()
                        .fixedSize()
                } else if showsWords, let hotkeyLabel {
                    // Idle: the global record hotkey as a chip, so the
                    // shortcut is discoverable in the main window too.
                    Text(hotkeyLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                        .fixedSize()
                }
            }
            // White on every fill, the recording orange included (Egor,
            // 27.12.2026): glyph, word and timer.
            .foregroundStyle(Color.white)
            .padding(.horizontal, showsWords || isCapturing ? 14 : 0)
            .frame(minWidth: TopBarMetrics.controlHeight)
            .frame(height: TopBarMetrics.controlHeight)
            .background(
                Capsule(style: .continuous)
                    .fill(fill)
                    // Hover sits INSIDE the background, on top of the
                    // capsule's own fill: tinting over the label would
                    // wash out the glyph and the timer instead of
                    // lighting the button. White ink, not `.primary`:
                    // this capsule is dark in BOTH colour schemes.
                    // Disabled means nothing will happen on click, so
                    // nothing lights.
                    .daisyHover(
                        Capsule(style: .continuous),
                        isEnabled: !isDisabled,
                        ink: .white
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
            )
            .contentShape(Capsule(style: .continuous))
            .animation(.easeInOut(duration: 0.18), value: status)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.space, modifiers: [])
        .disabled(isDisabled)
        .help(helpText)
        .accessibilityLabel(Text(label))
    }

    // MARK: - Style per state

    var icon: String {
        switch status {
        case .recording:                              return "pause.fill"
        case .paused:                                  return "play.fill"
        // Summarizing = sparkles (the AI step), matching the popover
        // record button; preparing/stopping stay the neutral hourglass.
        case .summarizing:                             return "sparkles"
        case .preparing, .stopping:                    return "hourglass"
        default:                                       return "record.circle"
        }
    }

    var label: String {
        // "Record", not "Start": the verb used everywhere else in the
        // app. The recording-state labels (Pause / Resume) stay as
        // standard media verbs once a session is in flight.
        switch status {
        case .recording:    return String(localized: "Pause")
        case .paused:       return String(localized: "Resume")
        case .preparing:    return String(localized: "Preparing…")
        case .stopping:     return String(localized: "Stopping…")
        case .summarizing:  return String(localized: "Summarizing…")
        case .finished:     return String(localized: "Record")
        case .failed:       return String(localized: "Try again")
        case .idle:         return String(localized: "Record")
        }
    }

    private var fill: Color {
        switch status {
        // Colour signals the state the user is currently in. Orange is a
        // literal live-microphone signal; paused stays neutral.
        case .recording:                              return .daisyRecording
        case .paused:                                  return .daisyPaused
        case .preparing, .stopping, .summarizing:     return Color.gray.opacity(0.40)
        case .failed:                                  return .daisyError
        // Idle / finished Start is charcoal; orange begins only when the
        // microphone is actually live.
        default:                                       return .daisyRecordIdle
        }
    }

    var isDisabled: Bool {
        switch status {
        case .preparing, .stopping, .summarizing:     return true
        default:                                       return false
        }
    }

    var helpText: String {
        switch status {
        case .recording:    return String(localized: "Pause (Space)")
        case .paused:       return String(localized: "Resume (Space)")
        case .idle:         return String(localized: "Start a new recording (Space)")
        case .finished:     return String(localized: "Record again (Space)")
        case .failed:       return String(localized: "Try recording again")
        default:            return ""
        }
    }

    static func formatTime(_ s: TimeInterval) -> String {
        let total = Int(s.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let sec = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }
}
