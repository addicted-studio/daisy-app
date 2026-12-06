# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Run Bloom v0 (LoRA adapter on Daisy's local Qwen3.5-4B) over a column of the bench.

    python -I bloom_infer.py ADAPTER_DIR IN.jsonl OUT.jsonl

IN is a column ({"id","text"}), normally rules.jsonl: Bloom sits after the rules.
Needs mlx-lm. Prints the median time per phrase.
"""
import json, statistics, sys, time
from mlx_lm import generate, load
from mlx_lm.sample_utils import make_sampler

PROMPT = ("Исправь ошибки распознавания речи: сокращения, названия, имена. Остальное не меняй.\n"
          "Текст: {x}\nИсправлено:")

def main():
    adapter, src, dst = sys.argv[1:4]
    model, tok = load("mlx-community/Qwen3.5-4B-MLX-4bit", adapter_path=adapter)
    greedy = make_sampler(temp=0.0)
    times = []
    with open(dst, "w") as out:
        for line in open(src):
            r = json.loads(line)
            t0 = time.perf_counter()
            text = generate(model, tok, PROMPT.format(x=r["text"]), max_tokens=120, sampler=greedy)
            times.append(time.perf_counter() - t0)
            text = text.split("\n")[0].strip() or r["text"]
            out.write(json.dumps({"id": r["id"], "text": text}, ensure_ascii=False) + "\n")
    print(f"median {statistics.median(times) * 1000:.0f} ms per phrase")

if __name__ == "__main__":
    main()
