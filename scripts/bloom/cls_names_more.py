# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""A second helping of names for the classifier (18.12). The big tests (big/README.md) showed where every
recipe is still weak: English names next to a term (Pidge, Stripey, Trella) and Russian short names (Влад,
Сева, Эмиль). More epochs and other learning rates did not move it, so this adds data: new names, pets and
bots that sound like a term, in new sentences, label 0, and half as many label 1 rows with real mishearings.
No name or sentence of cls_names.py, cls_names_en.py or cls_names_big.py is repeated, so the tests stay unseen.

    python -I cls_names_more.py BASE_DATA OUT_DIR     (adds to BASE_DATA's train and valid, copies its tests)
"""
import json, os, random, shutil, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary
import cls_names, cls_names_en, cls_names_big

RU = """Жорик Юрец Ирка Ирина Кирьян Мирка Мирела Мишаня Мишка Шурка Гоги Гошка Зойка Зулейха Зураб Славка Лёвка Лёха
Клёпа Клим Данька Динара Дуня Тонька Фимка Фёкла Натка Наиля Таисия Тёмка Тиша Кешка Ксюха Катюша Каринка Карлуша
Камиль Лилька Лианка Лидка Лизок Эльмира Эрика Эдуард Варька Витёк Викуся Стасик Стёпка Раиса Ренатик Руслан Ринат
Максик Маруся Маринка Марьям Матильда Мотька Милка Милена Гуляш Гарри Гера Глашка Гришаня Тимоха Тимофеич Таська
Томка Борька Бобка Бэлла Барсик Бусинка Баксик Булочка Пушинка Пушкин Пиратка Плюшка Паштетик Пашка Полкаша Потапыч
Полинка Фенька Филька Фредди Нюрка Нонка Нилка Назарчик Олька Леся Остапчик Чарлуша Чипса Чунька Джекки Джессика
Джоник Джулька Джамиля Ладушка Лариска Лёлька Луизка Любаша Лукаш Софка Саввушка Сёмка Санька Сильвестр Снежана
Элинка Эрнесто Юлька Юнона Яшик Яська Айдарчик Айгуша Алька Алишер Аркадий Аринка Аглаша Амиран Вадим Валерка
Вилена Хомка Христина Хасанчик Шерхан Шанелька Зефирка Зая Кексик Кокоша Кузьма Локки Лютый Марсик Маська Муська
Найда Нафаня Оззик Перчик Рыжуля Тобик Умочка Цезарик Шпулька Жужа Жулик Тузик Шарик Мурзик Бантик Гаврюша Гном
Дымок Изюм Каспер Лимон Мамба Нюх Опал Пончик Ричи Сэм Тайсон Уголёк Фунтик Хвостик Чаплин Шкипер Юпитер Ямайка
Дэн Денчик Кен Кент Лен Линь Рон Рэй Сид Стив Тед Том Тоня Уилл Фил Хэнк Чак Эд Эшли Юджин Ник Нэнси Мэй Мэгги""".split()
RU_S = """Ты не знаешь, {n} уже вернулся из отпуска?|Мне {n} обещал скинуть файл к вечеру.|Пёс по кличке {n} встречает всех у двери.|
Бота зовут {n}, он записывает на стрижку.|{n} опять опоздал на созвон.|Скажи {n}, пусть перезвонит.|
Это всё придумал {n}, ему и спасибо.|{n} завтра выходит из отпуска.|Наша кошка {n} не ест сухой корм.|
Я попросил {n} посмотреть макет.|У {n} сегодня день рождения, не забудь поздравить.|Ассистент {n} сам назначает встречи.|
{n} говорит, что дедлайн сдвинули.|Давай позовём {n} на обед.|Мой сын {n} пошёл в первый класс.|
Нам помогает {n}, он бухгалтер.|Тогда {n} поедет первым, а мы за ним.|{n}, не забудь ключи.|
Она назвала робота {n}, смешно получилось.|Вон идёт {n}, спроси сам.|С {n} мы договорились на четверг.|
Письмо от {n} пришло ещё утром.|Наш агент поддержки {n} отвечает ночью.|Кстати, {n} передаёт тебе привет."""
RU_WORK = """Залей это в {n} и дай знать.|Посмотри в {n}, там всё расписано.|Доступ к {n} я тебе выдал.|
Счёт за {n} пришёл вчера.|Мы переехали на {n} в прошлом месяце.|Найди в {n} переписку с клиентом.|
Отчёт лежит в {n}, ссылка в чате.|Подключи {n} к нашему боту.|Без {n} мы это не соберём.|Обнови {n} до последней версии."""
EN = """Jiro Jeera Gira Jirah Mirri Miru Mirabelle Mirela Slackey Slackie Zoomie Zoomer Zuzu Trell Trellie Tressa Stripes
Striper Claudio Claudette Claudius Clodagh Gem Gemmy Jem Jemmy Framie Fraya Daisie Daze Dacey Pidgey Pidgin Pidgeon
Lineara Linnet Loomis Lumi Lumen Asa Asani Sana Figgs Figaro Fig Noti Nori Nottie Dockie Docky Sentri Wisey Wiz Wyse
Rendy Randa Rendell Prissy Priss Reddy Redd Reddis Paddy Paddie Karty Carto Kart Kavka Kaf Segal Zappy Zap Zappa
Zenny Zenda Hero Grafa Cursy Mandy Mondy Telly Shoppy Dropsy Asher Lenny Linny Supa Sveltie Xena Vercie Versa Kubi
Abel Ada Adele Aiden Alma Amos Andy Angie Archie Ari Arlo Astrid Aubrey Axel Bailey Barney Basil Beau Becca Bert
Blake Blair Brady Bree Brett Brody Bruno Bryn Cal Callie Cam Carmen Cass Cece Chad Chip Clara Cleo Clint Cora Cruz
Dale Dana Darcy Dean Della Demi Denny Devin Dottie Drew Duke Dusty Eli Eliza Elmo Enzo Erin Esme Ethan Etta Ezra
Faye Felix Fern Flo Floyd Ford Freya Gabe Gail Gene Georgie Gil Greta Gwen Hana Hazel Heath Hugo Ian Ida Ines
Jared Jasper Jean Jed Joan Joel Jude Kai Kara Kate Keith Kip Knox Lacey Lana Lars Leo Levi Lexi Liv Lottie Mack
Mae Mara Marge Mason Matty Meg Mick Minnie Moe Nadia Nate Ned Nia Niles Odie Opal Orla Owen Pablo Pam Pat Paz
Quinn Rae Raj Reed Remy Rhea Rob Roma Ron Rory Roz Russ Sage Saul Scout Seth Shay Sid Silas Sol Tate Thea Theo
Tia Trixie Ty Uma Val Vince Wade Wren Yara Yuri Zia""".split()
EN_S = """Do you know if {n} is back from vacation?|{n} promised to send the file by tonight.|The dog, {n}, greets everyone at the door.|
The bot is named {n}, it books haircuts.|{n} was late for the call again.|Tell {n} to call me back.|
That was all {n}'s idea, so thank him.|{n} is back from leave tomorrow.|Our cat {n} won't eat dry food.|
I asked {n} to look at the mockup.|It's {n}'s birthday today, don't forget.|The assistant {n} schedules meetings by itself.|
{n} says the deadline moved.|Let's invite {n} to lunch.|My son {n} started first grade.|
{n} helps us, he's an accountant.|Then {n} goes first and we follow.|{n}, don't forget the keys.|
She named the robot {n}, it turned out funny.|There goes {n}, ask him yourself.|We agreed on Thursday with {n}.|
The email from {n} came this morning.|Our support agent {n} answers at night.|By the way, {n} says hello."""
EN_WORK = """Upload it to {n} and let me know.|Look in {n}, it's all written there.|I gave you access to {n}.|
The invoice for {n} came yesterday.|We moved to {n} last month.|Find the client thread in {n}.|
The report is in {n}, link in the chat.|Connect {n} to our bot.|We can't build this without {n}.|Update {n} to the latest version."""

KEEP = float(os.environ.get("KEEP", "0.25"))  # label 1 pairs per refused name row; each pair gives two rows

def split(s):
    return [x.strip() for x in s.replace("\n", "").split("|") if x.strip()]

def side(rnd, dict_file, names, old, sentences, work, train, lang, per):
    table = [tuple(l.rstrip("\n").split("\t")) for l in open(dict_file) if "\t" in l]
    d, terms = Dictionary(table), {t[1].lower() for t in table}
    old = {n.lower() for n in old}
    names = sorted({n for n in names if n.lower() not in old and n.lower() not in terms})
    neg = []
    for n in names:
        for s in rnd.sample(sentences, per):
            text = s.format(n=n)
            for span, term, _ in d.candidates(text):
                if n.lower() in span.lower() and term.lower() != n.lower():
                    neg.append({"text": text, "span": span, "term": term, "label": 0, "lang": lang})
    taken = old | {n.lower() for n in names}
    ru = lang == "ru"
    heard = sorted({(r["span"], r["term"]) for r in train if r["label"] == 1 and r.get("lang", "ru") == lang
                    and r["term"].isascii() and r["term"].isalpha() and len(r["span"]) > 3
                    and (any("а" <= c <= "я" for c in r["span"].lower()) if ru else
                         r["span"].isascii() and r["span"].replace(" ", "").isalpha())
                    and r["span"].lower() not in taken and r["span"].lower() != r["term"].lower()})
    pos = []
    for span, term in rnd.sample(heard, min(len(heard), max(1, int(len(neg) * KEEP)))):
        for s in rnd.sample(work, 2):
            pos.append({"text": s.format(n=span), "span": span, "term": term, "label": 1, "lang": lang})
    print(lang, len(names), "names,", len(neg), "refused,", len(pos), "kept")
    return neg + pos

def main():
    base, out = sys.argv[1:3]
    rnd = random.Random(18122026)
    train = [json.loads(l) for l in open(f"{base}/train.jsonl")]
    extra = side(rnd, "bloom-dict.tsv", RU, cls_names.NAMES + cls_names_big.RU, split(RU_S), split(RU_WORK), train, "ru", 12) \
          + side(rnd, "bloom-dict-en.tsv", EN, cls_names_en.NAMES + cls_names_big.EN, split(EN_S), split(EN_WORK), train, "en", 12)
    for r in extra:
        if r["lang"] == "ru":
            del r["lang"]  # the Russian rows of the base set carry no lang
    rnd.shuffle(extra)
    k = len(extra) // 20
    valid = [json.loads(l) for l in open(f"{base}/valid.jsonl")] + extra[:k]
    train += extra[k:]; rnd.shuffle(train)
    os.makedirs(out, exist_ok=True)
    for name, rows in [("train", train), ("valid", valid)]:
        with open(f"{out}/{name}.jsonl", "w") as o:
            o.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in rows)
    for f in os.listdir(base):
        if "test" in f:
            shutil.copy(f"{base}/{f}", f"{out}/{f}")
    print(len(train), "train,", len(valid), "valid")

if __name__ == "__main__":
    main()
