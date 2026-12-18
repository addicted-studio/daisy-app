"""Why a term is still wrong after the classifier: no candidate offered it, or the classifier refused.
    python -I ml_miss.py MODEL_DIR LANG…   (run in scripts/bloom or ~/bloom/src with ml/ beside)"""
import json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer
from cls_data_ml import dictionary
from cls_train import mark
mdir, *langs = sys.argv[1:]
tok = AutoTokenizer.from_pretrained(mdir); model = AutoModelForSequenceClassification.from_pretrained(mdir).eval()
for lang in langs:
    d, cjk = dictionary(lang), lang in ("ja", "ko", "zh")
    has = (lambda t, w: w in t) if cjk else (lambda t, w: re.search(r"(?<!\w)" + re.escape(w) + r"(?!\w)", t) is not None)
    n = {"no candidate": 0, "refused": 0, "other term won": 0, "fixed": 0, "was right": 0}
    for line in open(f"ml/{lang}/heldout.jsonl"):
        r = json.loads(line); x = r["heard"]
        c = [(sp, wr) for sp, wr, _ in d.candidates(x)]
        p = []
        if c:
            enc = tok([mark(x, sp) for sp, _ in c], [wr for _, wr in c], padding=True, truncation=True, max_length=128, return_tensors="pt")
            with torch.no_grad(): p = torch.softmax(model(**enc).logits, -1)[:, 1].tolist()
        for e in r["ents"]:
            if has(x, e): n["was right"] += 1; continue
            mine = [(sp, q) for (sp, wr), q in zip(c, p) if wr == e]
            if not mine: k = "no candidate"
            elif max(q for _, q in mine) < 0.5: k = "refused"
            else:
                sp, q = max(mine, key=lambda t: t[1])
                k = "fixed" if all(not (s2 == sp and w2 != e and q2 > q) for (s2, w2), q2 in zip(c, p)) else "other term won"
            n[k] += 1
            if k != "fixed": print(f"{lang} {k:13} {e:18} | {x} | {[(sp, round(q, 2)) for sp, q in mine][:3]}")
    print(lang, n)
