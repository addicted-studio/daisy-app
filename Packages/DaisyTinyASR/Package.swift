// swift-tools-version: 6.2
// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
import PackageDescription

// DaisyTinyASR — the «Light» dictation model (31.12.2026): TinyASR
// (Telegram, Apache-2.0, github.com/dkaraush/tinyasr), a 38 MB speech
// model that runs on the processor alone, behind a small Swift type.
//
// The library itself is Rust with no dependencies; Daisy carries it built,
// as a static library for macOS arm64 + x86_64
// (Frameworks/TinyASR.xcframework), so building Daisy needs no Rust.
// `scripts/tinyasr/build.sh` rebuilds it from one pinned commit
// (Frameworks/TinyASR-COMMIT.txt) with Daisy's one patch.
//
// Its own package, not a DaisyCore target: DaisyCore is shared with the
// iPhone and the watch, and this binary has macOS slices only.
let package = Package(
    name: "DaisyTinyASR",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DaisyTinyASR", targets: ["DaisyTinyASR"]),
    ],
    targets: [
        .binaryTarget(name: "CTinyASR", path: "Frameworks/TinyASR.xcframework"),
        .target(
            name: "DaisyTinyASR",
            dependencies: ["CTinyASR"],
            swiftSettings: [
                .enableUpcomingFeature("MemberImportVisibility"),
            ]
        ),
        .testTarget(
            name: "DaisyTinyASRTests",
            dependencies: ["DaisyTinyASR"]
        ),
    ]
)
