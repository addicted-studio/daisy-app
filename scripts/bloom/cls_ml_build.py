# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""One training set for the classifier in all languages (12.12): the ru/en rows we had (work/cls_data)
plus rows from each language's voiced pairs. A tenth of each language's sentences is held out whole,
for scoring per language (ml/LANG/heldout.jsonl).

    python -I cls_ml_build.py OUT_DIR LANG [LANG ...]
"""
import json, os, random, subprocess, sys

def main():
    out, *langs = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    rnd = random.Random(13)
    train = [l for l in open("work/cls_data/train.jsonl")]
    valid = [l for l in open("work/cls_data/valid.jsonl")]
    for lang in langs:
        pairs = [l for f in sorted(os.listdir(f"ml/{lang}/v")) if f.startswith("pairs-")
                 for l in open(f"ml/{lang}/v/{f}")]
        rnd.shuffle(pairs)
        n = max(1, len(pairs) // 10)
        open(f"ml/{lang}/heldout.jsonl", "w").writelines(pairs[:n])
        open(f"ml/{lang}/trainpairs.jsonl", "w").writelines(pairs[n:])
        subprocess.run([sys.executable, "-I", "cls_data_ml.py", lang, f"ml/{lang}/rows.jsonl",
                        f"ml/{lang}/trainpairs.jsonl"], check=True)
        rows = open(f"ml/{lang}/rows.jsonl").readlines()
        rnd.shuffle(rows)
        k = max(1, len(rows) // 20)
        valid += rows[:k]; train += rows[k:]
    rnd.shuffle(train)
    open(f"{out}/train.jsonl", "w").writelines(train)
    open(f"{out}/valid.jsonl", "w").writelines(valid)
    print(len(train), "train,", len(valid), "valid")

if __name__ == "__main__":
    main()
