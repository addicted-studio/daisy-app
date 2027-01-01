// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  SegmentRow.swift
//  Daisy
//
//  One line of the live transcript: who spoke, when, the text and, under
//  it, its live translation. The page of a running recording draws it
//  (LiveRecordingView). It lived in ContentView.swift, the window under
//  the menu-bar icon, until that window went (01.01.2027).
//

import SwiftUI

struct SegmentRow: View {
    let segment: TranscriptSegment
    let origin: Date
    /// User's configured display name (Settings → Profile → Your
    /// name). Routed through to `segment.speakerLabel(displayName:)`
    /// so the mic-side badge reads "egor" instead of the generic
    /// "me" fallback. Empty string preserves the legacy "Me" label —
    /// matches behaviour for users who haven't set a name yet.
    let displayName: String
    /// The live translation of this line, shown under it; nil for none.
    var translation: String? = nil

    var body: some View {
        let offset = max(0, segment.startedAt.timeIntervalSince(origin))
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(formatOffset(offset))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
                sourceBadge
            }
            // 2026-05-25 — column width 52 → 72 per Egor's pass. 52pt
            // fit "5:54" timer fine but truncated any 2-word badge
            // ("speaker e", "remote b") to 2 lines, which made the
            // transcript scroll feel inconsistent (some rows tall,
            // some short). 72pt holds "speaker X" / "remote X" on
            // one line at .caption2 weight; the body text column to
            // the right loses 20pt of width which is invisible at
            // typical popover widths (~500pt).
            .frame(width: 72, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(segment.text)
                    .font(.callout)
                    .foregroundStyle(segment.isFinal ? .primary : .secondary)
                    .textSelection(.enabled)
                if !segment.isFinal && !segment.text.isEmpty {
                    Text("…")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if let translation {
                    LiveTranslationLine(text: translation)
                }
            }
        }
    }

    private var sourceBadge: some View {
        // 2026-05-25 — pass `displayName` so the mic badge resolves
        // to the user's configured "Your name" (Settings → Profile)
        // instead of the generic "me" fallback. Egor flagged the
        // bug: he had "Egor" set in Settings but the live transcript
        // still showed "me" on every mic-side segment. Root cause:
        // SegmentRow was calling the no-arg `segment.speakerLabel`
        // overload (which never reads settings). System-audio
        // segments are unaffected — those are remote voices, not
        // the user's.
        Text(segment.speakerLabel(displayName: displayName).lowercased())
            .font(.caption2.weight(.medium))
            .foregroundStyle(sourceColor)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .truncationMode(.tail)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(sourceColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 3))
    }

    private var sourceColor: Color {
        // Daisy-palette tones rather than generic system blue/green —
        // those felt like stock SwiftUI chrome. Microphone = cinnamon
        // accent ("the user, on the mic side"); system audio = the
        // recording-orange we use everywhere else for incoming-active.
        switch segment.source {
        case .microphone:  return .daisyAccent
        case .systemAudio: return .daisyRecording
        }
    }

    private func formatOffset(_ s: TimeInterval) -> String {
        let total = Int(s.rounded())
        let m = total / 60
        let sec = total % 60
        return String(format: "%d:%02d", m, sec)
    }
}

