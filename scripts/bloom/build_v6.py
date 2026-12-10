# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom v6 (10.12.2026): the model names the candidates that fit instead of writing the text again.

v5 answered with the whole corrected sentence: ~30 tokens of copying for one swapped word, 1.5 s a
phrase on an M-series Mac, and a sixth of dictations missed the 2.5 s deadline. v6 numbers the
candidates and answers with the numbers that fit, or «нет»: two or three tokens. The app swaps the
words itself, so nothing but an offered swap can happen, by construction.

    python3 -I build_v6.py OUT_DIR SRC_DIR [SRC_DIR ...]

Rows are {"prompt", "completion"}, for training with --mask-prompt: the loss is on the answer
alone. SRC_DIRs are v5-format sets (data5, data_en: {"text": prompt + " " + answer}). A candidate is
taken when its term is in the answer and its span is not (or is less often than in the text).
"""
import json, os, random, re, sys

HEAD = ("Исправь ошибки распознавания речи. Меняй слово только на кандидата из списка, и только если "
        "он подходит по смыслу. Иначе оставь как есть.\n")
V6 = ("Исправь ошибки распознавания речи. Назови номера кандидатов, которые подходят по смыслу, "
      "или «нет».\nКандидаты: {c}\nТекст: {x}\nПодходят:")

def count(text, w):
    return len(re.findall(r"(?<!\w)" + re.escape(w) + r"(?!\w)", text))

def prompt(x, cands):
    cs = "; ".join(f"{i}) {sp} → {wr}" for i, (sp, wr) in enumerate(cands, 1)) or "нет"
    return V6.format(c=cs, x=x)

def answer(chosen):
    return ", ".join(map(str, chosen)) if chosen else "нет"

def convert(text):
    body = text[len(HEAD):]
    m = re.match(r"Кандидаты: (.*)\nТекст: (.*)\nИсправлено: (.*)$", body, re.S)
    if not m:
        return None
    cs, x, y = m.groups()
    cands = [] if cs == "нет" else [tuple(p.split(" → ", 1)) for p in cs.split("; ")]
    if any(len(c) != 2 for c in cands):
        return None
    chosen, used = [], set()
    for i, (sp, wr) in enumerate(cands, 1):
        if sp in used:
            continue
        if count(y, wr) > count(x, wr) and count(y, sp) < count(x, sp):
            chosen.append(i); used.add(sp)
    if not cands:
        return None                     # the app never asks the model without a candidate
    return {"prompt": prompt(x, cands), "completion": " " + answer(chosen)}

def main():
    out_dir, *srcs = sys.argv[1:]
    os.makedirs(out_dir, exist_ok=True)
    for part in ("train", "valid"):
        rows, skipped = [], 0
        for s in srcs:
            for l in open(os.path.join(s, f"{part}.jsonl")):
                t = convert(json.loads(l)["text"])
                if t is None:
                    skipped += 1
                else:
                    rows.append(t)
        random.Random(6).shuffle(rows)
        with open(os.path.join(out_dir, f"{part}.jsonl"), "w") as fh:
            fh.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in rows)
        took = sum(r["completion"] != " нет" for r in rows)
        print(part, len(rows), "rows,", skipped, "without candidates,", took, "with a pick")

if __name__ == "__main__":
    main()
