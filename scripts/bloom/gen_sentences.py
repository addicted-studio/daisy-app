# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Varied sentences for Bloom v1, written by Daisy's local model (Qwen3.5-4B, mlx-lm).

    python -I gen_sentences.py OUT.jsonl [PER_TERM] [PLAIN_BATCHES] [v2|v3] [DONE.jsonl]

DONE.jsonl: an earlier, interrupted output; terms it already has PER_TERM sentences for are skipped.

With v2: the terms of terms_v2.py, and for every look-alike word there a batch of sentences with it
and no term (ents empty).
With v3 (09.12): as v2, but names and word-like abbreviations («мрот», «оквэд») come in any case
(«Горбунову», «МРОТа»): the ending is kept in gold and added to the spoken form. Bloom v4 learned
from sentences with terms swapped in and stopped minding meaning; v3 sentences are all written whole.

v0 learned 16 frames by heart and wrote them back over real speech. Here every sentence is
different: for each term in gen_pairs.TERMS the model writes PER_TERM sentences that contain it
exactly as written, and PLAIN_BATCHES batches of ordinary sentences with no term at all
(copy examples: the model must learn to leave text alone). Output lines:
{"say","gold","ents"}; `say` has the term in its spoken form, ready for gen_pairs.voice().
"""
import json, os, random, re, sys
from mlx_lm import generate, load
from mlx_lm.sample_utils import make_sampler

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen_pairs import TERMS  # noqa: E402

PLAIN_TOPICS = ["работа и созвоны", "дом и семья", "покупки", "поездки", "здоровье и спорт",
                "еда", "погода", "учёба", "машина и ремонт", "друзья и выходные",
                "техника, которая сломалась", "кухня и бытовые приборы", "животные", "сны и настроение"]

def ask(model, tok, sampler, text, n=200):
    p = tok.apply_chat_template([{"role": "user", "content": text}], add_generation_prompt=True,
                                tokenize=False, enable_thinking=False)
    out = generate(model, tok, p, max_tokens=n, sampler=sampler)
    lines = [re.sub(r"^\s*(\d+[.)]|[-•*])\s*", "", x).strip() for x in out.splitlines()]
    return [x for x in lines if 15 <= len(x) <= 140 and not x.endswith(":")]

def main():
    dst = sys.argv[1]
    per = int(sys.argv[2]) if len(sys.argv) > 2 else 12
    plain_batches = int(sys.argv[3]) if len(sys.argv) > 3 else 40
    mode = sys.argv[4] if len(sys.argv) > 4 else ""
    v2 = mode in ("v2", "v3")
    terms = TERMS
    if v2:
        from terms_v2 import LOOKALIKES, TERMS as T2
        terms = T2
    done = {}
    if len(sys.argv) > 5:
        for l in open(sys.argv[5]):
            for e in json.loads(l)["ents"]:
                done[e] = done.get(e, 0) + 1
    model, tok = load("mlx-community/Qwen3.5-4B-MLX-4bit")
    sampler = make_sampler(temp=0.9, top_p=0.95)
    rnd = random.Random(7122026)
    with open(dst, "w") as out:
        for spoken, written, kind in terms:
            if sum(n for e, n in done.items() if e.startswith(written)) >= per:
                continue
            how = "как есть, без склонения" if kind != "name" else "в именительном падеже"
            inflects = mode == "v3" and re.fullmatch(r"[А-ЯЁ][А-ЯЁа-яё]+", written) is not None and (
                kind == "name" or " " not in spoken) and written[-1].lower() not in "аеёиоуыэюя"
            if inflects:
                how = "в разных падежах, как в живой речи (например, «" + written + ("у" if kind == "name" else "а") + "»)"
            pat = r"(?<!\w)" + re.escape(written) + (r"([а-яё]{0,3})" if inflects else r"()") + r"(?!\w)"
            got = set()
            for _ in range(3):
                for s in ask(model, tok, sampler,
                             f"Напиши {per // 2 + 2} разных коротких фраз, которые человек мог бы надиктовать "
                             f"голосом в мессенджер или заметку. В каждой есть «{written}» ({how}). Разные темы, "
                             f"длина от 4 до 20 слов, обычная разговорная речь. По одной на строку, без нумерации."):
                    if re.search(pat, s):
                        got.add(s)
                if len(got) >= per:
                    break
            for s in list(got)[:per]:
                say = re.sub(pat, lambda m: spoken + m.group(1), s)
                ents = sorted({written + m.group(1) for m in re.finditer(pat, s)})
                out.write(json.dumps({"say": say, "gold": s, "ents": ents}, ensure_ascii=False) + "\n")
            out.flush()
        for word in (LOOKALIKES if v2 else []) * (2 if mode == "v3" else 1):
            for s in ask(model, tok, sampler,
                         f"Напиши 8 разных коротких фраз на русском, которые человек мог бы надиктовать голосом. "
                         f"В каждой есть обычное слово «{word}» (в любой форме) в его бытовом значении. "
                         "Без названий компаний, программ и сокращений. По одной на строку, без нумерации."):
                out.write(json.dumps({"say": s, "gold": s, "ents": []}, ensure_ascii=False) + "\n")
            out.flush()
        for i in range(plain_batches):
            topic = rnd.choice(PLAIN_TOPICS)
            for s in ask(model, tok, sampler,
                         f"Напиши 8 разных коротких фраз, которые человек мог бы надиктовать голосом: тема «{topic}». "
                         "Без названий компаний, программ и сокращений. Длина от 4 до 20 слов. "
                         "По одной на строку, без нумерации."):
                out.write(json.dumps({"say": s, "gold": s, "ents": []}, ensure_ascii=False) + "\n")
            out.flush()

if __name__ == "__main__":
    main()
