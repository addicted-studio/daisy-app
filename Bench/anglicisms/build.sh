#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
# Builds `stage` from DaisyCore's own sources into $1 (default: $TMPDIR/anglicisms/stage).
set -euo pipefail
here=${0:A:h}
core=$here/../../Packages/DaisyCore/Sources/DaisyCore
out=${1:-${TMPDIR:-/tmp}/anglicisms/stage}
mkdir -p ${out:h}
swiftc -O -parse-as-library -o $out $core/Vocabulary/{BrandTransliterations,DictationRules,LatinLoanwords,SpokenAbbreviations,SpokenCompounds,SpokenDomains,SpokenMac,SpokenVersions}.swift $core/Dictation/{BloomCandidates,BloomLoanwords}.swift \
  $core/Summary/LanguageDetector.swift $here/stage.swift
echo $out
