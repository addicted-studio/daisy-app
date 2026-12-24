# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""What Bloom puts in, from `score_cls.py`'s output: DictationBloom.picks and BloomCandidates.apply.

    python3 -I bloom_apply.py SCORED.jsonl OUT.jsonl [--no-loanwords]

OUT: `{"id","rules","bloom","put":[{span,term,p,sound}],"held":[…]}`; `held` are offers the
classifier would take (p ≥ 0.5) that `isNeverATerm` stops (plain words, swear words, everyday words).
"""
import json, re, sys

THRESHOLD, CLOSE = 0.5, 0.05

def picks(cands):
    order, over = [], {}
    for c in cands:
        if c["p"] >= THRESHOLD:
            if c["span"] not in over: order.append(c["span"])
            over.setdefault(c["span"], []).append(c)
    out = []
    for span in order:
        top = max(c["p"] for c in over[span])
        near = [c for c in over[span] if c["p"] >= top - CLOSE]
        out.append(max(near, key=lambda c: (c["sound"], c["p"])))
    return out

def apply(text, put):
    for c in put:
        text = re.sub(r"(?<!\w)" + re.escape(c["span"]) + r"(?!\w)", lambda m: c["term"], text, count=1)
    return text

def main():
    args = [a for a in sys.argv[1:] if a != "--no-loanwords"]
    src, dst = args[:2]
    old = len(args) < len(sys.argv) - 1   # as before the loanwords: "loan" doesn't stop an offer
    with open(dst, "w") as out:
        for line in open(src):
            r = json.loads(line)
            if old:
                for c in r["cands"]:
                    if c["blocked"] == "loan": c["blocked"] = ""
            free = [c for c in r["cands"] if not c["blocked"]]
            put = picks(free)
            held = picks([c for c in r["cands"] if c["blocked"]])
            keep = lambda c: {k: c[k] for k in ("span", "term", "p", "sound", "blocked")}
            out.write(json.dumps({"id": r["id"], "rules": r["rules"], "bloom": apply(r["rules"], put),
                                  "put": [keep(c) for c in put], "held": [keep(c) for c in held],
                                  "offers": len(free)}, ensure_ascii=False) + "\n")

if __name__ == "__main__":
    main()
