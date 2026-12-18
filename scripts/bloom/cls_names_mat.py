# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Spoken filler and swearing that only sounds like a term (18.12): «блять» → Claude, «заебал» → PayPal,
«ёпт» → iPad, «всё» → Wise came out of the names classifiers. Label 0 rows in casual sentences, added to a
names data set; the test part uses its own sentences.

    python -I cls_names_mat.py BASE_DATA OUT_DIR     (copies the base, adds rows, writes mat-test.jsonl)
"""
import json, os, random, shutil, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary

WORDS = """блять блядь бля блин ёпт ёпта ебать ёбаный заебал заебали заебись охуеть охуенно нахуй нахрен пиздец хуйня
сука капец жесть короче типа ваще вообще щас чё чего всё всё-таки походу кстати слушай ладно окей норм""".split()
SAY = """Слушай, {w}, всё одинаковое.|Да {w}, опять не работает.|Ну {w}, сколько можно ждать.|{w}, я же просил по-другому.|
Это {w} вообще не то, что я хотел.|Короче, {w}, давай заново.|Я {w} устал уже от этого.|Он {w} опять опоздал.|
Вот {w}, так и знал.|Ну ты {w} даёшь, конечно.|{w}, где мои ключи.|Так, {w}, погнали дальше.|Да ну {w}, не может быть.|
Слушай, ну это {w} ни в какие ворота.|Ты мне {w} скинул не тот файл.|Опять {w} всё сломалось.|Я ему говорю: {w}, хватит.|
Ну и {w} погода сегодня.|Там {w} очередь на час.|Вообще {w} ничего не понятно.|Что-то там {w} не так.|Там {w} всё сломано.|В итоге {w} опять одно и то же.|
Ты мне там {w} что прислал..|Я в этом {w} ничего не понимаю.|Посмотри там {w}, что с ним."""
TEST = """Слушай, то, что ты скинул, {w}, всё одинаковое.|Да {w}, выкладывай уже.|Ну это {w} кошмар какой-то.|
{w}, опять баг в диктовке.|Мы {w} третий день это чиним.|Короче {w}, давай завтра."""

def split(s):
    return [x.strip() for x in s.replace("\n", "").split("|") if x.strip()]

def main():
    base, out = sys.argv[1:3]
    rnd = random.Random(18122026)
    d = Dictionary([tuple(l.rstrip("\n").split("\t")) for l in open("bloom-dict.tsv") if "\t" in l])

    def rows(sentences, per):
        got = []
        for w in WORDS:
            for s in rnd.sample(sentences, min(per, len(sentences))):
                text = s.format(w=w)
                text = text[0].upper() + text[1:]
                for span, term, _ in d.candidates(text):
                    got.append({"text": text, "span": span, "term": term, "label": 0, "lang": "ru"})
        return got

    neg, test = rows(split(SAY), int(os.environ.get("PER", "14"))), rows(split(TEST), 6)
    os.makedirs(out, exist_ok=True)
    for f in os.listdir(base):
        shutil.copy(f"{base}/{f}", f"{out}/{f}")
    train = [json.loads(l) for l in open(f"{out}/train.jsonl")]
    k = len(neg) // 20
    valid = [json.loads(l) for l in open(f"{out}/valid.jsonl")] + neg[:k]
    train += neg[k:]; rnd.shuffle(train)
    for name, rs in [("train", train), ("valid", valid), ("mat-test", test)]:
        with open(f"{out}/{name}.jsonl", "w") as o:
            o.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in rs)
    print(len(neg), "casual rows refused,", len(train), "train,", len(test), "test")

if __name__ == "__main__":
    main()
