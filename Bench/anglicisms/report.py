# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Counts, for every step of a dictation, how many anglicisms it spoiled.

    python3 -I report.py RUN_DIR TERMS.json SET.jsonl… > report.md

RUN_DIR holds what the other scripts wrote (see README.md):
  text/bloom.jsonl, text/cleanup.json, text/cleanup-local.json   gold text → rules → Bloom → polish (cloud, local)
  asr/<engine>.jsonl                                        voiced phrases as each recogniser wrote them
  chain-<engine>/bloom.jsonl, chain-<engine>/cleanup.json   that recogniser's text through the same steps

A word of the set (`anglicisms`, `plain`) is `kept` when the output has it as written (case, ё,
a hyphen or a space inside, a doubled letter aside). Otherwise the words that took its place decide:
  brand     a term Daisy knows was written instead (Excel for «пикселям»)
  script    the same sound in the other alphabet («research» for «ресерч», «ревью» for «review»)
  near      the same alphabet and nearly the same sound («рисерч», «пиво» for «пейвол»)
  other     another word
  dropped   nothing
`terms` (the real names in the trap phrases) are kept only as written, capitals too.
"""
import collections, difflib, json, os, re, sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "scripts", "bloom"))
from candidates import dist, key  # noqa: E402

TOK = re.compile(r"[\w]+(?:[-'’][\w]+)*")
norm = lambda w: w.lower().replace("ё", "е")
toks = lambda t: TOK.findall(t)
cyr = lambda s: bool(re.search(r"[а-яё]", s.lower()))
lat = lambda s: bool(re.search(r"[a-z]", s.lower()))

NUMERALS = set("""ноль один одна одно два две три четыре пять шесть семь восемь девять десять одиннадцать двенадцать
двадцать тридцать сорок пятьдесят сто двести триста тысяча тысячи тысяч первый второй третий""".split())

def alike(a, b):
    ka, kb = key(a), key(b)
    n = max(len(ka), len(kb))
    return 1 - dist(ka, kb) / n if n else 0.0

def skeleton(a, b):
    """`alike` on consonants only: Latin letters say little about vowels («тайтл», «title»)."""
    ka, kb = [c for c in key(a) if c not in "аиуе"], [c for c in key(b) if c not in "аиуе"]
    n = max(len(ka), len(kb))
    return 1 - dist(ka, kb) / n if n >= 2 else 0.0

def squash(w):
    w = re.sub(r"[^\w]", "", norm(w))
    return re.sub(r"(.)\1+", r"\1", w)

def outcome(word, gold, out, known):
    """(kind, what stands in its place) for one word (or words) of gold in out."""
    w = [norm(x) for x in toks(word)]
    g, o = [norm(x) for x in toks(gold)], toks(out)
    on = [norm(x) for x in o]
    n = len(w)
    if any(on[i:i + n] == w for i in range(len(on) - n + 1)):
        return "kept", word
    sq, os_ = squash(word), [squash(x) for x in o]
    if any("".join(os_[i:i + m]) == sq for m in (1, 2, 3, 4) for i in range(len(os_) - m + 1)):
        return "kept", word
    at = next((i for i in range(len(g) - n + 1) if g[i:i + n] == w), None)
    if at is None:
        return "kept", word  # not in gold: the set's own mistake, never counted
    span = set(range(at, at + n))
    got = []
    for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, g, on, autojunk=False).get_opcodes():
        if tag != "equal" and span & set(range(i1, i2)) or (tag == "equal" and False):
            got += o[j1:j2]
    rep = " ".join(got)
    if not rep:
        return "dropped", ""
    if any(x in NUMERALS for x in w) and any(t.isdigit() for t in got):
        return "kept", word  # «три» written as «3» is the same word
    # the replacement stretch may hold neighbours too: take the words nearest in sound
    best, score = rep, alike(word, rep)
    for a in range(len(got)):
        for b in range(a + 1, min(len(got), a + n + 2) + 1):
            s = alike(word, " ".join(got[a:b]))
            if s > score:
                best, score = " ".join(got[a:b]), s
    if any(t in known for t in got) and not any(norm(t) in w for t in got if t in known):
        hit = next(t for t in got if t in known)
        if score < 0.99 or hit in best.split():
            return "brand", hit
    same = (cyr(word) and cyr(best) and not lat(best)) or (lat(word) and lat(best) and not cyr(best))
    if same:
        return ("near" if score >= 0.75 else "other"), best
    for a in range(len(got)):          # the other alphabet: by consonants too
        for b in range(a + 1, min(len(got), a + n + 2) + 1):
            cand = " ".join(got[a:b])
            if (cyr(word) and lat(cand) and not cyr(cand)) or (lat(word) and cyr(cand) and not lat(cand)):
                s2 = max(alike(word, cand), skeleton(word, cand))
                if s2 >= 0.75: return "script", cand
    return "other", best

def load_sets(paths):
    rows = collections.OrderedDict()
    for p in paths:
        for line in open(p):
            r = json.loads(line)
            rows[r["id"]] = r
    return rows

SPOILED = ("brand", "other", "script", "near", "dropped")
RU = {"kept": "цело", "near": "искажено, звучит похоже", "script": "другой алфавит", "brand": "бренд",
      "other": "другое слово", "dropped": "пропало"}
CAT = {"it": "айтишный сленг", "inflect": "склонения и глаголы", "biz": "маркетинг и бизнес", "daily": "бытовые",
       "mixed": "вставки латиницей", "trap": "рядом настоящий термин", "plain": "обычные слова (контроль)"}

class Tally:
    def __init__(self):
        self.n = collections.Counter(); self.kinds = collections.Counter(); self.examples = []
    def add(self, group, kind, ex):
        self.n[group] += 1
        self.kinds[(group, kind)] += 1
        if kind in SPOILED: self.examples.append(ex)

def judge(rows, texts, known, before=None, field="anglicisms"):
    """texts: {key: text}, key = id or (id, rate). before: {key: text} the step's input; a word already
    spoiled there is not this step's."""
    t = Tally()
    for k, text in texts.items():
        r = rows.get(k[0] if isinstance(k, tuple) else k)
        if not r: continue
        for w in r.get(field, []):
            if before is not None and outcome(w, r["gold"], before[k], known)[0] in SPOILED:
                continue
            kind, rep = outcome(w, r["gold"], text, known)
            for group in ("all", r["source"], "cat:" + r["category"]):
                t.add(group, kind, (r["id"], w, rep, kind, text) if group == "all" else None)
    t.examples = [e for e in t.examples if e]
    return t

