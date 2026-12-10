# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom v6: numbered candidates in, the numbers that fit out; the swaps are made here.

    python -I bloom6_infer.py ADAPTER_DIR DICT.tsv IN.jsonl OUT.jsonl
"""
import json, os, re, statistics, sys, time
from mlx_lm import generate, load
from mlx_lm.sample_utils import make_sampler

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_v6 import prompt  # noqa: E402
from candidates import Dictionary  # noqa: E402

def apply(x, cands, answer):
    picked = []
    for n in re.findall(r"\d+", answer.split("\n")[0]):
        i = int(n) - 1
        if 0 <= i < len(cands) and i not in picked:
            picked.append(i)
    used = set()
    for i in picked:
        sp, wr = cands[i]
        if sp in used:
            continue
        x2 = re.sub(r"(?<!\w)" + re.escape(sp) + r"(?!\w)", lambda m: wr, x, count=1)
        if x2 != x:
            used.add(sp); x = x2
    return x

def main():
    adapter, dict_path, src, dst = sys.argv[1:5]
    d = Dictionary([tuple(l.rstrip("\n").split("\t")) for l in open(dict_path) if "\t" in l])
    model, tok = load("mlx-community/Qwen3.5-4B-MLX-4bit", adapter_path=adapter)
    greedy = make_sampler(temp=0.0)
    times = []
    with open(dst, "w") as out:
        for line in open(src):
            r = json.loads(line)
            c = [(sp, wr) for sp, wr, _ in d.candidates(r["text"])]
            text = r["text"]
            if c:
                t0 = time.perf_counter()
                a = generate(model, tok, prompt(text, c), max_tokens=8, sampler=greedy)
                times.append(time.perf_counter() - t0)
                text = apply(text, c, a)
            out.write(json.dumps({"id": r["id"], "text": text}, ensure_ascii=False) + "\n")
    if times:
        print(f"{len(times)} phrases had candidates; median {statistics.median(times) * 1000:.0f} ms, "
              f"max {max(times) * 1000:.0f} ms")

if __name__ == "__main__":
    main()
