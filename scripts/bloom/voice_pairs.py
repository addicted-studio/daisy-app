# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Voice sentences and transcribe them with Parakeet v3: {"say","gold","ents"} → pairs with "heard".

    python3 -I voice_pairs.py IN.jsonl OUT_DIR FLUIDAUDIOCLI [WORKER] [WORKERS]

Each worker takes every WORKERS-th line starting at WORKER and appends to OUT_DIR/pairs-WORKER.jsonl.
Resumable. Rate of speech is random per line, as in gen_pairs.py. BLOOM_VOICES="A|B|C" picks a voice
per line (English has many); default Milena, the only Russian one.
"""
import json, os, random, subprocess, sys

def main():
    src, out_dir, cli = sys.argv[1:4]
    w = int(sys.argv[4]) if len(sys.argv) > 4 else 0
    ws = int(sys.argv[5]) if len(sys.argv) > 5 else 1
    os.makedirs(f"{out_dir}/wav", exist_ok=True)
    path = f"{out_dir}/pairs-{w}.jsonl"
    done = {json.loads(l)["id"] for l in open(path)} if os.path.exists(path) else set()
    with open(path, "a") as out:
        for i, line in enumerate(open(src)):
            if i % ws != w or f"s-{i:05d}" in done:
                continue
            r = json.loads(line)
            pid = f"s-{i:05d}"
            rate = random.Random(i).choice([160, 180, 200, 220])
            voice = random.Random(i * 7 + 1).choice(os.environ.get("BLOOM_VOICES", "Milena").split("|"))
            wav = f"{out_dir}/wav/{pid}.wav"
            subprocess.run(["say", "-v", voice, "-r", str(rate), "-o", wav,
                            "--data-format=LEI16@16000", r["say"]], check=True)
            p = subprocess.run(["nice", "-n", "19", cli, "transcribe", wav, "--model-version", "v3"],
                               capture_output=True, text=True)
            lines = [x for x in p.stdout.splitlines() if x.strip()]
            os.remove(wav)
            if p.returncode or not lines:
                continue
            out.write(json.dumps({"id": pid, **r, "heard": lines[-1].strip(), "rate": rate, "voice": voice},
                                 ensure_ascii=False) + "\n")
            out.flush()

if __name__ == "__main__":
    main()