def terms_kept(rows, texts):
    n = ok = 0; lost = []
    for k, text in texts.items():
        r = rows.get(k[0] if isinstance(k, tuple) else k)
        if not r: continue
        for term in r.get("terms", []):
            n += 1
            if re.search(r"(?<!\w)" + re.escape(term) + r"(?!\w)", text): ok += 1
            else: lost.append((r["id"], term, text))
    return ok, n, lost

def line(name, t, group="all"):
    n = t.n[group]
    if not n: return None
    bad = sum(t.kinds[(group, k)] for k in SPOILED)
    cells = [name, f"{bad} из {n}", f"{100 * bad / n:.1f}%"] + [str(t.kinds[(group, k)]) for k in SPOILED]
    return "| " + " | ".join(cells) + " |"

HEAD = "| шаг | испорчено | доля | бренд | другое слово | другой алфавит | искажено, звучит похоже | пропало |\n|---|---|---|---|---|---|---|---|"

def by_group(title, steps):
    """One row per kind of phrase, one column per step: spoiled of how many."""
    groups = [("real", "настоящие фразы"), ("synthetic", "синтетика")] + [("cat:" + c, n) for c, n in CAT.items()]
    head = "| фразы | " + " | ".join(n for n, _ in steps) + " |\n|---|" + "---|" * len(steps)
    rows = []
    for g, name in groups:
        cells = []
        for _, t in steps:
            n = t.n[g]
            bad = sum(t.kinds[(g, k)] for k in SPOILED)
            cells.append(f"{bad} из {n} ({100 * bad / n:.0f}%)" if n else "–")
        if any(c != "–" for c in cells): rows.append(f"| {name} | " + " | ".join(cells) + " |")
    return f"\n### {title}\n\n{head}\n" + "\n".join(rows) + "\n"

def table(title, steps, group="all"):
    rows = [l for l in (line(n, t, group) for n, t in steps) if l]
    return f"\n### {title}\n\n{HEAD}\n" + "\n".join(rows) + "\n" if rows else ""

def examples(title, t, limit=20):
    seen, out = set(), []
    order = {"brand": 0, "other": 1, "script": 2, "dropped": 3, "near": 4}
    for i, w, rep, kind, text in sorted(t.examples, key=lambda e: (order[e[3]], e[0])):
        if (w, rep) in seen: continue
        seen.add((w, rep))
        out.append(f"- `{i}` «{w}» → «{rep}» ({RU[kind]}): {text}")
        if len(out) == limit: break
    return f"\n#### {title}\n\n" + ("\n".join(out) if out else "нет") + "\n"

