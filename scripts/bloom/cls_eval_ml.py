# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""The classifier on each language's held-out sentences (ml/LANG/heldout.jsonl): how many terms are
written right before and after, and how many plain sentences it changed.

    python -I cls_eval_ml.py MODEL_DIR LANG [LANG ...] [--th 0.5]
"""
import json, os, re, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer
from cls_data_ml import dictionary
from cls_train import mark

def apply(text, picks, cjk):
    for sp, wr in picks.items():
        if cjk:
            text = text.replace(sp, wr, 1)
        else:
            text = re.sub(r"(?<!\w)" + re.escape(sp) + r"(?!\w)", lambda m: wr, text, count=1)
    return text

def main():
    args = sys.argv[1:]
    th = 0.5
    if "--th" in args:
        i = args.index("--th"); th = float(args[i + 1]); del args[i:i + 2]
    mdir, *langs = args
    tok = AutoTokenizer.from_pretrained(mdir)
    model = AutoModelForSequenceClassification.from_pretrained(mdir).eval()
    print(f"{'lang':5} {'terms before':>13} {'after':>6} {'plain changed':>14} {'ms':>4}")
    for lang in langs:
        d, cjk = dictionary(lang), lang in ("ja", "ko", "zh")
        has = (lambda t, w: w in t) if cjk else (lambda t, w: re.search(r"(?<!\w)" + re.escape(w) + r"(?!\w)", t) is not None)
        tot = before = after = plain = harmed = 0
        times = []
        for line in open(f"ml/{lang}/heldout.jsonl"):
            r = json.loads(line)
            x = r["heard"]
            c = [(sp, wr) for sp, wr, _ in d.candidates(x)]
            picks = {}
            if c:
                t0 = time.perf_counter()
                enc = tok([mark(x, sp) for sp, _ in c], [wr for _, wr in c], padding=True, truncation=True,
                          max_length=128, return_tensors="pt")
                with torch.no_grad():
                    p = torch.softmax(model(**enc).logits, -1)[:, 1].tolist()
                times.append(time.perf_counter() - t0)
                best = {}
                for (sp, wr), q in zip(c, p):
                    if q >= th and q > best.get(sp, ("", 0))[1]:
                        best[sp] = (wr, q)
                picks = {sp: wr for sp, (wr, _) in best.items()}
            y = apply(x, picks, cjk)
            if r["ents"]:
                for e in r["ents"]:
                    tot += 1; before += has(x, e); after += has(y, e)
            else:
                plain += 1; harmed += y != x
        ms = sorted(times)[len(times) // 2] * 1000 if times else 0
        print(f"{lang:5} {before:>6}/{tot:<6} {after:>6} {harmed:>6}/{plain:<7} {ms:>4.0f}")

if __name__ == "__main__":
    main()
