# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Classifiers and the loanword list side by side, on every bench.

    python3 -I compare.py TERMS.json SETS… -- NAME=SCORED_DIR [NAME=SCORED_DIR …]

SCORED_DIR holds `score_cls.py`'s output for the `stage` files angl, probe, held, live, main, ho, big
(the ones that exist). Each is counted twice: as before the loanwords (BloomLoanwords.swift) and
with them. Columns:
  loanwords  of the bench's loanwords, how many Bloom wrote as something else (angl)
  plain      the same for its ordinary words («сумку», «пару»)
  terms      real terms of the traps written (angl)
  held       loanwords no training saw, in frames no training used: how many became a term
  probe      419 loanword forms in two bare frames: how many became a term
  live/main/ho/big   the old benches: terms written of terms expected · false substitutions
"""
import json, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bloom_apply, report  # noqa: E402

BLOOM = os.path.join(HERE, "..", "..", "scripts", "bloom")
OLD = {"live": ("live/phrases.jsonl", "live/rules.jsonl"), "main": ("corpus.jsonl", "rules.jsonl"),
       "ho": ("corpus-heldout.jsonl", "heldout/rules.jsonl"), "big": ("big/corpus.jsonl", "big/rules.jsonl")}

_loan = {}

def is_loan(span):
    """Whether the list holds a word of `span`, asked of `stage --loanwords` (ANGL_STAGE) so a list
    changed after the scoring needs no new scoring; without it the file's own mark stands."""
    words = re.findall(r"\w+", span)
    new = [w for w in words if w not in _loan]
    if new:
        got = set(subprocess.run([os.environ["ANGL_STAGE"], "--loanwords"], input="\n".join(new), capture_output=True, text=True).stdout.split("\n"))
        for w in new: _loan[w] = w in got
    return any(_loan[w] for w in words)

def bloomed(path, loanwords):
    out = {}
    rows = [json.loads(line) for line in open(path)]
    if os.environ.get("ANGL_STAGE"):
        is_loan(" ".join(c["span"] for r in rows for c in r["cands"]))
        for r in rows:
            for c in r["cands"]:
                if c["blocked"] in ("", "loan"): c["blocked"] = "loan" if is_loan(c["span"]) else ""
    for r in rows:
        if not loanwords:
            for c in r["cands"]:
                if c["blocked"] == "loan": c["blocked"] = ""
        put = bloom_apply.picks([c for c in r["cands"] if not c["blocked"]])
        out[r["id"]] = (r["rules"], bloom_apply.apply(r["rules"], put), put)
    return out

def swapped(res, word_of):
    """Phrases where the word itself went into a term."""
    n = bad = 0; ex = []
    for i, (rules, text, put) in res.items():
        w = word_of(i); n += 1
        hit = [c for c in put if w.lower() in [t.lower() for t in re.findall(r"\w+", c["span"])]]
        if hit: bad += 1; ex.append(f"{w} → {hit[0]['term']}")
    return n, bad, ex

def main():
    cut = sys.argv.index("--")
    terms, sets, models = sys.argv[1], sys.argv[2:cut], [a.split("=", 1) for a in sys.argv[cut + 1:]]
    rows, known = report.load_sets(sets), set(json.load(open(terms)))
    table, notes = [], []
    for name, d in models:
        for lw in (False, True):
            col = f"{name}, {'со списком' if lw else 'без списка'}"
            cells = {}
            p = f"{d}/angl.jsonl"
            if os.path.exists(p):
                res = bloomed(p, lw)
                before, after = {i: r[0] for i, r in res.items()}, {i: r[1] for i, r in res.items()}
                for field, key in (("anglicisms", "loanwords"), ("plain", "plain")):
                    t = report.judge(rows, after, known, before, field)
                    bad = sum(t.kinds[("all", k)] for k in report.SPOILED)
                    cells[key] = f"{bad} из {t.n['all']}"
                    notes.append(f"{col}, {key}: " + "; ".join(f"{e[1]} → {e[2]}" for e in t.examples))
                ok, n, lost = report.terms_kept(rows, after)
                cells["terms"] = f"{ok} из {n}"
                notes.append(f"{col}, terms lost: " + "; ".join(f"{t} ({i})" for i, t, _ in lost))
            for bench, word_of in (("held", lambda i: i.split("-")[1]), ("probe", lambda i: i.split("|")[1])):
                p = f"{d}/{bench}.jsonl"
                if os.path.exists(p):
                    n, bad, ex = swapped(bloomed(p, lw), word_of)
                    cells[bench] = f"{bad} из {n}"
                    notes.append(f"{col}, {bench}: " + "; ".join(sorted(set(ex))[:60]))
            for bench, (gold, rules) in OLD.items():
                p = f"{d}/{bench}.jsonl"
                if not os.path.exists(p): continue
                tmp = f"{d}/.{bench}-{int(lw)}.jsonl"
                with open(tmp, "w") as o:
                    for i, (_, text, _) in bloomed(p, lw).items():
                        o.write(json.dumps({"id": i, "text": text}, ensure_ascii=False) + "\n")
                out = subprocess.run([sys.executable, "-I", f"{BLOOM}/score.py", f"{BLOOM}/{gold}", f"{BLOOM}/{rules}", tmp],
                                     capture_output=True, text=True).stdout.split("\n")
                f = out[2].split()
                cells[bench] = f"{f[-3]} · {f[-1]}"
                os.remove(tmp)
            table.append((col, cells))
    keys = [k for k in ("loanwords", "plain", "terms", "held", "probe", "live", "main", "ho", "big") if any(k in c for _, c in table)]
    print("| | " + " | ".join(keys) + " |\n|---|" + "---|" * len(keys))
    for col, cells in table:
        print(f"| {col} | " + " | ".join(cells.get(k, "–") for k in keys) + " |")
    print()
    for n in notes: print("- " + n)

if __name__ == "__main__":
    main()
