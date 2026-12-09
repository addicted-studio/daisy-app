# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Keep only the changes Bloom may make (09.12.2026), as the app does (BloomCandidates.merge).

    python -I merge.py DICT.tsv RULES.jsonl BLOOM.jsonl OUT.jsonl

The model's answer is lined up with its input word by word. A changed stretch is kept when it is
an offered candidate (span → term), when both sides sound the same (a spelling: «Псн» → ПСН,
«Лэндинг» → лендинг), or when it only drops a word said twice («мы уже мы»). Anything else
goes back to what was heard: on live voice v5 once ate «об лес» whole, and wrote ОСН for ОСНО.
An answer that adds a word is a rewrite, and the input stands. The model's punctuation stays.
"""
import difflib, json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary, key  # noqa: E402

WORD = re.compile(r"[\w.-]*\w")

def sounds_same(a, b):
    """key() twice: once more merges what its single pass leaves apart («э» → «е» → «и»)."""
    return key(key(a)) == key(key(b))

def merge(x, y, cands):
    """y with every change Bloom may not make put back as x had it. y's punctuation stays."""
    xs = [m.group() for m in WORD.finditer(x)]
    ym = list(WORD.finditer(y))
    ys = [m.group() for m in ym]
    offers = {(sp.lower(), wr.lower()) for sp, wr, _ in cands}
    low = [w.lower() for w in xs]
    out, pos = [], 0
    sm = difflib.SequenceMatcher(a=low, b=[w.lower() for w in ys], autojunk=False)
    for op, i1, i2, j1, j2 in sm.get_opcodes():
        if op == "equal":
            continue
        old, new = " ".join(xs[i1:i2]), " ".join(ys[j1:j2])
        if old and new:
            keep = (old.lower(), new.lower()) in offers or sounds_same(old, new)
        elif old:                              # dropped: only a word said twice, near its twin
            keep = all(w in low[max(0, i1 - 3):i1] + low[i2:i2 + 3] for w in low[i1:i2])
        else:
            return x                           # an added word: a rewrite, not a fix
        if keep:
            continue
        if new:                                # y's words put back as x had them
            s, e = ym[j1].start(), ym[j2 - 1].end()
            out.append(y[pos:s]); out.append(old); pos = e
        else:                                  # x's words, dropped by y, go back where they were
            at = ym[j1 - 1].end() if j1 > 0 else 0
            out.append(y[pos:at]); out.append((" " if at else "") + old + ("" if at else " ")); pos = at
    out.append(y[pos:])
    return re.sub(r" {2,}", " ", "".join(out)).strip()

def main():
    dict_path, rules, bloom, dst = sys.argv[1:5]
    d = Dictionary([tuple(l.rstrip("\n").split("\t")) for l in open(dict_path) if "\t" in l])
    heard = {json.loads(l)["id"]: json.loads(l)["text"] for l in open(rules)}
    with open(dst, "w") as out:
        for line in open(bloom):
            r = json.loads(line)
            x = heard[r["id"]]
            out.write(json.dumps({"id": r["id"], "text": merge(x, r["text"], d.candidates(x))}, ensure_ascii=False) + "\n")

if __name__ == "__main__":
    main()
