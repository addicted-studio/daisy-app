#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
# Live-voice Bloom bench, run on the second Mac (M1): rec/*.wav → 16 kHz → Parakeet v3 → Daisy's
# rules → Bloom v3 / v5 (+ guard) → score against phrases.jsonl.
#   scp -r live egor@…:bloom/ && ssh egor@… 'zsh ~/bloom/live/eval_live.sh'
set -e
cd ~/bloom
L=live; mkdir -p $L/wav16
for f in $L/rec/*.wav; do afconvert -f WAVE -d LEI16@16000 -c 1 $f $L/wav16/${f:t}; done
python3 -I - <<'PY'
import json, subprocess
rows = [json.loads(l) for l in open("live/phrases.jsonl")]
with open("live/raw.jsonl", "w") as out:
    for r in rows:
        p = subprocess.run(["./fluidaudiocli", "transcribe", f"live/wav16/{r['id']}.wav", "--model-version", "v3"],
                           capture_output=True, text=True)
        lines = [l for l in p.stdout.splitlines() if l.strip()]
        out.write(json.dumps({"id": r["id"], "text": lines[-1].strip() if lines else ""}, ensure_ascii=False) + "\n")
PY
python3 -I -c 'import json,sys; [print(json.loads(l)["text"]) for l in open("live/raw.jsonl")]' | src/rules > live/rules.txt
python3 -I -c '
import json
ids=[json.loads(l)["id"] for l in open("live/raw.jsonl")]
for i,t in zip(ids, open("live/rules.txt").read().splitlines()): print(json.dumps({"id":i,"text":t}, ensure_ascii=False))' > live/rules.jsonl
for a in adapters-v3 ck5_0400; do
  venv/bin/python -I src/bloom3_infer.py $a src/bloom-dict.tsv live/rules.jsonl live/$a.jsonl
  python3 -I src/guard.py src/spell live/rules.jsonl live/$a.jsonl live/$a-guard.jsonl
done
python3 -I src/score.py live/phrases.jsonl live/raw.jsonl live/rules.jsonl live/adapters-v3.jsonl live/adapters-v3-guard.jsonl live/ck5_0400.jsonl live/ck5_0400-guard.jsonl
