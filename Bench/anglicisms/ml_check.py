# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Other languages: phrases with English loanwords and no term in them (ml/LANG.jsonl), as text
through Bloom's offers and a classifier. Every swap is a false one.

    python -I ml_check.py MODEL_DIR DICT_DIR LANG [LANG …]

DICT_DIR holds the app's bloom-dict-LANG.tsv (Daisy/Resources). The offers are scripts/bloom's
candidates.py, the Python twin of the app's, which is close to it and not the same.
"""
import json, os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, "..", "..", "scripts", "bloom"), HERE]   # HERE: a copy beside the scripts
import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer
from candidates import Dictionary
from cls_train import mark

def main():
    mdir, ddir, *langs = sys.argv[1:]
    tok = AutoTokenizer.from_pretrained(mdir)
    model = AutoModelForSequenceClassification.from_pretrained(mdir).eval()
    for lang in langs:
        d = Dictionary([tuple(l.rstrip("\n").split("\t")[:2]) for l in open(f"{ddir}/bloom-dict-{lang}.tsv") if "\t" in l])
        n = offers = 0; bad = []
        for line in open(os.path.join(HERE, "ml", f"{lang}.jsonl")):
            r = json.loads(line); x = r["gold"]; n += 1
            c = [(sp, wr) for sp, wr, _ in d.candidates(x)]
            if not c: continue
            offers += len(c)
            enc = tok([mark(x, sp) for sp, _ in c], [wr for _, wr in c], padding=True, truncation=True, max_length=128, return_tensors="pt")
            with torch.no_grad():
                p = torch.softmax(model(**enc).logits, -1)[:, 1].tolist()
            for (sp, wr), q in zip(c, p):
                if q >= 0.5: bad.append(f"{sp} → {wr} ({q:.2f})")
        print(f"{lang}: {n} phrases, {offers} offers, {len(bad)} taken: " + "; ".join(bad))

if __name__ == "__main__":
    main()
