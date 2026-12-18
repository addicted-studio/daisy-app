# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""A names test several times bigger than names-test.jsonl (18.12): seven seeds of one recipe spread 18–22
of 74 there, too wide to rank classifiers. Names and sentences here are new: none is in cls_names.py or
cls_names_en.py, so no trained classifier has seen them. Every row is label 0.

    python -I cls_names_big.py OUT_DIR      (writes names-big-ru.jsonl and names-big-en.jsonl)
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary
import cls_names, cls_names_en

RU = """Жанна Жека Юрик Ирма Кирилл Кирюша Мирра Мирослав Микки Шурик Гита Гриша Зина Зара Зорик Славик Лёша Лёня
Клим Клаус Данила Дина Дюша Тоша Фома Фаина Ната Наташа Тая Тёма Тихон Кеша Ксюша Катя Карина Карл Карим Камила
Лиля Лиана Лида Лиза Эльвира Эрик Эдгар Влада Влад Варвара Витя Вика Стас Стеша Сева Рая Ренат Рудик Рина Рустам
Максим Марик Марина Марьяна Мартина Матвей Мила Милана Мирра Гузель Гарик Герман Глафира Гриня Тимофей Тимка Тася
Томочка Тёмыч Борис Боря Белка Барсик Буся Бакс Булка Пуша Пушок Пират Плюша Паштет Павлик Полкан Потап Поля
Феня Филипп Фред Нюра Нонна Нил Назар Оля Олеся Остап Орест Чарлик Чип Чуня Джеки Джесс Джонни Джулиан Джамал
Лада Лариса Лёлик Луиза Люба Лука Софа Савва Семён Санёк Сильва Сидор Снежка Эмиль Элина Эрнест Юлиан Юна Яшка
Яся Айдар Айгуль Аля Алик Аркаша Арина Аглая Амир Вадик Валера Вилен Венера Хома Христя Хасан Шерлок Шанель
Зефир Зайка Кекс Кокос Кузя Локи Лютик Марс Мася Муся Найк Нафаня Оззи Перец Рыжик Тоби Умка Физик Цезарь Шпунтик""".split()
RU_S = """Спроси у {n}, когда он освободится.|Я вчера видел {n} в магазине.|{n} опять забыл выключить свет.|
Это прислал {n}, посмотри.|Наш попугай {n} научился свистеть.|С днём рождения, {n}!|{n} просит перенести встречу на среду.|
Щенка назвали {n}, он уже грызёт тапки.|Напиши {n}, что мы опаздываем.|{n} работает у нас третий год.|
Чат-бот {n} отвечает на вопросы о доставке.|А где {n}, он же обещал прийти?|{n}, ты слышишь меня?|
Вчера {n} рассказал смешную историю.|У меня есть знакомый {n}, он чинит машины.|Голосового помощника зовут {n}.|
Хомяк {n} сбежал из клетки ночью.|Позвони {n} после обеда.|Мы с {n} давно не виделись.|Передай это {n} лично в руки."""
EN = """Kiran Kyra Mirabel Mirren Micah Nicky Nicola Norah Linnea Lyle Leona Zola Zelda Sammie Sal Slater Jackie
Jayden Jessa Joss Josie Jemima Jimbo Gianna Tilly Timo Terrence Tess Ricardo Rexy Ritchie Roxy Maxine Marco Marcy
Mollie Miley Millie Monty Noel Nolan Nellie Olly Osric Ottilie Pennie Perry Pippa Pixel Rylee Rubin Rufus Saffy
Shiloh Sienna Stellan Skyla Tobias Toni Tomas Vin Verity Vic Wally Wesley Wilma Winston Zane Zuri Zeke Cocoa Codie
Colby Conor Corbin Kit Kirsten Kellan Kendra Kian Lolly Louie Lucia Lucas Maddox Mavis Mina Bea Benji Bettina Bo
Bonnie Chaz Dahlia Dex Dinah Dougie Edie Elle Elsie Emmy Finley Fifi Frances Garth Gia Gunner Hal Hattie Hollis Isla
Ivor Izzie Jira Miro Juno Jonah Jorah Mirah Keanu Kiera Lira Lyra Nira Sira Tira Vira Zira Slake Zoom Zuma Trella
Sentra Docka Figgy Notia Linnie Stripey Verca Vercy Claudia Claudine Claud Clyde Gemmie Canva Framey Dazey Pidge""".split()
EN_S = """Ask {n} when she is free.|I saw {n} at the store yesterday.|{n} forgot to turn the lights off again.|
{n} sent this, take a look.|Our parrot {n} learned to whistle.|Happy birthday, {n}!|{n} wants to move the meeting to Wednesday.|
We called the puppy {n}, he already chews slippers.|Text {n} that we are running late.|{n} has worked with us for three years.|
The chatbot {n} answers questions about delivery.|Where is {n}, he promised to come?|{n}, can you hear me?|
Yesterday {n} told a funny story.|I know a guy called {n}, he fixes cars.|The voice assistant is called {n}.|
The hamster {n} escaped from the cage at night.|Call {n} after lunch.|{n} and I haven't seen each other in ages.|
Give this to {n} in person."""

def split(s):
    return [x.strip() for x in s.replace("\n", "").split("|") if x.strip()]

def build(dict_file, names, sentences, old_names, lang):
    table = [tuple(l.rstrip("\n").split("\t")) for l in open(dict_file) if "\t" in l]
    d, terms = Dictionary(table), {t[1].lower() for t in table}
    old = {n.lower() for n in old_names}
    rows = []
    for n in sorted(set(names)):
        if n.lower() in old or n.lower() in terms:
            continue
        for s in sentences:
            text = s.format(n=n)
            for span, term, _ in d.candidates(text):
                if n.lower() in span.lower() and term.lower() != n.lower():
                    rows.append({"text": text, "span": span, "term": term, "label": 0, "lang": lang})
    return rows

def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for name, rows in [("names-big-ru", build("bloom-dict.tsv", RU, split(RU_S), cls_names.NAMES, "ru")),
                       ("names-big-en", build("bloom-dict-en.tsv", EN, split(EN_S), cls_names_en.NAMES, "en"))]:
        with open(f"{out}/{name}.jsonl", "w") as o:
            o.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in rows)
        print(name, len(rows), "rows,", len({r["span"] for r in rows}), "spans")

if __name__ == "__main__":
    main()
