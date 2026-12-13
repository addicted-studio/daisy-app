# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Classifier rows from voiced pairs in any language: each candidate the dictionary offers for what
Parakeet heard, yes when the sentence as written has the term there.

    python -I cls_data_ml.py LANG OUT.jsonl PAIRS.jsonl [PAIRS.jsonl ...]   (dictionary: ml/LANG/dict.tsv,
    or bloom-dict.tsv / bloom-dict-en.tsv for ru / en)
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary  # noqa: E402
from build_v6 import count  # noqa: E402

def dictionary(lang):
    here = os.path.dirname(os.path.abspath(__file__))
    path = {"ru": "bloom-dict.tsv", "en": "bloom-dict-en.tsv"}.get(lang, f"ml/{lang}/dict.tsv")
    entries = [tuple(l.rstrip("\n").split("\t")[:2]) for l in open(os.path.join(here, path)) if "\t" in l]
    return Dictionary(entries, cjk=lang if lang in ("ja", "ko", "zh") else False)

def main():
    lang, dst, *srcs = sys.argv[1:]
    d = dictionary(lang)
    cjk = lang in ("ja", "ko", "zh")
    cnt = (lambda t, w: t.count(w)) if cjk else count
    n = pos = 0
    seen = set()
    with open(dst, "w") as out:
        for src in srcs:
            for line in open(src):
                r = json.loads(line)
                x, y = r["heard"], r["gold"]
                for sp, term, _ in d.candidates(x):
                    yes = cnt(y, term) > cnt(x, term) and cnt(y, sp) < cnt(x, sp)
                    k = (x, sp, term)
                    if k in seen:
                        continue
                    seen.add(k)
                    out.write(json.dumps({"text": x, "span": sp, "term": term, "label": int(yes),
                                          "lang": lang}, ensure_ascii=False) + "\n")
                    n += 1; pos += int(yes)
    print(dst, n, "rows,", pos, "yes")

if __name__ == "__main__":
    main()
