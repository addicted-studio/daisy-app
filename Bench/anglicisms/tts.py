# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Voices the bench with macOS `say`: one WAV (16 kHz mono) per phrase and rate.

    python3 -I tts.py OUT_DIR [VOICE] [RATES] SET.jsonl…

Reads `say` if the row has one, else `heard`, else `gold`. Files: OUT_DIR/<id>@<rate>.wav.
A synthetic voice is not a person: it reads clearly and the same way every time.
"""
import json, os, subprocess, sys

def main():
    out, rest = sys.argv[1], sys.argv[2:]
    sets = [a for a in rest if a.endswith(".jsonl")]
    opts = [a for a in rest if not a.endswith(".jsonl")]
    voice = opts[0] if opts else "Milena"
    rates = (opts[1] if len(opts) > 1 else "175,215").split(",")
    os.makedirs(out, exist_ok=True)
    n = 0
    for path in sets:
        for line in open(path):
            r = json.loads(line)
            text = r.get("say") or r.get("heard") or r["gold"]
            for rate in rates:
                wav = f"{out}/{r['id']}@{rate}.wav"
                if not os.path.exists(wav):
                    subprocess.run(["say", "-v", voice, "-r", rate, "-o", wav, "--data-format=LEI16@16000", text], check=True)
                    n += 1
    print(n, "wavs written to", out)

if __name__ == "__main__":
    main()
