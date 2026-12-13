# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""voice_pairs.py for the languages Daisy sends to Whisper (ja, ko, zh): macOS voice, then Whisper
large-v3 turbo (mlx) instead of Parakeet.

    python -I voice_pairs_whisper.py IN.jsonl OUT_DIR LANG [WORKER] [WORKERS]
"""
import json, os, random, subprocess, sys, wave
import mlx_whisper
import numpy as np

MODEL = "mlx-community/whisper-large-v3-turbo"

def main():
    src, out_dir, lang = sys.argv[1:4]
    w = int(sys.argv[4]) if len(sys.argv) > 4 else 0
    ws = int(sys.argv[5]) if len(sys.argv) > 5 else 1
    os.makedirs(f"{out_dir}/wav", exist_ok=True)
    path = f"{out_dir}/pairs-{w}.jsonl"
    done = {json.loads(l)["id"] for l in open(path)} if os.path.exists(path) else set()
    with open(path, "a") as out:
        for i, line in enumerate(open(src)):
            pid = f"s-{i:05d}"
            if i % ws != w or pid in done:
                continue
            r = json.loads(line)
            rate = random.Random(i).choice([160, 180, 200, 220])
            voice = random.Random(i * 7 + 1).choice(os.environ["BLOOM_VOICES"].split("|"))
            wav = f"{out_dir}/wav/{pid}.wav"
            subprocess.run(["say", "-v", voice, "-r", str(rate), "-o", wav, "--data-format=LEI16@16000", r["say"]],
                           check=True)
            with wave.open(wav) as f:
                audio = np.frombuffer(f.readframes(f.getnframes()), dtype=np.int16).astype(np.float32) / 32768
            heard = mlx_whisper.transcribe(audio, path_or_hf_repo=MODEL, language=lang)["text"].strip()
            os.remove(wav)
            if not heard:
                continue
            out.write(json.dumps({"id": pid, **r, "heard": heard, "rate": rate, "voice": voice},
                                 ensure_ascii=False) + "\n")
            out.flush()

if __name__ == "__main__":
    main()
