#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
#
# Rebuilds Packages/DaisyTinyASR/Frameworks/TinyASR.xcframework: the
# TinyASR speech library (Apache-2.0, github.com/dkaraush/tinyasr) as a
# static library for macOS, arm64 and x86_64, at one pinned commit, with
# Daisy's one patch (phrases.patch: the exact phrase list in the C API).
#
#   scripts/tinyasr/build.sh
#
# Needs Rust with both macOS targets:
#   rustup target add aarch64-apple-darwin x86_64-apple-darwin
# The library has no dependencies and no build script, so the build
# downloads nothing but the sources themselves (without the models).
set -euo pipefail

COMMIT="c2e03f26442ab2e4b9e14c3919a85eede2f86d84"
REPO="https://github.com/dkaraush/tinyasr"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$ROOT/build/tinyasr"
SRC="$WORK/src"
OUT="$ROOT/Packages/DaisyTinyASR/Frameworks/TinyASR.xcframework"

rm -rf "$WORK"
mkdir -p "$SRC"
cd "$SRC"
git init -q
git remote add origin "$REPO"
# Sources only: the repository also carries every model (gigabytes).
git sparse-checkout set --no-cone '/src/' '/include/' '/Cargo.toml' '/LICENSE'
git fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
git checkout -q FETCH_HEAD
git apply "$ROOT/scripts/tinyasr/phrases.patch"

export MACOSX_DEPLOYMENT_TARGET=14.0
for target in aarch64-apple-darwin x86_64-apple-darwin; do
    cargo build --release --features c-api --target "$target" --target-dir "$WORK/target"
done

# The header and its module map sit in a folder of their own: Xcode copies
# every static xcframework's headers into one `include` folder, and two
# `module.modulemap` files at its top are «Multiple commands produce».
mkdir -p "$WORK/universal" "$WORK/headers/CTinyASR"
lipo -create \
    "$WORK/target/aarch64-apple-darwin/release/libtinyasr.a" \
    "$WORK/target/x86_64-apple-darwin/release/libtinyasr.a" \
    -output "$WORK/universal/libtinyasr.a"
strip -S "$WORK/universal/libtinyasr.a"
cp "$SRC/include/tinyasr.h" "$WORK/headers/CTinyASR/tinyasr.h"
cat > "$WORK/headers/CTinyASR/module.modulemap" <<'MAP'
module CTinyASR {
    header "tinyasr.h"
    export *
}
MAP

rm -rf "$OUT"
xcodebuild -create-xcframework \
    -library "$WORK/universal/libtinyasr.a" -headers "$WORK/headers" \
    -output "$OUT"
cp "$SRC/LICENSE" "$ROOT/Packages/DaisyTinyASR/Frameworks/TinyASR-LICENSE.txt"
echo "$COMMIT" > "$ROOT/Packages/DaisyTinyASR/Frameworks/TinyASR-COMMIT.txt"

rm -rf "$WORK"
echo "Built $OUT at $COMMIT"
