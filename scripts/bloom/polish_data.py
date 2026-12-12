# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Training pairs for our own dictation polish: Daisy's cleanup prompt, a dictation as a recogniser
writes it, the text as it should be. Built from our sentence sets (no live phrases), with the noise
dictation has added: fillers, a repeated word, lost commas and capitals. One in six is already right
and must come back unchanged. Half carry a terms line, as the app sends one.

    python3 -I polish_data.py OUT_DIR
"""
import json, os, random, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "work"))
from polish_open import RULES  # noqa: E402

FILL = {"ru": ["ну", "э", "типа", "короче", "как бы", "вот"], "en": ["um", "uh", "like", "you know", "so"]}
random.seed(7)

def noisy(text, lang):
    w = text.split()
    if len(w) > 3 and random.random() < 0.35:
        i = random.randrange(1, len(w)); w.insert(i, random.choice(FILL[lang]) + ("," if random.random() < .3 else ""))
    if len(w) > 3 and random.random() < 0.2:
        i = random.randrange(len(w)); w.insert(i, re.sub(r"[,.!?]$", "", w[i]))
    t = " ".join(w)
    if random.random() < 0.35: t = t.replace(",", "")
    if random.random() < 0.2: t = t[:1].lower() + t[1:]
    if random.random() < 0.15: t = t.rstrip(".")
    return t

def rows():
    for f in ["sentences-fable-2026-12-10.jsonl", "sentences-v1.jsonl", "sentences-v2.jsonl"]:
        for l in open(f):
            r = json.loads(l); yield "ru", r["say"], r["gold"], r.get("ents", [])
    for f in ["work/en/pairs-0.jsonl", "work/en/pairs-1.jsonl"]:
        for l in open(f):
            r = json.loads(l); yield "en", r.get("heard") or r["say"], r["gold"], r.get("ents", [])

def main():
    out = sys.argv[1]
    allterms = sorted({e for _, _, _, es in rows() for e in es})
    data = []
    for lang, say, gold, ents in rows():
        src = gold if random.random() < 1 / 6 else noisy(say, lang)
        sys_p = RULES
        if random.random() < 0.5:
            terms = list(ents) + random.sample(allterms, random.randint(5, 30))
            random.shuffle(terms)
            sys_p = RULES.replace("\nThe text between", f"\nSpell these terms exactly when they are meant: {', '.join(terms)}\nThe text between")
        data.append({"messages": [{"role": "system", "content": sys_p},
                                  {"role": "user", "content": f"<<<DICTATION>>>\n{src}\n<<<END DICTATION>>>"},
                                  {"role": "assistant", "content": gold}]})
    random.shuffle(data)
    n = len(data) // 25
    os.makedirs(out, exist_ok=True)
    for name, part in [("valid", data[:n]), ("train", data[n:])]:
        with open(f"{out}/{name}.jsonl", "w") as o:
            o.writelines(json.dumps(d, ensure_ascii=False) + "\n" for d in part)
    print(len(data) - n, "train,", n, "valid")

if __name__ == "__main__":
    main()
