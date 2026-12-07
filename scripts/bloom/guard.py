# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Guard for Bloom: keep a change only where the words it replaces are not real Russian words.

    python3 -I guard.py SPELL_CLI BEFORE.jsonl AFTER.jsonl OUT.jsonl

BEFORE is Bloom's input (rules.jsonl), AFTER its output. Words are aligned; a replaced or deleted
run whose words the macOS Russian spellchecker all knows («опыт», «карта», «слаксы») is put back.
Misheard non-words («наушение», «Огорниб», «Сентре») may still be fixed. The price: a term heard as
a real word («снился» for СНИЛС) is not fixed either. SPELL_CLI is spell.swift compiled: one word
per line in, 1 (known) or 0 out.
"""
import difflib, json, re, subprocess, sys

def toks(s):
    return s.split()

def core(w):
    return re.sub(r"[^\w-]", "", w).lower().replace("ё", "е")

def main():
    spell, before, after, dst = sys.argv[1:5]
    b = {json.loads(l)["id"]: json.loads(l)["text"] for l in open(before)}
    a = {json.loads(l)["id"]: json.loads(l)["text"] for l in open(after)}
    words = sorted({core(w) for t in b.values() for w in toks(t) if re.search(r"[а-яё]", core(w))})
    known = subprocess.run([spell], input="\n".join(words) + "\n", capture_output=True, text=True).stdout.split()
    real = {w for w, k in zip(words, known) if k == "1"}
    with open(dst, "w") as out:
        for pid, src in b.items():
            x, y = toks(src), toks(a.get(pid, src))
            res = []
            for op, i1, i2, j1, j2 in difflib.SequenceMatcher(a=[core(w) for w in x], b=[core(w) for w in y],
                                                              autojunk=False).get_opcodes():
                if op == "equal":
                    res += y[j1:j2]
                elif op == "insert":
                    res += y[j1:j2]
                else:
                    gone = [core(w) for w in x[i1:i2]]
                    keep_old = gone and all(g in real for g in gone)
                    res += x[i1:i2] if keep_old else y[j1:j2]
            out.write(json.dumps({"id": pid, "text": " ".join(res)}, ensure_ascii=False) + "\n")

if __name__ == "__main__":
    main()
