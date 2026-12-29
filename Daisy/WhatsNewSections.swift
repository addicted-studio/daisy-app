// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  WhatsNewSections.swift
//  Daisy
//
//  «What's New» for the release that moves the sections (Egor 29.12: «в
//  анбординг сделать опять вот что нового и анимации показать, что куда
//  переехало»). Two scenes, each one move:
//    - Library takes the name Recordings, in the top bar where it stands;
//    - the dictionary leaves Dictations for My style, where it is first,
//      and the history stays where it was.
//
//  Unlike the scenes before them these carry words: a move between
//  sections says nothing without the sections' names. Only what the
//  heading asserts is named; the rest stays bars.
//

import SwiftUI

private func name(_ key: WhatsNewPagesCopy.Key) -> String { WhatsNewPagesCopy.text(key) }

// MARK: - Library is Recordings

/// The main window: in the top bar the second section's name changes
/// while the list under it stays as it was.
struct WhatsNewRecordsScene: View {
    /// False: it stands still (the tests' pictures, Reduce Motion).
    let plays: Bool
    /// Standing still: after the change, or before it.
    var stillMoved = true
    @State private var renamed = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool { plays && !reduceMotion }
    private var isRenamed: Bool { moves ? renamed : stillMoved }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.daisyTextPrimary.opacity(0.1))
                            .frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 7) {
                            whatsNewBar(width: [190, 150, 210][row], opacity: 0.3)
                            whatsNewBar(width: [110, 128, 90][row], opacity: 0.12)
                        }
                        Spacer(minLength: 0)
                        whatsNewBar(width: 34, opacity: 0.12)
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    if row < 2 { Divider().padding(.leading, 56) }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(width: 480, height: 196)
        .whatsNewCard()
        .whatsNewScenePanel()
        .task(id: moves) {
            guard moves else { return }
            while !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.3)) { renamed = false }
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.spring(duration: 0.5, bounce: 0.3)) { renamed = true }
                try? await Task.sleep(for: .seconds(2.8))
            }
        }
    }

    private var topBar: some View {
        ZStack {
            HStack(spacing: 3) {
                pill(name(.nameHome))
                Text(name(isRenamed ? .nameRecordings : .nameLibrary))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.daisyBgPrimary)
                    .fixedSize()
                    .id(isRenamed)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)))
                    .padding(.horizontal, 10)
                    .frame(height: 18)
                    .background(Capsule().fill(isRenamed ? Color.daisyAccent : Color.daisyTextPrimary.opacity(0.85)))
                    .clipShape(Capsule())
                pill(name(.nameDictations))
                pill(name(.nameMyStyle))
            }
            .padding(3)
            .background(Capsule().fill(Color.daisyBgElevated))
            .overlay(Capsule().strokeBorder(Color.daisyDivider, lineWidth: 0.5))
            HStack(spacing: 8) {
                Capsule().fill(Color.daisyTextPrimary.opacity(0.85)).frame(width: 38, height: 16)
                Spacer(minLength: 0)
                Circle().fill(Color.daisyTextPrimary.opacity(0.18)).frame(width: 16, height: 16)
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 38)
    }

    private func pill(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.daisyTextSecondary)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 18)
    }
}

// MARK: - The dictionary is in My style

/// Two sections side by side: the vocabulary's tab leaves Dictations,
/// where the recent dictations stay, and lands first in My style.
struct WhatsNewDictionaryScene: View {
    let plays: Bool
    var stillMoved = true
    @State private var moved = true
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moves: Bool { plays && !reduceMotion }
    private var isMoved: Bool { moves ? moved : stillMoved }
    private static let chip = CGSize(width: 82, height: 22)

    var body: some View {
        HStack(spacing: 14) {
            // Dictations had two tabs; now it is the one list, under
            // the heading the page gives it.
            section(name(.nameDictations), lines: [150, 172]) {
                // Where the vocabulary was: its outline stays behind.
                Capsule()
                    .strokeBorder(Color.daisyTextSecondary.opacity(isMoved ? 0.6 : 0),
                                  style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: Self.chip.width, height: Self.chip.height)
                    .matchedGeometryEffect(id: false, in: space)
            } heading: {
                Text(name(.nameRecent))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.daisyTextSecondary)
                    .fixedSize()
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.daisyTextSecondary)
                .offset(x: moves && !isMoved ? -4 : 0)
            section(name(.nameMyStyle), lines: [168, 140, 156]) {
                // Room opens at the front for it.
                Color.clear
                    .frame(width: Self.chip.width, height: Self.chip.height)
                    .matchedGeometryEffect(id: true, in: space)
                    .frame(width: isMoved ? Self.chip.width + 6 : 0, alignment: .leading)
                tab(name(.nameVoice))
                    .padding(.trailing, 6)
                blankTab(width: 52)
            } heading: {
                EmptyView()
            }
        }
        .whatsNewScenePanel()
        // Over both cards, so neither clips it on the way across.
        .overlay {
            Text(name(.nameDictionary))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.daisyBgPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(width: Self.chip.width, height: Self.chip.height)
                .background(Capsule().fill(Color.daisyAccent))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                .matchedGeometryEffect(id: isMoved, in: space, properties: .position, isSource: false)
        }
        .task(id: moves) {
            guard moves else { return }
            while !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.35)) { moved = false }
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.spring(duration: 0.7, bounce: 0.25)) { moved = true }
                try? await Task.sleep(for: .seconds(2.8))
            }
        }
    }

    private func section(_ title: String, lines: [CGFloat], @ViewBuilder tabs: () -> some View,
                         @ViewBuilder heading: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.daisyBgPrimary)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 18)
                .background(Capsule().fill(Color.daisyTextPrimary.opacity(0.85)))
            HStack(spacing: 0) { tabs() }
            heading()
            VStack(alignment: .leading, spacing: 9) {
                ForEach(lines.indices, id: \.self) { whatsNewBar(width: lines[$0], opacity: 0.18) }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: 240, height: 168, alignment: .topLeading)
        .whatsNewCard(radius: 12)
    }

    private func tab(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Color.daisyTextPrimary)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: Self.chip.height)
            .background(Capsule().fill(Color.daisyTextPrimary.opacity(0.1)))
    }

    private func blankTab(width: CGFloat) -> some View {
        Capsule().fill(Color.daisyTextPrimary.opacity(0.1))
            .frame(width: width, height: Self.chip.height)
            .overlay(whatsNewBar(width: width - 22, opacity: 0.25, height: 5))
    }
}
