# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Transcribe a bench's clips with GigaAM (Sber's Russian ASR) to compare it with Parakeet v3.

    python -I gigaam_bench.py MODEL CORPUS.jsonl WAV_DIR OUT.jsonl

MODEL: a gigaam model name, e.g. v3_e2e_rnnt (punctuation and case) or v4_rnnt.
Install: pip install git+https://github.com/salute-developers/GigaAM (PyPI's gigaam has no v3).
"""
import json, sys, time
import gigaam

def main():
    name, corpus, wav_dir, dst = sys.argv[1:5]
    model = gigaam.load_model(name, device="cpu", fp16_encoder=False)
    times = []
    with open(dst, "w") as out:
        for line in open(corpus):
            r = json.loads(line)
            t0 = time.perf_counter()
            res = model.transcribe(f"{wav_dir}/{r['id']}.wav")
            times.append(time.perf_counter() - t0)
            if isinstance(res, dict):  # v4: {"e2e": with punctuation, "raw": lowercase}
                res = res.get("e2e") or res.get("raw")
            text = res if isinstance(res, str) else getattr(res, "text", str(res))
            out.write(json.dumps({"id": r["id"], "text": text.strip()}, ensure_ascii=False) + "\n")
    times.sort()
    print(f"{name}: median {times[len(times) // 2] * 1000:.0f} ms per clip")

if __name__ == "__main__":
    main()
