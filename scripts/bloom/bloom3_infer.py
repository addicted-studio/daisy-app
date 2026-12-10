# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom v3: the rules' text plus sound-alike candidates from the dictionary in, the fixed text out.

    python -I bloom3_infer.py ADAPTER_DIR DICT.tsv IN.jsonl OUT.jsonl

A phrase with no candidate is not sent to the model at all: Bloom may only change a word into a
candidate, so with none there is nothing to do, and the time is zero.
"""
import json, os, statistics, sys, time
from mlx_lm import generate, load
from mlx_lm.sample_utils import make_sampler

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary  # noqa: E402

def prompt(x, c):
    cs = "; ".join(f"{sp} → {wr}" for sp, wr, sc in c) or "нет"
    return ("Исправь ошибки распознавания речи. Меняй слово только на кандидата из списка, и только если "
            "он подходит по смыслу. Иначе оставь как есть.\n"
            f"Кандидаты: {cs}\nТекст: {x}\nИсправлено:")

def main():
    adapter, dict_path, src, dst = sys.argv[1:5]
    d = Dictionary([tuple(l.rstrip("\n").split("\t")) for l in open(dict_path) if "\t" in l])
    model, tok = load(os.environ.get("BLOOM_MODEL", "mlx-community/Qwen3.5-4B-MLX-4bit"), adapter_path=adapter)
    greedy = make_sampler(temp=0.0)
    times, sent = [], 0
    with open(dst, "w") as out:
        for line in open(src):
            r = json.loads(line)
            c = d.candidates(r["text"])
            text = r["text"]
            if c:
                sent += 1
                t0 = time.perf_counter()
                text = generate(model, tok, prompt(r["text"], c), max_tokens=120, sampler=greedy)
                times.append(time.perf_counter() - t0)
                text = text.split("\n")[0].strip() or r["text"]
            out.write(json.dumps({"id": r["id"], "text": text}, ensure_ascii=False) + "\n")
    if times:
        print(f"{sent} phrases had candidates; median {statistics.median(times) * 1000:.0f} ms for those")

if __name__ == "__main__":
    main()
