# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom training sentences written by Fable (10.12) instead of the local Qwen: same output as
gen_sentences.py v3, {"say","gold","ents"}, so voice_pairs.py and build_v5.py take them unchanged.

    python3 -I fable_sentences.py OUT.jsonl IN.jsonl [IN.jsonl ...]

Input lines: {"term": TERM or "", "s": phrase}. A term may carry a case ending where
gen_sentences.py v3 allows one; `say` gets the spoken form with the same ending.
"""
import json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from terms_v2 import TERMS  # noqa: E402

def main():
    dst, *srcs = sys.argv[1:]
    spoken = {}
    for sp, w, k in TERMS:
        inflects = re.fullmatch(r"[А-ЯЁ][А-ЯЁа-яё]+", w) is not None and (k == "name" or " " not in sp) \
            and w[-1].lower() not in "аеёиоуыэюя"
        spoken[w] = (sp, r"(?<!\w)" + re.escape(w) + (r"([а-яё]{0,3})" if inflects else r"()") + r"(?!\w)")
    seen, kept, bad = set(), 0, 0
    with open(dst, "w") as out:
        for src in srcs:
            for line in open(src):
                if not line.strip():
                    continue
                r = json.loads(line)
                s = r["s"].strip()
                if s in seen or not 10 <= len(s) <= 200:
                    bad += 1; continue
                seen.add(s)
                t = r.get("term") or ""
                if not t:
                    out.write(json.dumps({"say": s, "gold": s, "ents": []}, ensure_ascii=False) + "\n"); kept += 1
                    continue
                if t not in spoken:
                    bad += 1; continue
                sp, pat = spoken[t]
                if not re.search(pat, s):
                    bad += 1; continue
                say = re.sub(pat, lambda m: sp + m.group(1), s)
                ents = sorted({t + m.group(1) for m in re.finditer(pat, s)})
                out.write(json.dumps({"say": say, "gold": s, "ents": ents}, ensure_ascii=False) + "\n"); kept += 1
    print(f"{kept} kept, {bad} dropped")

if __name__ == "__main__":
    main()
