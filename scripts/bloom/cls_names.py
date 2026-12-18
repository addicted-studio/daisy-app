# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Names that only sound like a term (15.12): «наш бот Шира» became Jira in a real dictation. Rows for
people, pets, bots and interjections in the places names stand in, with whatever the dictionary
offers for them, label 0; and as many label 1 rows with words really misheard, in plain work
sentences, so that the classifier doesn't learn to refuse everything. Names and sentences of the
test part never meet the training part, and «Шира» itself is in neither: it stays a live trap.

    python -I cls_names.py BASE_DATA OUT_DIR     (writes train, valid and names-test .jsonl)
"""
import json, os, random, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary

NAMES = """Джиро Жора Юра Ира Кира Мира Мирон Мика Шура Сура Гитя Гита Гоша Зоя Зуля Зума Зумик Слава Лёва
Клара Клава Даша Дуся Дося Тося Фима Фигаро Нотя Натан Антон Тео Тиша Кеша Кася Карат Картер
Карлос Карен Кармен Лина Линер Линар Линда Эльза Элис Вера Варя Вася Визя Вероника Степа Стёпа Страйк Рита Рей Рекс
Рик Рома Роза Рута Макс Марк Марта Марго Мартин Мотя Митя Миша Миро Мирко Гуля Гугуша Гера Гена Глаша Глеб Тимур Тимоша
Тим Тома Томас Терри Тедди Бим Бимка Боб Бобик Барни Бася Басик Белла Бублик Пиф Пиджак Пуфик Персик Паша Петя Платон
Полина Феликс Федя Фрося Филя Ньюша Нюша Нора Ника Никита Оскар Осип Олли Олег Ося Чарли Честер Чижик Джой Джек Джесси
Джина Джим Джон Джерри Джулия Джаз Лаки Лара Лёля Лола Люся Люк Соня Сёма Сеня Саша Симба Сима Снежок Эмма Эдик
Эля Юля Юки Яша Яна Ян Айра Айка Айви Алиса Алекс Арчи Ася Аида Амели Ваня Валя Виля Венера Вилли Хлоя Ханна Хьюго""".split()
WHO = """Найди, как работает наш бот {n}, его надо доработать.|Наш бот {n} отвечает клиентам слишком сухо.|
Надо научить помощника {n} говорить по делу.|Мой кот {n} опять уронил вазу.|Наш пёс {n} любит гулять у моря.|
{n} сегодня не придёт, он заболел.|{n} уже выехал, будет через час.|{n} сказал, что согласен на наши условия.|
Вчера звонил {n}, просил передать привет.|Это мой друг {n}, мы вместе учились.|Познакомься, это {n}, наш новый дизайнер.|
Привет, {n}, как у тебя дела?|{n}, посмотри, пожалуйста, последнее письмо.|Спасибо, {n}, очень помог.|
Моего брата зовут {n}.|Нашего агента зовут {n}, он пишет клиентам сам.|Собаку назвали {n}, в честь деда.|
Когда придёт {n}, начнём встречу.|{n} и я поедем туда завтра.|Пусть {n} проверит договор до пятницы.|
Мне кажется, {n} обиделся после вчерашнего.|{n} ведёт этого клиента с самого начала.|Нового стажёра зовут {n}.|
Сегодня {n} готовит ужин на всех.|Наш компаньон {n} должен знать цены студии.|{n} прислал фотографии с поездки."""
WHO_TEST = """Изучи нашего агента по имени {n} и скажи, что улучшить.|Бот {n} молчит второй день.|{n} передал документы бухгалтеру.|
Кот {n} спит на клавиатуре.|Слушай, {n}, давай созвонимся завтра.|С нами поедет {n}, мой сосед.|Помощник {n} сам ответил клиенту."""
WORK = """Поставь задачу в {n} и напиши мне.|Открой {n} и найди вчерашнее.|Мы ведём это в {n} с прошлого года.|
Скинь ссылку на {n} в чат.|Проверь, что там в {n}.|Надо оплатить {n} до конца месяца.|Я выложил всё в {n}, посмотри.|
Зайди в {n} и поменяй пароль.|Бот пишет отчёты в {n} каждый вечер.|Наш агент берёт данные из {n}."""
INTERJ = "Йо Хей Эй Ого Опа Упс Ура Ага Угу Ой Вау Блин Короче Ладно Окей Погнали".split()
INTERJ_S = ["{n}, подписывайтесь на канал.", "{n}, ну ты даёшь.", "Фраза {n} там вообще не нужна.", "{n}, давай ещё раз сначала.",
            "В конце он такой: {n}, всем пока."]

def split(s):
    return [x.strip() for x in s.replace("\n", "").split("|") if x.strip()]

def main():
    base, out = sys.argv[1:3]
    rnd = random.Random(15122026)
    d = Dictionary([tuple(l.rstrip("\n").split("\t")) for l in open("bloom-dict.tsv") if "\t" in l])
    names = sorted(set(NAMES)); rnd.shuffle(names)
    cut = len(names) // 5
    test_names, train_names = names[:cut], names[cut:]

    def offers(sentences, words, per):
        rows = []
        for w in words:
            for s in rnd.sample(sentences, min(per, len(sentences))):
                text = s.format(n=w)
                for span, term, _ in d.candidates(text):
                    # The dictionary's own spelling of a term is not a name here.
                    if w.lower() in span.lower():
                        rows.append({"text": text, "span": span, "term": term, "label": 0})
        return rows

    neg = offers(split(WHO), train_names, 26) + offers(INTERJ_S, INTERJ, 5)
    test = offers(split(WHO_TEST), test_names, 7)
    train = [json.loads(l) for l in open(f"{base}/train.jsonl")]
    taken = {n.lower() for n in names}
    heard = sorted({(r["span"], r["term"]) for r in train if r["label"] == 1 and r.get("lang", "ru") == "ru"
                    and any("а" <= c <= "я" for c in r["span"].lower())
                    # «Зайди в …» fits a product, not a city or a surname.
                    and r["term"].isascii() and r["term"].isalpha() and len(r["span"]) > 3
                    and r["span"].lower() not in taken and "шир" not in r["span"].lower()})
    work, pos = split(WORK), []
    for span, term in rnd.sample(heard, min(len(heard), max(1, len(neg) // 2))):
        for s in rnd.sample(work, 2):
            pos.append({"text": s.format(n=span), "span": span, "term": term, "label": 1})
    extra = neg + pos; rnd.shuffle(extra)
    k = len(extra) // 20
    valid = [json.loads(l) for l in open(f"{base}/valid.jsonl")] + extra[:k]
    train += extra[k:]; rnd.shuffle(train)
    os.makedirs(out, exist_ok=True)
    for name, rows in [("train", train), ("valid", valid), ("names-test", test)]:
        with open(f"{out}/{name}.jsonl", "w") as o:
            o.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in rows)
    print(len(neg), "names refused,", len(pos), "terms kept,", len(train), "train,", len(test), "names test")

if __name__ == "__main__":
    main()
