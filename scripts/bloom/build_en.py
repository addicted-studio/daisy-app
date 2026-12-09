# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""English training set for Bloom (09.12.2026), to be mixed with the Russian v5 set.

    python3 -I build_en.py OUT_DIR PAIRS.jsonl [PAIRS.jsonl ...]

As build_v5.py, with two differences. No rules pass: Daisy's rules are for Russian. And the
answer is not the written sentence but what Bloom may make of the heard one: merge.py applied to
(heard, gold). Parakeet's English gets other words wrong too, and Bloom must not learn to fix
what it was not offered. The prompt stays the Russian one: one adapter, one instruction, any text.
"""
import json, os, random, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary  # noqa: E402
from merge import merge  # noqa: E402
from terms_en import TERMS  # noqa: E402

PROMPT = ("Исправь ошибки распознавания речи. Меняй слово только на кандидата из списка, и только если "
          "он подходит по смыслу. Иначе оставь как есть.\nКандидаты: {c}\nТекст: {x}\nИсправлено:")

def entries(terms):
    return [(w if k == "abbr" else s, w) for s, w, k in terms]

def main():
    out_dir, *srcs = sys.argv[1:]
    rows = [json.loads(l) for s in srcs for l in open(s) if l.strip()]
    rows = [r for r in rows if r.get("heard")]
    d = Dictionary(entries(TERMS))
    ex = []
    for r in rows:
        x = r["heard"].strip()
        c = d.candidates(x)
        ex.append((x, c, merge(x, r["gold"], c)))
    rnd = random.Random(9)
    keep = [e for e in ex if e[0] == e[2]]
    change = [e for e in ex if e[0] != e[2]]
    hard = [e for e in keep if e[1]]
    need = int(len(change) * 1.04) - len(keep)
    keep += [rnd.choice(hard) for _ in range(max(0, need))]
    ex = keep + change
    print(len(rows), "pairs,", len(change), "to fix →", len(ex), "examples, no-change share",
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