POLISH = (("облачная правка", "cleanup.json"), ("локальная правка (модель на Маке)", "cleanup-local.json"))

def polish(path):
    """A polish run's answers, without the calls the server refused."""
    if not os.path.exists(path): return {}
    return {i: r for i, r in json.load(open(path)).items() if r["outcome"] != "failed"}

def read_jsonl(path):
    return [json.loads(l) for l in open(path)] if os.path.exists(path) else []

def main():
    run, terms_path, sets = sys.argv[1], sys.argv[2], sys.argv[3:]
    rows = load_sets(sets)
    known = set(json.load(open(terms_path)))
    out = []
    P = out.append
    src = collections.Counter(r["source"] for r in rows.values())
    P(f"# Англицизмы: где их портит Daisy\n\nФраз: {len(rows)} ({src['real']} настоящих, {src['synthetic']} синтетических), "
      f"англицизмов: {sum(len(r['anglicisms']) for r in rows.values())}, обычных слов для контроля: "
      f"{sum(len(r.get('plain', [])) for r in rows.values())}, настоящих терминов в ловушках: {sum(len(r.get('terms', [])) for r in rows.values())}.\n")

    # ---- text steps on the gold text
    bloom = {r["id"]: r for r in read_jsonl(f"{run}/text/bloom.jsonl")}
    cleanup = polish(f"{run}/text/cleanup.json")
    local = polish(f"{run}/text/cleanup-local.json")
    if bloom:
        heard = {i: rows[i].get("heard", rows[i]["gold"]) for i in bloom}
        t_rules = {i: b["rules"] for i, b in bloom.items()}
        t_bloom = {i: b["bloom"] for i, b in bloom.items()}
        t_clean = {i: cleanup[i]["text"] for i in bloom if i in cleanup}
        steps = [("правила (словарь, бренды, сокращения)", judge(rows, t_rules, known, heard)),
                 ("Bloom", judge(rows, t_bloom, known, t_rules))]
        if t_clean: steps.append(("облачная правка", judge(rows, t_clean, known, {i: t_bloom[i] for i in t_clean})))
        if t_clean: steps.append(("все шаги над текстом вместе", judge(rows, t_clean, known)))
        t_local = {i: local[i]["text"] for i in bloom if i in local}
        if t_local:
            steps.append(("локальная правка (модель на Маке) вместо облачной", judge(rows, t_local, known, {i: t_bloom[i] for i in t_local})))
            steps.append(("все шаги вместе, правка локальная", judge(rows, t_local, known)))
        P("## 1. Шаги над текстом\n\nНа вход идёт эталон (в ловушках и там, где есть запись распознавания, она). "
          "Слово считается за шагом, который испортил его первым.\n")
        P(table("Англицизмы, все фразы", steps))
        P(by_group("По видам фраз", steps))
        psteps = [("правила", judge(rows, t_rules, known, heard, "plain")), ("Bloom", judge(rows, t_bloom, known, t_rules, "plain"))]
        if t_clean: psteps.append(("облачная правка", judge(rows, t_clean, known, {i: t_bloom[i] for i in t_clean}, "plain")))
        P(table("Обычные слова (контроль)", psteps))
        for name, texts in (("после правил", t_rules), ("после Bloom", t_bloom), ("после облачной правки", t_clean)):
            if texts:
                ok, n, lost = terms_kept(rows, texts)
                P(f"\nНастоящие термины {name}: {ok} из {n}." + ("" if not lost else " Не вышли: " + "; ".join(f"{t} (`{i}`: {x})" for i, t, x in lost[:12])))
        # classifier: how sure it is
        offers = [c for b in bloom.values() for c in b.get("all", [])]
        P("\n### Что предлагалось классификатору\n")
        tot = sum(b["offers"] for b in bloom.values())
        put = [c for b in bloom.values() for c in b["put"]]
        held = [c for b in bloom.values() for c in b["held"]]
        P(f"Предложений, дошедших до классификатора: {tot}. Взято (p ≥ 0,5): {len(put)}. "
          f"Ещё {len(held)} он взял бы, но их не пустили списки обычных слов.\n")
        ang = {i: [norm(x) for w in rows[i]["anglicisms"] + rows[i].get("plain", []) for x in toks(w)] for i in bloom}
        wrong = [(i, c) for i, b in bloom.items() for c in b["put"] if any(norm(x) in ang[i] for x in toks(c["span"]))]
        P(f"Из взятых {len(wrong)} пришлись на англицизм или обычное слово набора:\n")
        for i, c in wrong:
            P(f"- `{i}` «{c['span']}» → {c['term']}, уверенность {c['p']:.3f}, сходство по звуку {c['sound']:.2f}")
        P("\nУдержаны списками (классификатор был за замену):\n")
        for i, b in bloom.items():
            for c in b["held"]:
                P(f"- `{i}` «{c['span']}» → {c['term']}, уверенность {c['p']:.3f} ({c['blocked']})")
        for name, t in steps[:3] + steps[4:5]:
            P(examples(f"Примеры: {name}", t))

    # ---- recognisers
    engines = sorted(f[:-6] for f in os.listdir(f"{run}/asr")) if os.path.isdir(f"{run}/asr") else []
    if engines:
        P("\n## 2. Распознавание\n\nФразы прочитал синтетический голос macOS (Milena) в двух темпах. Это не живой голос: "
          "он читает чётко и одинаково, английские вставки произносит по-своему. В ловушках термин записан кириллицей, "
          "как его говорят.\n")
        asr = {}
        for e in engines:
            asr[e] = {(r["id"], r["rate"]): r["text"] for r in read_jsonl(f"{run}/asr/{e}.jsonl")}
        steps = [(e, judge(rows, asr[e], known)) for e in engines]
        P(table("Англицизмы, все фразы", steps))
        P(by_group("По видам фраз", steps))
        P(table("Обычные слова (контроль)", [(e, judge(rows, asr[e], known, None, "plain")) for e in engines]))
        for e in engines:
            ok, n, lost = terms_kept(rows, asr[e])
            P(f"\nНастоящие термины, {e}: {ok} из {n} (до правил и Bloom).")
        for e, t in steps:
            P(examples(f"Примеры: {e}", t))

    # ---- whole chain
    chains = sorted(d[6:] for d in os.listdir(run) if d.startswith("chain-"))
    if chains:
        P("\n## 3. Вся цепочка на озвученных фразах\n\nТекст распознавания идёт через те же правила, Bloom и облачную правку. "
          "Слово считается за шагом, который испортил его первым.\n")
        for e in chains:
            b = {(r["id"], r.get("rate", "")): r for r in read_jsonl(f"{run}/chain-{e}/bloom.jsonl")}
            cl = polish(f"{run}/chain-{e}/cleanup.json")
            lo = polish(f"{run}/chain-{e}/cleanup-local.json")
            heard = {k: r["heard"] for k, r in b.items()}
            t_rules = {k: r["rules"] for k, r in b.items()}
            t_bloom = {k: r["bloom"] for k, r in b.items()}
            t_clean = {k: cl[f"{k[0]}@{k[1]}"]["text"] for k in b if f"{k[0]}@{k[1]}" in cl}
            steps = [("распознавание", judge(rows, heard, known)), ("правила", judge(rows, t_rules, known, heard)),
                     ("Bloom", judge(rows, t_bloom, known, t_rules))]
            if t_clean:
                steps.append(("облачная правка", judge(rows, t_clean, known, {k: t_bloom[k] for k in t_clean})))
                steps.append(("итог: что вставилось бы", judge(rows, t_clean, known)))
            else:
                steps.append(("итог без правки", judge(rows, {k: t_bloom[k] for k in b if k[1] == "175"} if lo else t_bloom, known)))
            t_local = {k: lo[f"{k[0]}@{k[1]}"]["text"] for k in b if f"{k[0]}@{k[1]}" in lo}
            if t_local:
                steps.append(("локальная правка (модель на Маке)", judge(rows, t_local, known, {k: t_bloom[k] for k in t_local})))
                steps.append(("итог с локальной правкой", judge(rows, t_local, known)))
            P(table(f"{e}: англицизмы", steps))
            P(by_group(f"{e}: по видам фраз", steps))
            final = t_clean or t_bloom
            for name, texts in (("после распознавания", heard), ("в итоге", final)):
                ok, n, lost = terms_kept(rows, texts)
                P(f"\nНастоящие термины {name}: {ok} из {n}.")
            for name, t in steps[1:4] + [x for x in steps[4:] if x[0].startswith("локальная")]:
                P(examples(f"{e}, примеры: {name}", t, 12))
    text = "\n".join(x for x in out if x is not None)
    if os.environ.get("ANGL_PUBLIC"):  # no line that quotes a real phrase
        text = "\n".join(l for l in text.split("\n") if not l.startswith("- `r-"))
    print(text)

if __name__ == "__main__":
    main()
