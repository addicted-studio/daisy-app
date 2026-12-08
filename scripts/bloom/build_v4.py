# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Training set for Bloom v4: the voiced v3 pairs plus text-only pairs built from how Parakeet
actually misheard each term.

Voicing is the slow part (say → Parakeet, ~1 pair a second), so 20k voiced pairs would take a day.
But Bloom v3 only decides whether a candidate fits; it never sees audio. So:

1. From every voiced pair, find what Parakeet (after the rules) wrote where a term was said:
   «фидма» for Figma, «к п и» for KPI, or the term itself. That is the error table.
2. Take a voiced sentence with one term, put another term of the same kind in its place
   (a brand for a brand, an abbreviation for an abbreviation), and write it the way Parakeet heard
   that other term. Everything else in the sentence stays as Parakeet wrote it, so the target
   changes only the term: Bloom learns to touch candidates and nothing else.
3. Candidates come from candidates.py over the training dictionary (no held-out term in it).
4. At least half the examples teach «change nothing»: terms heard right, look-alike words
   («карта», «зуммер») that have a candidate but are not the term.

    python3 -I build_v4.py SRC.jsonl RULES.txt OUT_DIR [TOTAL]
SRC.jsonl: voiced pairs (say, gold, heard, ents); RULES.txt: `heard` after Daisy's rules, a line each.
"""
import difflib, json, os, random, re, sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary, key, dist
from terms_v2 import TERMS

PROMPT = ("Исправь ошибки распознавания речи. Меняй слово только на кандидата из списка, и только если "
          "он подходит по смыслу. Иначе оставь как есть.\nКандидаты: {c}\nТекст: {x}\nИсправлено:")

def toks(s):
    return re.findall(r"\S+", s)

def bare(w):
    return re.sub(r"^[«(\"']+|[»)\"'.,:;!?]+$", "", w)

def has(text, term):
    return re.search(r"(?<!\w)" + re.escape(term) + r"(?!\w)", text) is not None

def locate(gold, fixed, term):
    """Where `term` sits in gold, and the words Parakeet wrote for it in fixed.
    Returns (heard_variant, fixed_prefix, fixed_suffix) or None."""
    g, f = toks(gold), toks(fixed)
    tn = len(term.split())
    for i in range(len(g) - tn + 1):
        if " ".join(bare(w) for w in g[i:i + tn]) == term:
            break
    else:
        return None
    gb, fb = [bare(w).lower() for w in g], [bare(w).lower() for w in f]
    sm = difflib.SequenceMatcher(a=gb, b=fb, autojunk=False)
    lo, hi = None, None
    for tag, a0, a1, b0, b1 in sm.get_opcodes():
        if a1 <= i or a0 >= i + tn:
            continue
        if tag == "equal":
            s0, s1 = b0 + max(0, i - a0), b0 + min(a1, i + tn) - a0
        else:
            s0, s1 = b0, b1
        lo = s0 if lo is None else min(lo, s0)
        hi = s1 if hi is None else max(hi, s1)
    if lo is None or hi - lo > tn + 3:
        return None
    if lo == hi:
        return None                                         # Parakeet dropped it: nothing to fix
    words = f[lo:hi]
    lead = re.match(r"^[«(\"']*", words[0]).group(0)
    trail = re.search(r"[»)\"'.,:;!?]*$", words[-1]).group(0)
    core = " ".join(words)
    core = core[len(lead): len(core) - len(trail) if trail else None]
    prefix = " ".join(f[:lo] + [lead]).strip() if lead else " ".join(f[:lo])
    suffix = trail + (" " + " ".join(f[hi:]) if f[hi:] else "")
    return core, prefix, suffix

def join(prefix, mid, suffix):
    left = prefix + ("" if not prefix or prefix.endswith(("«", "(", '"')) else " ")
    return (left + mid + suffix).strip()

def main():
    src, rules, out_dir = sys.argv[1:4]
    total = int(sys.argv[4]) if len(sys.argv) > 4 else 20000
    rnd = random.Random(4)
    rows = [json.loads(l) for l in open(src)]
    fixed = open(rules).read().splitlines()
    assert len(rows) == len(fixed)
    kind = {w: k for s, w, k in TERMS}
    d = Dictionary([(s, w) for s, w, k in TERMS])

    spoken = defaultdict(list)
    for sp, w, k in TERMS:
        spoken[w] += [sp, w]
    dropped = 0
    variants = defaultdict(list)                            # term → what Parakeet + rules wrote
    slots = []                                              # (kind, prefix, suffix) with one term
    base = []                                               # the voiced examples themselves
    for r, f in zip(rows, fixed):
        c = d.candidates(f)
        cterms = {x[1] for x in c}
        y = r["gold"]
        if any(not has(f, e) and e not in cterms for e in r["ents"]):
            y = f                                           # no candidate for it: leave as heard
        base.append((f, c, y))
        for e in r["ents"]:
            if e not in kind:
                continue
            loc = locate(r["gold"], f, e)
            if loc is None:
                continue
            heard, pre, suf = loc
            # a hearing that swallowed a neighbour word («Бикбаеву по» for Бикбаев) would teach
            # Bloom to eat words: keep only spans that sound like the term and are no longer
            kh = key(heard)
            kt = min((key(s) for s in spoken[e]), key=lambda k: dist(kh, k))
            if 1 - dist(kh, kt) / max(len(kh), len(kt), 1) < 0.5 or len(kh) > len(kt) + 3:
                dropped += 1
                continue
            variants[e].append(heard)
            if len(r["ents"]) == 1:
                slots.append((kind[e], pre, suf))

    by_kind = defaultdict(list)
    for t, v in variants.items():
        by_kind[kind[t]].append(t)
    wrong = sum(v != t for t, vs in variants.items() for v in vs)
    print(f"{len(variants)} terms with variants, {sum(map(len, variants.values()))} hearings, "
          f"{wrong} wrong, {dropped} dropped as too unlike the term; {len(slots)} slots")

    synth, seen = [], set()
    tries = 0
    while len(synth) < total - len(base) and tries < total * 20:
        tries += 1
        k, pre, suf = rnd.choice(slots)
        t = rnd.choice(by_kind[k])
        v = rnd.choice(variants[t])
        x = join(pre, v, suf)
        if x in seen:
            continue
        c = d.candidates(x)
        if v != t and t not in {cc[1] for cc in c}:
            y = x                                           # no candidate found: Bloom must leave it
        else:
            y = join(pre, t, suf)
        seen.add(x)
        synth.append((x, c, y))

    ex = base + synth
    keep = [e for e in ex if e[0] == e[2]]
    change = [e for e in ex if e[0] != e[2]]
    hard = [e for e in keep if e[1]]
    rnd.shuffle(hard)
    # trim changes or add hard negatives so «change nothing» is ≥ 51%
    if len(keep) < len(change) * 1.04:
        need = int(len(change) * 1.04) - len(keep)
        keep += [rnd.choice(hard) for _ in range(need)]
    ex = keep + change
    print(len(ex), "examples;", len(base), "voiced,", len(synth), "text;",
          "no-change share", round(len(keep) / len(ex), 3))

    def fmt(x, c):
        cs = "; ".join(f"{sp} → {wr}" for sp, wr, sc in c) or "нет"
        return PROMPT.format(c=cs, x=x)
    data = [{"text": fmt(x, c) + " " + y} for x, c, y in ex]
    rnd.shuffle(data)
    os.makedirs(out_dir, exist_ok=True)
    n = max(100, len(data) // 50)
    for name, part in (("valid", data[:n]), ("train", data[n:])):
        with open(os.path.join(out_dir, f"{name}.jsonl"), "w") as fh:
            fh.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in part)
    for r in data[:3]:
        print(r["text"].split("\n", 1)[1])

if __name__ == "__main__":
    main()
