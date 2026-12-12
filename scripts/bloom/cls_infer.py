# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom classifier on a bench: candidates from the dictionary, each scored yes/no, the best yes per
span swapped in when its probability is over the threshold.

    python -I cls_infer.py MODEL_DIR DICT.tsv IN.jsonl OUT_PREFIX [THRESHOLDS]

Writes OUT_PREFIX_<t>.jsonl for each threshold (default 0.5) and prints the time per phrase.
"""
import json, os, re, statistics, sys, time
import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary  # noqa: E402
from cls_train import mark  # noqa: E402

def main():
    mdir, dict_path, src, prefix = sys.argv[1:5]
    ths = [float(t) for t in (sys.argv[5] if len(sys.argv) > 5 else "0.5").split(",")]
    d = Dictionary([tuple(l.rstrip("\n").split("\t")) for l in open(dict_path) if "\t" in l])
    tok = AutoTokenizer.from_pretrained(mdir)
    model = AutoModelForSequenceClassification.from_pretrained(mdir).eval()  # CPU: as the app would run it
    rows, times = [], []
    for line in open(src):
        r = json.loads(line)
        c = [(sp, wr) for sp, wr, _ in d.candidates(r["text"])]
        probs = []
        if c:
            t0 = time.perf_counter()
            enc = tok([mark(r["text"], sp) for sp, _ in c], [wr for _, wr in c], padding=True,
                      truncation=True, max_length=128, return_tensors="pt")
            with torch.no_grad():
                probs = torch.softmax(model(**enc).logits, -1)[:, 1].tolist()
            times.append(time.perf_counter() - t0)
        rows.append((r, c, probs))
    for t in ths:
        with open(f"{prefix}_{t}.jsonl", "w") as out:
            for r, c, probs in rows:
                best = {}
                for (sp, wr), p in zip(c, probs):
                    if p >= t and p > best.get(sp, ("", 0))[1]:
                        best[sp] = (wr, p)
                text = r["text"]
                for sp, (wr, _) in best.items():
                    text = re.sub(r"(?<!\w)" + re.escape(sp) + r"(?!\w)", lambda m: wr, text, count=1)
                out.write(json.dumps({"id": r["id"], "text": text}, ensure_ascii=False) + "\n")
    if times:
        print(f"{len(times)} phrases with candidates, median {statistics.median(times) * 1000:.0f} ms")

if __name__ == "__main__":
    main()
