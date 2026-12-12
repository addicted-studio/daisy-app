# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom as a classifier (12.12): one row per candidate, «does this swap fit here, yes or no».

    python3 -I cls_data.py IN_DIR OUT_DIR

IN_DIR holds the v5-format sets (train.jsonl, valid.jsonl: {"text": prompt + answer}).
A candidate is a yes when the answer has more of its term and less of its span than the input.
"""
import json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_v6 import count  # noqa: E402

def rows(text):
    body = text.split("\nКандидаты: ", 1)[1]
    m = re.match(r"(.*)\nТекст: (.*)\nИсправлено: (.*)$", body, re.S)
    if not m:
        return []
    cs, x, y = m.groups()
    if cs == "нет":
        return []
    out = []
    for p in cs.split("; "):
        if " → " not in p:
            continue
        sp, term = p.split(" → ", 1)
        yes = count(y, term) > count(x, term) and count(y, sp) < count(x, sp)
        out.append({"text": x, "span": sp, "term": term, "label": int(yes)})
    return out

def main():
    src, dst = sys.argv[1:3]
    os.makedirs(dst, exist_ok=True)
    for name in ("train", "valid"):
        seen, n, pos = set(), 0, 0
        with open(os.path.join(dst, name + ".jsonl"), "w") as out:
            for line in open(os.path.join(src, name + ".jsonl")):
                for r in rows(json.loads(line)["text"]):
                    k = (r["text"], r["span"], r["term"])
                    if k in seen:
                        continue
                    seen.add(k); n += 1; pos += r["label"]
                    out.write(json.dumps(r, ensure_ascii=False) + "\n")
        print(f"{name}: {n} candidates, {pos} yes")

if __name__ == "__main__":
    main()
