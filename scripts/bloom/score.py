# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Score Bloom bench columns against gold.

Usage: python3 -I score.py corpus.jsonl raw.jsonl rules.jsonl [more.jsonl ...]
Each hypothesis file: one JSON object per line {"id","text"}.

Per column:
  WER      word error rate, case and punctuation ignored
  ents     share of expected entities written exactly (case-sensitive, whole token)
  harmed   trap phrases (no entities) that the column changed vs raw
"""
import json, re, sys

def words(s):
    return re.findall(r"[\w.]+", s.lower().replace("ё", "е"))

def edits(a, b):
    d = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        p, d[0] = d[0], i
        for j in range(1, len(b) + 1):
            p, d[j] = d[j], min(d[j] + 1, d[j - 1] + 1, p + (a[i - 1] != b[j - 1]))
    return d[len(b)]

def has(text, ent):
    return re.search(r"(?<![\w])" + re.escape(ent) + r"(?![\w])", text) is not None

corpus = [json.loads(l) for l in open(sys.argv[1])]
cols = []
for path in sys.argv[2:]:
    cols.append((path.rsplit("/", 1)[-1].removesuffix(".jsonl"),
                 {r["id"]: r["text"] for r in map(json.loads, open(path))}))
raw = cols[0][1]

print(f"{'column':10} {'WER':>6} {'ents':>9} {'harmed':>7}")
for name, hyp in cols:
    err = tot = ok = n = harm = traps = 0
    for r in corpus:
        h = hyp.get(r["id"], "")
        g = words(r["gold"])
        err += edits(g, words(h)); tot += len(g)
        for e in r["ents"]:
            n += 1; ok += has(h, e)
        if not r["ents"]:
            traps += 1; harm += h != raw.get(r["id"], "")
    print(f"{name:10} {err/tot:6.1%} {ok:4}/{n:<4} {harm:3}/{traps}")

if True:  # phrases the last column still gets wrong, and every trap
    print()
    for r in corpus:
        miss = [e for e in r["ents"] if not has(cols[-1][1].get(r["id"], ""), e)]
        if miss or not r["ents"]:
            print(r["id"], "| missing:", ", ".join(miss) or "-")
            for name, hyp in cols:
                print(f"   {name:8} {hyp.get(r['id'], '')}")
