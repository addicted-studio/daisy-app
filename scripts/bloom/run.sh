#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
#
# Bloom bench: corpus phrases → macOS voice → Parakeet v3 → Daisy's built-in rules → score.
#   zsh scripts/bloom/run.sh [path/to/fluidaudiocli]
# fluidaudiocli: `swift build -c release --product fluidaudiocli` in a FluidAudio checkout at the
# revision Daisy pins (Packages/DaisyCore/.build/checkouts/FluidAudio). Work files go to $TMPDIR/bloom.
set -euo pipefail
here=${0:A:h}
cli=${1:-$here/../../Packages/DaisyCore/.build/checkouts/FluidAudio/.build/release/fluidaudiocli}
voice=${BLOOM_VOICE:-Milena}
work=${TMPDIR:-/tmp}/bloom; mkdir -p $work/wav
vocab=$here/../../Packages/DaisyCore/Sources/DaisyCore/Vocabulary
swiftc -O -parse-as-library -o $work/rules $vocab/BrandTransliterations.swift $vocab/SpokenAbbreviations.swift $here/rules.swift
python3 -I - "$here/corpus.jsonl" "$work" "$cli" "$voice" <<'PY'
import json, subprocess, sys
corpus, work, cli, voice = sys.argv[1:]
with open(f"{work}/raw.jsonl", "w") as out:
    for line in open(corpus):
        r = json.loads(line); wav = f"{work}/wav/{r['id']}.wav"
        subprocess.run(["say", "-v", voice, "-o", wav, "--data-format=LEI16@16000", r["say"]], check=True)
        p = subprocess.run(["nice", "-n", "19", cli, "transcribe", wav, "--model-version", "v3"], capture_output=True, text=True, check=True)
        text = [x for x in p.stdout.splitlines() if x.strip()][-1].strip()
        out.write(json.dumps({"id": r["id"], "text": text}, ensure_ascii=False) + "\n")
PY
python3 -I -c 'import json,sys; [print(json.loads(l)["text"]) for l in open(sys.argv[1])]' $work/raw.jsonl | $work/rules \
  | python3 -I -c 'import json,sys
ids=[json.loads(l)["id"] for l in open(sys.argv[1])]
for i,t in zip(ids, sys.stdin.read().splitlines()): print(json.dumps({"id":i,"text":t}, ensure_ascii=False))' $work/raw.jsonl > $work/rules.jsonl
python3 -I $here/score.py $here/corpus.jsonl $work/raw.jsonl $work/rules.jsonl
