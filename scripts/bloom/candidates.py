# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Sound-alike candidates: which dictionary terms a piece of recognised text might be.

Bloom v1 learned its 63 terms by heart and nothing else. The fix is to hand it the candidates, so
it decides between «what was heard» and «a term that sounds like it» instead of remembering terms:
then a term the person adds to their dictionary works without retraining.

    from candidates import Dictionary
    d = Dictionary([("фигма", "Figma"), ("и эн эн", "ИНН"), ...])   # (spoken, written)
    d.candidates("Скинь макет в фидме")  →  [("фидме", "Figma", 0.83)]

How text is compared: both sides become a rough sound key (Russian letters, voiced = voiceless,
unstressed vowels merged, soft and hard signs dropped, doubles collapsed). A run of capitals the
recogniser wrote («ННГРНП») is read as letter names («эн эн гэ эр эн пэ»), the way it was said.
A span of 1–3 words is compared with every spoken form of every term; the word's case ending is
cut first («в фигме» ~ «фигма»). Score = 1 − edit distance / length. A glued run («ННГРНП») is
also searched for each term inside it.

    python3 -I candidates.py DICT.tsv COLUMN.jsonl OUT.jsonl [MIN_SCORE]
DICT.tsv: spoken<TAB>written per line. OUT adds "cands": [[span, term, score], ...].
"""
import json, os, re, sys, unicodedata

# What BloomCandidates.spellingOffers does in the app, for the benches here; off, so that `candidates` stays
# the function the Swift one is tested against.
PLAIN_LETTERS = os.environ.get("BLOOM_PLAIN_LETTERS", "0") == "1"

LETTERS = {"а": "а", "б": "бэ", "в": "вэ", "г": "гэ", "д": "дэ", "е": "е", "ё": "ё", "ж": "жэ", "з": "зэ",
           "и": "и", "й": "й", "к": "ка", "л": "эль", "м": "эм", "н": "эн", "о": "о", "п": "пэ", "р": "эр",
           "с": "эс", "т": "тэ", "у": "у", "ф": "эф", "х": "ха", "ц": "цэ", "ч": "чэ", "ш": "ша", "щ": "ща",
           "ъ": "", "ы": "ы", "ь": "", "э": "э", "ю": "ю", "я": "я"}
LATIN = {"a": "а", "b": "б", "c": "к", "d": "д", "e": "е", "f": "ф", "g": "г", "h": "х", "i": "и", "j": "дж",
         "k": "к", "l": "л", "m": "м", "n": "н", "o": "о", "p": "п", "q": "к", "r": "р", "s": "с", "t": "т",
         "u": "у", "v": "в", "w": "в", "x": "кс", "y": "й", "z": "з"}
LATIN_LETTERS = {"a": "эй", "b": "би", "c": "си", "d": "ди", "e": "и", "f": "эф", "g": "джи", "h": "эйч",
                 "i": "ай", "j": "джей", "k": "кей", "l": "эл", "m": "эм", "n": "эн", "o": "оу", "p": "пи",
                 "q": "кью", "r": "ар", "s": "эс", "t": "ти", "u": "ю", "v": "ви", "w": "дабл ю", "x": "экс",
                 "y": "уай", "z": "зед"}
ENDINGS = sorted(["ами", "ями", "ого", "его", "ому", "ему", "ой", "ей", "ом", "ем", "ам", "ям", "ах", "ях",
                  "ов", "ев", "у", "ю", "е", "и", "ы", "а", "я", "ь"], key=len, reverse=True)
VOICE = str.maketrans({"б": "п", "в": "ф", "г": "к", "д": "т", "ж": "ш", "з": "с"})
VOWEL = str.maketrans({"о": "а", "я": "а", "ё": "е", "э": "е", "ю": "у", "ы": "и", "е": "и"})

# Other languages (12.12): accents dropped, letters that no table above knows put to their nearest sound.
EXTRA = str.maketrans({"і": "и", "є": "е", "ґ": "г", "ß": "сс", "ł": "л", "ø": "е", "æ": "е", "œ": "е", "đ": "д"})

def fold(text):
    """Accents off (Ukrainian ї → і, German ä → a, Polish ą → a) and the letters EXTRA knows mapped."""
    text = "".join(c for c in unicodedata.normalize("NFD", text) if not unicodedata.combining(c))
    return text.translate(EXTRA).translate(str.maketrans({"І": "И", "Є": "Е", "Ґ": "Г"}))

def key(text):
    """Rough sound key of a spoken form or a recognised word."""
    text = fold(text)
    out = []
    for w in re.findall(r"[\w]+", text):
        if len(w) > 1 and w.isupper() and re.fullmatch(r"[А-ЯЁ]+", w):
            w = "".join(LETTERS[c] for c in w.lower())          # «ННГРНП» → «энэнгээрэнпэ»
        elif len(w) > 1 and w.isupper() and re.fullmatch(r"[A-Z0-9]+", w):
            w = "".join(LATIN_LETTERS.get(c, c) for c in w.lower())
        else:
            w = "".join(LATIN.get(c, c) for c in w.lower())
        out.append(w)
    s = "".join(out).replace("ь", "").replace("ъ", "").replace("й", "и")
    s = s.translate(VOICE).translate(VOWEL)
    return re.sub(r"(.)\1+", r"\1", s)

def stem(word):
    w = word.lower()
    for e in ENDINGS:
        if len(w) - len(e) >= 3 and w.endswith(e):
            return w[: -len(e)]
    return w

def dist(a, b):
    d = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        p, d[0] = d[0], i
        for j in range(1, len(b) + 1):
            p, d[j] = d[j], min(d[j] + 1, d[j - 1] + 1, p + (a[i - 1] != b[j - 1]))
    return d[len(b)]

def inside(needle, hay):
    """Best edit distance of needle against any substring of hay (semi-global)."""
    prev = [0] * (len(hay) + 1)
    for i in range(1, len(needle) + 1):
        cur = [i] + [0] * len(hay)
        for j in range(1, len(hay) + 1):
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (needle[i - 1] != hay[j - 1]))
        prev = cur
    return min(prev)

def inflect(span, written, spoken=""):
    """Give the term the case ending the speaker said: «Горбунову» → Горбунову, not Горбунов;
    «ОКВЭДы» → ОКВЭДы. Only for a Cyrillic term ending in a consonant (or an abbreviation), and only
    when the span without the ending sounds closer to the term than the span with it."""
    last = span.split()[-1]
    term_last = written.split()[-1]
    if not re.fullmatch(r"[А-ЯЁа-яё-]+", term_last) or term_last[-1].lower() in "аеёиоуыэюяйь":
        return written
    if term_last.isupper() and (not spoken or spoken[-1] in "аеёиоуыэюя"):
        return written                  # «ка бэ ка»: the «а» of «кбэка» is a letter name, not a case
    low = last.lower()
    for e in ENDINGS:
        if e != "ь" and len(low) - len(e) >= 2 and low.endswith(e) and not term_last.lower().endswith(e):
            tk = key(term_last.lower())
            if dist(key(low[: -len(e)]), tk) < dist(key(low), tk):
                return written + e
            return written
    return written

_LATIN = None

def romanize(text):
    """Japanese, Korean and Chinese in Latin letters (ICU's Any-Latin, as Swift's StringTransform.toLatin)."""
    global _LATIN
    if _LATIN is None:
        import icu
        _LATIN = icu.Transliterator.createInstance("Any-Latin; Latin-ASCII; Lower")
    return _LATIN.transliterate(text)

CJK_CHAR = r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7afA-Za-z0-9ー]"

class Dictionary:
    def __init__(self, entries, cjk=False):
        self.cjk = cjk                        # False, or "ja" / "ko" / "zh"
        self.forms = []                       # (sound key, written)
        self.spoken = {}
        self.spoken_of = {}
        self.plain = {}
        for spoken, written in entries:
            self.spoken.setdefault(written, spoken)
            self.spoken_of.setdefault(spoken, written)
            for form in {spoken, written}:
                k = key(romanize(form)) if cjk else key(form)
                if len(k) >= 2:
                    self.forms.append((k, written))
            # An abbreviation the recogniser wrote letter for letter in its own alphabet («Мвп», «смс»,
            # «Апи», «КПИ» for MVP, SMS, API, KPI) sounds nothing like its letter names. Three letters
            # and more: «ой» must not become AI.
            if not cjk and PLAIN_LETTERS and len(written) >= 3 and written.isupper() and written.isalpha():
                k = key(written.lower())
                if len(k) >= 3:
                    self.plain.setdefault(k, written)   # matched exactly only: «ПТС» is not PPTX
        self.spoken_forms = set(self.spoken_of) if cjk else set()

    def candidates(self, text, min_score=0.72, limit=6):
        if self.cjk:
            return self.candidates_cjk(text, min_score, limit)
        words = [w.rstrip(".-") for w in re.findall(r"[\w.-]+", text) if w.rstrip(".-")]
        best = {}
        for n in (1, 2, 3):
            for i in range(len(words) - n + 1):
                span = words[i:i + n]
                keys = {key(" ".join(span)), key(" ".join(span[:-1] + [stem(span[-1])]))}
                if PLAIN_LETTERS and n == 1 and len(span[0]) >= 3 and span[0].isupper() and span[0].isalpha():
                    keys.add(key(span[0].lower()))      # «КПИ» as letters, not as «ка пэ и»
                for k in keys:
                    if len(k) < 2:
                        continue
                    if k in self.plain and len(span[0]) >= 2:    # «ппт X», but not «к п и»
                        best[(" ".join(span), self.plain[k])] = 1.0
                    for fk, written in self.forms:
                        if abs(len(fk) - len(k)) > max(2, len(fk) // 2):
                            continue
                        score = 1 - dist(k, fk) / max(len(k), len(fk))
                        if score >= min_score:
                            sp = " ".join(span)
                            if best.get((sp, written), 0) < score:
                                best[(sp, written)] = score
        for w in words:                         # glued capitals: «ННГРНП» holds ИНН and ОГРНИП
            if len(w) >= 4 and w.isupper():
                hk = key(w)
                for fk, written in self.forms:
                    if len(fk) >= 4 and len(fk) < len(hk):
                        score = 1 - inside(fk, hk) / len(fk)
                        if score >= min_score and best.get((w, written), 0) < score:
                            best[(w, written)] = score
        # a term already written as it should be is no candidate
        out = [(sp, inflect(sp, wr, self.spoken.get(wr, "")), round(sc, 2)) for (sp, wr), sc in best.items() if sp != wr]
        out = [c for c in out if c[0] != c[1]]
        # a term the text already has (maybe with a case ending) needs no candidate: a longer span
        # around it («Шевчуку и» → Шевчук) would only teach Bloom to eat the neighbour word
        have = set()
        for w in re.findall(r"\w+", text):
            have.add(w)
            have.update(w[: -len(e)] for e in ENDINGS if w.endswith(e) and len(w) - len(e) >= 3)
        out = [c for c in out if c[1].split()[-1] not in have
               and not re.search(r"(?<!\w)" + re.escape(c[1]) + r"(?!\w)", text)]
        out.sort(key=lambda c: -c[2])
        seen, res = set(), []
        for c in out:
            if c[1] in seen:
                continue
            seen.add(c[1]); res.append(c)
        return res[:limit]

    def spans_cjk(self, text):
        """Where a misheard term can sit, by script (12.12). Japanese: runs of katakana or Latin (brands come
        out in katakana); Korean: the start of each spaced word (particles follow); Chinese: Latin runs and
        hanzi windows of 2–6. Every spoken form the dictionary has is a span wherever it occurs."""
        out = set()
        for sp in self.spoken_forms:
            if sp in text:
                out.add(sp)
        if self.cjk == "ja":
            for run in re.findall(r"[\u30a0-\u30ffA-Za-z0-9ー・]{2,}", text):
                for a in range(len(run)):
                    for b in range(a + 2, len(run) + 1):
                        out.add(run[a:b])
        elif self.cjk == "ko":
            for w in text.split():
                w = re.sub(r"[^\uac00-\ud7afA-Za-z0-9]", "", w)
                for b in range(2, len(w) + 1):
                    out.add(w[:b])
        else:
            for run in re.findall(r"[A-Za-z0-9]{2,}", text):
                out.add(run)
            for run in re.findall(r"[\u3400-\u9fff]{2,}", text):
                for a in range(len(run)):
                    for b in range(a + 2, min(len(run), a + 6) + 1):
                        out.add(run[a:b])
        return out

    def candidates_cjk(self, text, min_score=0.72, limit=6):
        best = {}
        floor = {"ja": min_score, "ko": min_score, "zh": 0.85}[self.cjk]
        for sp in self.spans_cjk(text):
            k = key(romanize(sp))
            if len(k) < (2 if sp in self.spoken_forms else 4):
                continue
            for fk, written in self.forms:
                if abs(len(fk) - len(k)) > max(2, len(fk) // 3):
                    continue
                score = 1 - dist(k, fk) / max(len(k), len(fk))
                if sp in self.spoken_forms and self.spoken_of.get(sp) == written:
                    score = 1.0
                if score >= floor and best.get((sp, written), 0) < score:
                    best[(sp, written)] = score
        out = [(sp, wr, round(sc, 2)) for (sp, wr), sc in best.items() if sp != wr and wr not in text]
        out.sort(key=lambda c: (-c[2], -len(c[0])))
        seen, res = set(), []
        for c in out:
            if c[1] in seen:
                continue
            seen.add(c[1]); res.append(c)
        return res[:limit]

def main():
    dict_path, src, dst = sys.argv[1:4]
    min_score = float(sys.argv[4]) if len(sys.argv) > 4 else 0.72
    entries = [tuple(l.rstrip("\n").split("\t")) for l in open(dict_path) if "\t" in l]
    d = Dictionary(entries)
    with open(dst, "w") as out:
        for line in open(src):
            r = json.loads(line)
            r["cands"] = [list(c) for c in d.candidates(r["text"], min_score)]
            out.write(json.dumps(r, ensure_ascii=False) + "\n")

if __name__ == "__main__":
    main()
