# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Why a term is still wrong after Daisy's rules and the classifier (Russian and English benches): the
dictionary offered nothing that leads to it, or the classifier refused, or another term won the span.

    python -I asr/ru_miss.py MODEL_DIR DICT.tsv CORPUS.jsonl RULES.jsonl
"""
import json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer
from candidates import Dictionary
from cls_train import mark
mdir, dict_path, corpus, src = sys.argv[1:5]
d = Dictionary([tuple(l.rstrip("\n").split("\t")) for l in open(dict_path) if "\t" in l])
tok = AutoTokenizer.from_pretrained(mdir); model = AutoModelForSequenceClassification.from_pretrained(mdir).eval()
gold = {r["id"]: r for r in map(json.loads, open(corpus))}
has = lambda t, w: re.search(r"(?<!\w)" + re.escape(w) + r"(?!\w)", t) is not None
n = {"no candidate": 0, "refused": 0, "other term won": 0, "fixed": 0, "was right": 0}
for line in open(src):
    r = json.loads(line); x = r["text"]; g = gold.get(r["id"])
    if not g or not g["ents"]: continue
    c = [(sp, wr) for sp, wr, _ in d.candidates(x)]
    p = []
    if c:
        enc = tok([mark(x, sp) for sp, _ in c], [wr for _, wr in c], padding=True, truncation=True, max_length=128, return_tensors="pt")
        with torch.no_grad(): p = torch.softmax(model(**enc).logits, -1)[:, 1].tolist()
    for e in g["ents"]:
        if has(x, e): n["was right"] += 1; continue
        mine = [(sp, q) for (sp, wr), q in zip(c, p) if wr == e]
        if not mine: k = "no candidate"
        elif max(q for _, q in mine) < 0.5: k = "refused"
        else:
            sp, q = max(mine, key=lambda t: t[1])
            k = "fixed" if all(not (s2 == sp and w2 != e and q2 > q) for (s2, w2), q2 in zip(c, p)) else "other term won"
        n[k] += 1
        if k != "fixed": print(f"{k:13} {e:14} | {x} | {[(sp, round(q, 2)) for sp, q in mine][:3]}")
print(n)
