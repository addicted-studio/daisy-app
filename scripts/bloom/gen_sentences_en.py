# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""English sentences for Bloom, written by Daisy's local model (Qwen3.5-4B, mlx-lm).

    python -I gen_sentences_en.py OUT.jsonl [PER_TERM] [PLAIN_BATCHES] [heldout]

As gen_sentences.py v3: every term of terms_en.TERMS in PER_TERM whole sentences someone might
dictate; look-alike words in their plain meaning (no term); plain sentences on everyday topics.
`say` = `gold`: the English voices read the written form. With `heldout`: the HELDOUT terms only,
4 sentences each, plus one plain sentence per look-alike, for the English bench.
"""
import json, os, random, re, sys
from mlx_lm import generate, load
from mlx_lm.sample_utils import make_sampler

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from terms_en import HELDOUT, LOOKALIKES, TERMS  # noqa: E402

TOPICS = ["work and meetings", "home and family", "shopping", "travel", "health and sport", "food",
          "weather", "school", "car repairs", "friends and weekends", "broken gadgets", "kitchen",
          "pets", "dreams and mood"]

def ask(model, tok, sampler, text, n=220):
    p = tok.apply_chat_template([{"role": "user", "content": text}], add_generation_prompt=True,
                                tokenize=False, enable_thinking=False)
    out = generate(model, tok, p, max_tokens=n, sampler=sampler)
    lines = [re.sub(r"^\s*(\d+[.)]|[-•*])\s*", "", x).strip().strip('"') for x in out.splitlines()]
    return [x for x in lines if 15 <= len(x) <= 140 and not x.endswith(":")]

def main():
    dst = sys.argv[1]
    per = int(sys.argv[2]) if len(sys.argv) > 2 else 16
    plain = int(sys.argv[3]) if len(sys.argv) > 3 else 60
    held = len(sys.argv) > 4 and sys.argv[4] == "heldout"
    terms = HELDOUT if held else TERMS
    if held:
        per, plain = 4, 0
    model, tok = load("mlx-community/Qwen3.5-4B-MLX-4bit")
    sampler = make_sampler(temp=0.9, top_p=0.95)
    rnd = random.Random(9122026 + held)
    # Resumable: terms that already have sentences in DST are skipped, and new lines are appended.
    done = {}
    if os.path.exists(dst):
        for line in open(dst):
            for e in json.loads(line)["ents"]:
                done[e] = done.get(e, 0) + 1
    with open(dst, "a") as out:
        def put(s, ents):
            out.write(json.dumps({"say": s, "gold": s, "ents": ents}, ensure_ascii=False) + "\n")
        for spoken, written, kind in terms:
            if done.get(written, 0) >= per // 2:
                continue
            pat = r"(?<![\w.])" + re.escape(written) + (r"(?:'s)?" if kind == "name" else "") + r"(?![\w])"
            got = set()
            for _ in range(3):
                for s in ask(model, tok, sampler,
                             f"Write {per // 2 + 2} different short sentences someone might dictate by voice into a "
                             f"chat or a note. Each one contains «{written}» written exactly like that. Different "
                             "topics, 4 to 20 words, plain spoken English. One per line, no numbering."):
                    if re.search(pat, s):
                        got.add(s)
                if len(got) >= per:
                    break
            for s in list(got)[:per]:
                put(s, [written])
            out.flush()
        for word in LOOKALIKES:
            for s in ask(model, tok, sampler,
                         f"Write {3 if held else 8} different short sentences someone might dictate by voice. Each "
                         f"uses the ordinary word «{word}» (any form) in its everyday meaning, not as a product or "
                         "company name. No brand names or abbreviations. One per line, no numbering.")[: 3 if held else 8]:
                put(s, [])
            out.flush()
        for _ in range(plain):
            topic = rnd.choice(TOPICS)
            for s in ask(model, tok, sampler,
                         f"Write 8 different short sentences someone might dictate by voice, about «{topic}». "
                         "No brand names or abbreviations. 4 to 20 words. One per line, no numbering."):
                put(s, [])
            out.flush()

if __name__ == "__main__":
    main()
