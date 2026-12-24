# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Loanwords for the classifier (24.12.2026): «скоуп», «задеплоил», «по лендингу» are plain words, and
the classifier wrote them as Skype, Nintendo, 2ГИС, sure of itself (Bench/anglicisms). This adds rows
that say «leave it»: loanwords in sentences with every offer Daisy itself makes for them, label 0,
and for each such sentence one more where a real misheard term stands beside it, label 1 for the
term and 0 for the loanword.

The words come from BloomLoanwords.swift. They are split by family (a stem and its kin: «пуш»,
«пушн»; «бэкап», «бекап»):
  test   a family with a word in the bench's phrases (Bench/anglicisms/*.jsonl): never in training
  held   every fifth of the rest: never in training, measured apart
  train  the rest
A row whose span or sentence holds a test or held word is dropped, so both stay unseen.

    python3 -I cls_loanwords.py split  SET.jsonl [SET.jsonl ...]            prints the three lists
    python3 -I cls_loanwords.py say    SET.jsonl […] > say.jsonl            sentences for `stage`
    python3 -I cls_loanwords.py held   SET.jsonl […] > held.jsonl           the held words, other frames
    python3 -I cls_loanwords.py rows   BASE_DATA OUT_DIR say.jsonl STAGE.jsonl SET.jsonl […]

