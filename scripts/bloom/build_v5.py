# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Training set for Bloom v3/v5: voiced pairs only, the recipe that worked on 08.12.

v4 padded the data with text swaps and learned to take candidates regardless of meaning
(README, 09.12). v5 is v3's recipe on more voiced pairs: every sentence written whole by the local
model, read by the macOS voice, heard by Parakeet, passed through Daisy's rules.

    python3 -I build_v5.py RULES_CLI OUT_DIR PAIRS.jsonl [PAIRS.jsonl ...]

For each pair: x = `heard` after the rules, candidates from candidates.py over the training
dictionary (terms_v2.TERMS; no held-out term), y = gold. If a term was misheard and no candidate
offers it, y = x: Bloom must not guess what it was not offered. Then look-alike examples with
candidates and nothing to change are repeated until «change nothing» is ≥ 51%.
"""
import json, os, random, re, subprocess, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary
from terms_v2 import TERMS

PROMPT = ("Исправь ошибки распознавания речи. Меняй слово только на кандидата из списка, и только если "
          "он подходит по смыслу. Иначе оставь как есть.\nКандидаты: {c}\nТекст: {x}\nИсправлено:")

def has(text, term):
    return re.search(r"(?<!\w)" + re.escape(term) + r"(?!\w)", text) is not None

def main():
    rules_cli, out_dir, *srcs = sys.argv[1:]
    rows = [json.loads(l) for s in srcs for l in open(s) if l.strip()]
    rows = [r for r in rows if r.get("heard")]
    heard = "\n".join(r["heard"].replace("\n", " ") for r in rows) + "\n"
    fixed = subprocess.run([rules_cli], input=heard, capture_output=True, text=True,
                           check=True).stdout.splitlines()
    assert len(fixed) == len(rows), (len(fixed), len(rows))
    d = Dictionary([(s, w) for s, w, k in TERMS])
    ex, stats = [], {"same": 0, "no_candidate": 0, "fix": 0}
    for r, f in zip(rows, fixed):
        c = d.candidates(f)
        cterms = {x[1] for x in c}
        y = r["gold"]
        if any(not has(f, e) and e not in cterms for e in r["ents"]):
            y, key = f, "no_candidate"
        else:
            key = "same" if y == f else "fix"
        stats[key] += 1
        ex.append((f, c, y))
    rnd = random.Random(9)
    keep = [e for e in ex if e[0] == e[2]]
    change = [e for e in ex if e[0] != e[2]]
    hard = [e for e in keep if e[1]]
    need = int(len(change) * 1.04) - len(keep)
    keep += [rnd.choice(hard) for _ in range(max(0, need))]
    ex = keep + change
    print(len(rows), "pairs", stats, "→", len(ex), "examples, no-change share",
          round(len(keep) / len(ex), 3))

    def fmt(x, c):
        cs = "; ".join(f"{sp} → {wr}" for sp, wr, sc in c) or "нет"
        return PROMPT.format(c=cs, x=x)
    data = [{"text": fmt(x, c) + " " + y} for x, c, y in ex]
    rnd.shuffle(data)
    os.makedirs(out_dir, exist_ok=True)
    n = len(data) // 25
    for name, part in (("valid", data[:n]), ("train", data[n:])):
        with open(os.path.join(out_dir, f"{name}.jsonl"), "w") as fh:
            fh.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in part)

if __name__ == "__main__":
    main()
