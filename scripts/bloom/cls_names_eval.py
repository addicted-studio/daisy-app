# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""How many names a classifier turns into a term (names-test.jsonl, all label 0).
    python -I cls_names_eval.py MODEL_DIR names-test.jsonl
"""
import json, sys
import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer
m, f = sys.argv[1:3]
rows = [json.loads(l) for l in open(f)]
tok = AutoTokenizer.from_pretrained(m); model = AutoModelForSequenceClassification.from_pretrained(m).eval()
bad = []
for r in rows:
    i = r["text"].find(r["span"])
    t = r["text"][:i] + "[" + r["span"] + "]" + r["text"][i + len(r["span"]):]
    with torch.no_grad():
        p = model(**tok(t, r["term"], return_tensors="pt")).logits.softmax(-1)[0, 1].item()
    if p >= .5: bad.append((r["span"], r["term"], round(p, 2)))
print(len(bad), "of", len(rows), "swapped", bad[:15])