`stage` is Bench/anglicisms/stage (the app's own offers): `stage bloom-dict.tsv < say.jsonl > STAGE.jsonl`.
"""
import hashlib, json, os, random, re, shutil, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from candidates import key  # noqa: E402

SWIFT = os.path.join(HERE, "..", "..", "Packages", "DaisyCore", "Sources", "DaisyCore", "Dictation", "BloomLoanwords.swift")
VERB = "VWUY"
PREFIXES = ["за", "по", "пере", "от", "при", "про", "вы", "до", "с", "раз", "рас", "на", "у", "под", "недо", "об"]
TOK = re.compile(r"\w+")
norm = lambda w: w.lower().replace("ё", "е")

def stems():
    text = open(SWIFT).read()
    block = text[text.index('loanwordStems = """') + 19:]
    block = block[:block.index('"""')]
    out = []
    for line in block.split("\n"):
        if ":" in line:
            kind, words = line.split(":", 1)
            out += [(kind.strip(), w) for w in words.split()]
    return out

def endings():
    text = open(SWIFT).read()
    table = text[text.index("loanwordEndings"):text.index("verbKinds")]
    return {m.group(1): re.findall(r'"([^"]*)"', m.group(2))
            for m in re.finditer(r'"(\w)": \[(.*?)\],\n', table, re.S)}

def forms(kind, stem, ends):
    base = [stem + e for e in ends[kind]]
    if kind in VERB:
        base += [p + f for p in PREFIXES for f in base]
    return base

def families(all_stems):
    """Stems that are one word in several kinds or spellings."""
    names = sorted({s for _, s in all_stems})
    parent = {s: s for s in names}
    def find(s):
        while parent[s] != s: s = parent[s]
        return s
    flat = {s: s.replace("э", "е") for s in names}
    keys = {s: tuple(key(s)) for s in names}
    for a in names:
        for b in names:
            if a >= b: continue
            x, y = sorted((flat[a], flat[b]), key=len)
            if keys[a] == keys[b] or (len(x) >= 3 and y.startswith(x)) or (len(x) >= 4 and y.endswith(x)):
                parent[find(a)] = find(b)
    fam = {}
    for s in names: fam.setdefault(find(s), []).append(s)
    return list(fam.values())

def split(set_paths):
    all_stems, ends = stems(), endings()
    seen = set()
    for path in set_paths:
        for line in open(path):
            r = json.loads(line)
            for w in r.get("anglicisms", []) + r.get("plain", []):
                seen.update(norm(t) for t in TOK.findall(w))
    by_stem = {}
    for kind, s in all_stems: by_stem.setdefault(s, []).append(kind)
    groups = {"test": [], "held": [], "train": []}
    for fam in sorted(families(all_stems)):
        if any(norm(f) in seen for s in fam for k in by_stem[s] for f in forms(k, s, ends)):
            groups["test"].append(fam)
        elif int(hashlib.sha1(fam[0].encode()).hexdigest(), 16) % 5 == 0:
            groups["held"].append(fam)
        else:
            groups["train"].append(fam)
    return groups, by_stem, ends

# Sentences with a slot, by the form that fits. Written for this; none is a bench phrase.
T = {
 "nom": """Там {w} сломался, глянь после обеда.|Этот {w} мне совсем не нравится.|У нас {w} опять не работает.|
Наш {w} вчера обновили, проверь.|Где лежит {w}, который ты показывал?|Мне нужен {w} к понедельнику.|
Скинь мне {w}, я посмотрю вечером.|Покажи {w} ещё раз, я не успел.|Я нашёл {w}, о котором ты говорил.|
Надо переделать {w}, он устарел.|Кто отвечает за {w} в этом квартале?|Давай обсудим {w} на встрече.|
Сначала {w}, потом всё остальное.|Он прислал {w} без пояснений.|Такой {w} нам не подойдёт.|Это был лучший {w} за год.""",
 "gen": """Без {w} мы дальше не пойдём.|Из-за {w} всё встало на два дня.|У этого {w} нет описания.|
До {w} осталось меньше недели.|После {w} всё пошло быстрее.|Я не вижу {w} в списке.|Для {w} нужен отдельный человек.|
Вместо {w} он прислал какую-то картинку.|Мне не хватает {w}, чтобы закончить.|Около {w} стоит странная пометка.|
Он боится {w} как огня.|Половина {w} уже готова.""",
 "dat": """По {w} вопросов больше нет.|К {w} мы вернёмся завтра.|Я добавил к {w} пару строк.|Благодаря {w} мы успели.|
Судя по {w}, всё идёт по плану.|Мы долго шли к {w}.|Он не рад {w}, но согласился.|Присмотрись к {w}, там ошибка.""",
 "ins": """С этим {w} надо что-то делать.|Я доволен {w}, оставляем так.|Перед {w} проверь всё ещё раз.|
Он занимается {w} уже месяц.|Что случилось с {w} вчера вечером?|Мы следим за {w} каждый день.|
Над {w} работают три человека.|Разберись с {w} до пятницы.|Между {w} и запуском пройдёт неделя.""",
 "prep": """В этом {w} слишком много лишнего.|Расскажи о {w} подробнее.|На {w} это выглядит иначе.|
Я думал о {w} всю ночь.|В {w} нашли две ошибки.|При таком {w} мы не уложимся.|Об этом {w} знают все.|
В нашем {w} такого нет.|Он написал о {w} целую статью.""",
 "pl": """Эти {w} надо разобрать сегодня.|Все {w} лежат в общей папке.|Мои {w} никто не смотрел.|
Новые {w} появятся в среду.|Старые {w} можно удалить.|Какие {w} у нас остались?|Пришли мне {w} по почте.|
Такие {w} обычно никто не читает.|Он собирает {w} со всех отделов.|Наши {w} выросли вдвое.""",
 "genpl": """У нас слишком много {w}.|Не хватает {w}, чтобы решить.|Пять {w} уже готовы.|Из всех {w} этот худший.|
Без {w} отчёт пустой.|Сколько {w} ты успел посмотреть?|Половину {w} можно выбросить.|Он не любит {w}, ты знаешь.""",
 "fnom": """Эта {w} висит уже неделю.|Моя {w} почти готова.|Где {w}, которую я просил?|Вчерашняя {w} оказалась сложной.|
Такая {w} нам не нужна.|Последняя {w} была самой долгой.|Новая {w} появится завтра.""",
 "facc": """Возьми эту {w} на себя.|Я закрыл {w} ещё утром.|Покажи {w}, которую ты сделал.|Он забыл про {w} совсем.|
Надо доделать {w} до пятницы.|Перенеси {w} на следующую неделю.|Мы обсуждали {w} целый час.""",
 "fgen": """Без этой {w} ничего не выйдет.|У {w} нет исполнителя.|Из-за {w} мы потеряли день.|После {w} стало проще.|
Для {w} нужен доступ.|Я не нашёл {w} в списке.""",
 "fprep": """В этой {w} много непонятного.|Напиши о {w} в общий канал.|По этой {w} есть вопросы.|В {w} не хватает описания.|
Он сидит на {w} третий день.""",
 "fins": """С этой {w} я сам разберусь.|Над {w} работает Лена.|Я занят {w} до вечера.|Что не так с {w}?""",
 "adj": """Это слишком {w} вариант, давай другой.|Мне нужен {w} пример.|Он выбрал {w} путь.|Там стоит {w} цвет.|
Сделай {w} текст для кнопки.|Получился довольно {w} результат.|У него {w} подход к таким вещам.""",
 "adjf": """Это {w} версия, не трогай.|Нужна {w} кнопка внизу.|Там {w} картинка, поменяй.|У нас {w} сборка на этой неделе.|
Получилась очень {w} страница.""",
 "adjpl": """Это {w} настройки, их менять нельзя.|Там {w} значения, проверь.|Нужны {w} примеры для статьи.|
Мы взяли {w} цвета из макета.""",
 "inf": """Надо {w} это до вечера.|Я не успел {w} вчера.|Можешь {w} сам, без меня?|Давай попробуем {w} ещё раз.|
Кто будет {w} на этой неделе?|Он обещал {w} к пятнице.|Не забудь {w} перед уходом.|Мне лень {w}, сделаю завтра.|
Проще {w} заново, чем чинить.|Если не получится {w}, пиши мне.|Мы решили {w} после праздников.|Попроси Диму {w}, он умеет.""",
 "past": """Я вчера {w} и забыл сказать.|Он уже {w}, можно смотреть.|Кто это {w} без спроса?|Дима {w} ночью, пока все спали.|
Я случайно {w} не то.|Он {w} и ушёл домой.|Я только что {w}, обнови страницу.|Кажется, он {w} раньше нас.""",
 "pastpl": """Мы вчера {w} и забыли сказать.|Они уже {w}, можно смотреть.|Ребята {w} ещё на прошлой неделе.|
Мы случайно {w} не то.|Вы {w} или ещё нет?|Они {w} без нас, обидно.|Мы только что {w}, проверь.|Наконец-то {w}, выдыхаем.""",
 "we": """Завтра {w} и посмотрим, что выйдет.|Сейчас {w}, подожди минуту.|Давай {w} после обеда.|Мы {w} каждый вторник.|
Сначала {w}, потом пойдём пить кофе.|Обычно {w} вдвоём, так быстрее.""",
 "he": """Он {w} каждое утро, это привычка.|Она {w} быстрее всех.|Кто у нас {w} по пятницам?|Этот скрипт {w} сам, раз в час.|
Никто не {w}, все ждут.|Пусть {w}, раз вызвался.""",
 "i": """Я {w} вечером, сейчас некогда.|Сейчас {w} и вернусь.|Я {w} каждый день, надоело.|Завтра {w}, обещаю.|
Погоди, я {w} и отвечу.""",
 "imp": """{W} это, пожалуйста, до обеда.|{W} и напиши мне, что вышло.|Не тяни, {w} сейчас.|{W} сам, я занят.|
Сначала {w}, потом спрашивай.|Просто {w} и забудь.""",
 "word": """Ну {w}, что тут скажешь.|Он сказал {w} и вышел.|Это было {w}, честно.|Слушай, {w}, я не подумал.|
В общем {w}, идём дальше.|Она ответила {w} и всё.|Было очень {w}, мне понравилось.|Короче, {w}, так и запишем.""",
}
T = {k: [s.strip() for s in v.replace("\n", "").split("|") if s.strip()] for k, v in T.items()}

# Everyday sentences with no loanword and no term: plain words draw offers too («в сумку» → Zoom).
PLAIN = """Положи ключи в куртку, а не на полку.|Мы пошли на рынок за зеленью и сыром.|Забери посылку с почты до шести.|
Я оставил зонт в такси, жалко.|Купи по дороге хлеб, молоко и что-нибудь к чаю.|Собака опять стащила тапок с порога.|
В субботу едем к бабушке на дачу.|Сдай куртку в гардероб и поднимайся.|У соседей всю ночь гремела музыка.|
Мне нужна пара дней, чтобы прийти в себя.|Положи телефон в карман, уронишь.|Он пришёл на встречу с опозданием.|
Достань чемодан с верхней полки.|Перезвони маме, она волнуется.|Вечером сыграем в шахматы или в лото.|
Запиши номер на листок, я не запомню.|Я закинул вещи в стирку и забыл.|Поставь чайник, я скоро буду.|
На улице скользко, возьми другую обувь.|Мы сняли дом у озера на неделю.|Он положил кошелёк в рюкзак и ушёл.|
Вынеси мусор, когда пойдёшь гулять.|Билеты лежат в верхнем ящике стола.|Я записался к врачу на вторник.|
Дети слепили во дворе снеговика.|Захвати плед, в зале прохладно.|Сходи в аптеку, кончились таблетки.|
Мы встретились у фонтана в центре.|Положи сдачу в банку на полке.|Он уронил стакан и разбил тарелку.|
Поезд приходит на второй путь в семь.|Я потерял перчатку где-то в парке.|Занеси коробку в гараж, пожалуйста.|
Погладь рубашку, завтра собеседование.|Она связала шарф и две шапки.|В выходные красили забор у дома.|
Налей супа, я с утра ничего не ел.|Мы долго искали выход из торгового центра.|Забронируй столик на четверых у окна.|
Отнеси книги в библиотеку, срок вышел.|Я постелил ковёр в детской.|Он чинит велосипед в сарае.|
Положи фрукты в миску на столе.|Возьми с собой воду, идти далеко.|Соседка принесла пирог с капустой.|
Заправь машину, бак почти пустой.|Мы спустились к реке и развели костёр.|Повесь пальто на вешалку у двери.|
Я вспомнил про долг только сегодня.|Отправь открытку тёте на юбилей.|Они переехали в дом у вокзала.|
Проверь почтовый ящик, там квитанция.|Купили ёлку и два ящика мандаринов.|Сложи бельё в шкаф, пока не помялось.|
Мне пора бежать, автобус через пять минут.|Положи ложку и вилку справа от тарелки.|Он нёс тяжёлую сумку с рынка? Нет, пакет из магазина.|
Мы взяли напрокат лодку и поплыли к острову.|Открой окно, в комнате душно.|Запри калитку на ночь.|
Я заказал торт на день рождения сына.|Скатерть в пятнах, надо постирать.|В подъезде опять перегорела лампа.|
Поменяй батарейки в пульте.|Она подарила мне кружку с котом.|Захвати паспорт и полис.|Мы опоздали на паром на десять минут.|
Сложи карты обратно в коробку.|Я положил деньги на счёт утром.|Позови соседа, пусть поможет с диваном.|
Он рисует портреты на набережной.|Отрежь кусок сыра и хлеба.|Сними кастрюлю с плиты, убежит.|Мы спрятали подарки на балконе.|
Добавь в тесто щепотку соли.|Я видел лису возле старой мельницы.|Привези из отпуска магнит и чай.|
Положи салфетки рядом с приборами.|Сестра учит сына кататься на коньках.|Проводи гостей до остановки.|
Мы наняли мастера, он починил кран.|Запиши рецепт, пока я помню.|Он сторожит склад по ночам.|
В чулане нашёлся старый самовар.|Дай списать расписание электричек.|Кот уснул на тёплой батарее."""
PLAIN = [s.strip() for s in PLAIN.replace("\n", "").split("|") if s.strip()]

def soft_plural(stem):
    return "и" if stem[-1] in "гкхжшчщ" else "ы"

def shaped(kind, stem, rnd):
    """(the word, the kind of slot it fits) pairs for one stem."""
    if kind == "N":
        ov = "ей" if stem[-1] in "жшчщ" else "ов"
        return [(stem, "nom"), (stem + "а", "gen"), (stem + "у", "dat"), (stem + "ом", "ins"), (stem + "е", "prep"),
                (stem + soft_plural(stem), "pl"), (stem + ov, "genpl")]
    if kind == "J":
        return [(stem + "й", "nom"), (stem + "я", "gen"), (stem + "ю", "dat"), (stem + "ем", "ins"), (stem + "е", "prep"),
                (stem + "и", "pl"), (stem + "ев", "genpl")]
    if kind == "S":
        return [(stem + "ь", "nom"), (stem + "я", "gen"), (stem + "ю", "dat"), (stem + "ем", "ins"), (stem + "е", "prep"),
                (stem + "и", "pl"), (stem + "ей", "genpl")]
    if kind == "F":
        return [(stem + "а", "fnom"), (stem + "у", "facc"), (stem + soft_plural(stem), "fgen"), (stem + "е", "fprep"),
                (stem + "ой", "fins"), (stem + soft_plural(stem), "pl")]
    if kind == "A":
        return [(stem + "ый", "adj"), (stem + "ая", "adjf"), (stem + "ые", "adjpl")]
    pre = lambda: rnd.choice(["", "", "за", "по", "пере", "от", "про"])
    if kind == "V":
        return [(pre() + stem + "ить", "inf"), (pre() + stem + "ил", "past"), (pre() + stem + "или", "pastpl"),
                (pre() + stem + "им", "we"), (stem + "ит", "he"), (pre() + stem + "ь", "imp")]
    if kind == "W":
        return [(pre() + stem + "ать", "inf"), (pre() + stem + "ал", "past"), (pre() + stem + "али", "pastpl"),
                (stem + "аем", "we"), (stem + "ает", "he"), (stem + "аю", "i"), (pre() + stem + "ай", "imp")]
    if kind == "U":
        return [(stem + "уть", "inf"), (stem + "ул", "past"), (stem + "ули", "pastpl"), (stem + "ем", "we"),
                (stem + "у", "i"), (stem + "и", "imp")]
    if kind == "Y":
        return [(pre() + stem + "овать", "inf"), (pre() + stem + "овал", "past"), (pre() + stem + "овали", "pastpl"),
                (stem + "уем", "we"), (stem + "ует", "he"), (pre() + stem + "уй", "imp")]
    return [(stem, "word")] if re.fullmatch(r"[а-яё]+", stem) else []

def fill(template, word):
    return template.replace("{W}", word[:1].upper() + word[1:]).replace("{w}", word)

def is_ru(r):
    return r.get("lang") in (None, "ru")

def say(set_paths, per_shape=8, seed=24122026):
    """Sentences for `stage`: every form of every training word in several sentences, and everyday ones."""
    rnd = random.Random(seed)
    groups, by_stem, _ = split(set_paths)
    out, n = [], 0
    for fam in groups["train"]:
        for stem in fam:
            for kind in by_stem[stem]:
                for word, slot in shaped(kind, stem, rnd):
                    for template in rnd.sample(T[slot], min(per_shape, len(T[slot]))):
                        out.append({"id": f"l{n}", "text": fill(template, word), "word": word}); n += 1
    for s in PLAIN:
        out.append({"id": f"p{n}", "text": s}); n += 1
    return out

HELD_FRAMES = ["Слушай, а {w} — это вообще про что?", "Запиши себе: {w}, чтобы не забыть.", "Тут в заметке одно слово, {w}, и больше ничего.",
               "Вчера весь вечер только и слышал: {w} да {w}.", "Он долго молчал, потом сказал {w} и пошёл за кофе.",
               "Странно, но {w} у них считается нормой."]

def held(set_paths, seed=7):
    """The held words in frames the training sentences don't use."""
    rnd = random.Random(seed)
    groups, by_stem, _ = split(set_paths)
    out = []
    for fam in groups["held"]:
        for stem in fam:
            for kind in by_stem[stem]:
                for word, _ in shaped(kind, stem, rnd):
                    for i, f in enumerate(HELD_FRAMES):
                        out.append({"id": f"h-{word}-{i}", "text": f.replace("{w}", word), "word": word})
    return out

def rows(base, out_dir, say_path, stage_path, set_paths, seed=24122026):
    rnd = random.Random(seed)
    groups, by_stem, ends = split(set_paths)
    unseen = {norm(f) for g in ("test", "held") for fam in groups[g] for s in fam for k in by_stem[s] for f in forms(k, s, ends)}
    for path in set_paths:   # the bench's plain words too («сумку», «пару»)
        for line in open(path):
            for w in json.loads(line).get("plain", []):
                unseen.update(norm(t) for t in TOK.findall(w))
    clean = lambda text: not any(norm(t) in unseen for t in TOK.findall(text))
    said = {r["id"]: r for r in map(json.loads, open(say_path))}
    extra, kinds, other, beside = [], {"loan0": 0, "other0": 0, "term1": 0, "beside0": 0}, {}, []
    for line in open(stage_path):
        st = json.loads(line)
        s, text = said[st["id"]], st["rules"]
        if not clean(text): continue
        word = norm(s.get("word", ""))
        on = []
        for c in st["cands"]:
            if word and word in [norm(t) for t in TOK.findall(c["span"])]:
                on.append(c)
                extra.append({"text": text, "span": c["span"], "term": c["term"], "label": 0}); kinds["loan0"] += 1
            elif other.setdefault((c["span"].lower(), c["term"]), 0) < 2:
                # A word of the sentence around it: twice is enough, the sentences repeat.
                other[(c["span"].lower(), c["term"])] += 1
                extra.append({"text": text, "span": c["span"], "term": c["term"], "label": 0}); kinds["other0"] += 1
        if on: beside.append((text, on))
    # A real misheard term (the base set's own label 1 rows) with such a sentence beside it: yes to
    # the term, no to the loanword.
    terms = [r for r in map(json.loads, open(os.path.join(base, "train.jsonl"))) if is_ru(r) and r["label"] == 1
             and 15 <= len(r["text"]) <= 90 and r["text"].count(r["span"]) == 1 and clean(r["text"])
             and len(re.findall(r"[а-яё]", r["text"].lower())) > len(r["text"]) / 2]
    rnd.shuffle(terms); rnd.shuffle(beside)
    for r, (clause, on) in zip(terms, beside):
        t = r["text"].rstrip()
        if t[-1] not in ".!?…": t += "."
        text = f"{clause} {t}" if rnd.random() < 0.5 else f"{t} {clause}"
        extra.append({"text": text, "span": r["span"], "term": r["term"], "label": 1}); kinds["term1"] += 1
        for c in on:
            if text.count(c["span"]) == 1 and c["term"] != r["term"]:
                extra.append({"text": text, "span": c["span"], "term": c["term"], "label": 0}); kinds["beside0"] += 1
    seen, uniq = set(), []
    for r in extra:
        k = (r["text"], r["span"], r["term"])
        if k not in seen: seen.add(k); uniq.append(r)
    rnd.shuffle(uniq)
    k = len(uniq) // 20
    train = [json.loads(l) for l in open(f"{base}/train.jsonl")] + uniq[k:]
    valid = [json.loads(l) for l in open(f"{base}/valid.jsonl")] + uniq[:k]
    rnd.shuffle(train)
    os.makedirs(out_dir, exist_ok=True)
    for name, data in [("train", train), ("valid", valid), ("loanwords", uniq)]:
        with open(f"{out_dir}/{name}.jsonl", "w") as o:
            o.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in data)
    for f in os.listdir(base):
        if "test" in f: shutil.copy(f"{base}/{f}", f"{out_dir}/{f}")
    print(kinds, "→", len(uniq), "new rows;", len(train), "train,", len(valid), "valid", file=sys.stderr)

def main():
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "split":
        groups, _, _ = split(args)
        for g, fams in groups.items():
            print(g, len(fams), "families:", " ".join("/".join(f) for f in fams))
    elif cmd == "say":
        for r in say(args): print(json.dumps(r, ensure_ascii=False))
    elif cmd == "held":
        for r in held(args): print(json.dumps(r, ensure_ascii=False))
    elif cmd == "rows":
        rows(args[0], args[1], args[2], args[3], args[4:])

if __name__ == "__main__":
    main()
