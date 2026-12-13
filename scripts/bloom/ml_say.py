# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom in other languages (12.12): Fable's dictionary and sentences → {"say","gold","ents","lang"}
for voice_pairs.py. The term in each sentence is said one of the ways the dictionary has for it.

    python3 -I ml_say.py LANG   (reads ml/LANG/dict.tsv and ml/LANG/sentences.jsonl, writes ml/LANG/say.jsonl)
"""
import json, random, re, sys

def main():
    lang = sys.argv[1]
    cjk = lang in ("ja", "ko", "zh")    # no spaces: a term sits right against the next character
    edge = (lambda w: re.escape(w)) if cjk else (lambda w: r"(?<!\w)" + re.escape(w) + r"(?!\w)")
    d = f"ml/{lang}"
    spoken = {}
    for line in open(f"{d}/dict.tsv"):
        if "\t" in line:
            sp, wr = line.rstrip("\n").split("\t")[:2]
            spoken.setdefault(wr.strip(), []).append(sp.strip())
    rnd = random.Random(12)
    kept = bad = 0
    with open(f"{d}/say.jsonl", "w") as out:
        for line in open(f"{d}/sentences.jsonl"):
            if not line.strip():
                continue
            try:
                r = json.loads(line)
            except json.JSONDecodeError:
                bad += 1; continue
            s, term = r["s"].strip(), r.get("term", "")
            if term:
                pat = edge(term)
                if term not in spoken or not re.search(pat, s):
                    bad += 1; continue
                say = re.sub(pat, lambda m: rnd.choice(spoken[term]), s)
                ents = [term]
            else:
                if any(re.search(edge(w), s) for w in spoken):
                    bad += 1; continue
                say, ents = s, []
            out.write(json.dumps({"say": say, "gold": s, "ents": ents, "lang": lang}, ensure_ascii=False) + "\n")
            kept += 1
    print(lang, kept, "kept,", bad, "dropped")

if __name__ == "__main__":
    main()
