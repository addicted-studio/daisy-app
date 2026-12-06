# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Synthetic training pairs for Bloom: what Parakeet heard → how it is written.

    python3 -I gen_pairs.py OUT_DIR FLUIDAUDIOCLI [N] [SEED] [START]

Builds N phrases from the terms and frames below (none of the bench's own sentences),
voices each with `say` at a random rate, transcribes it with Parakeet v3 and writes
OUT_DIR/pairs.jsonl: {"id","say","gold","heard","ents"}. Nobody's real speech.
Resumable: phrases already in pairs.jsonl are skipped.
"""
import json, os, random, subprocess, sys

# (spoken, written, kind). Spoken is what a person says; written is what must appear.
TERMS = [
    ("и эн эн", "ИНН", "abbr"), ("о гэ эр эн", "ОГРН", "abbr"), ("о гэ эр эн и пэ", "ОГРНИП", "abbr"),
    ("ка пэ пэ", "КПП", "abbr"), ("бик", "БИК", "abbr"), ("эн дэ эс", "НДС", "abbr"),
    ("у эс эн", "УСН", "abbr"), ("снилс", "СНИЛС", "abbr"), ("оквэд", "ОКВЭД", "abbr"),
    ("егрюл", "ЕГРЮЛ", "abbr"), ("егрип", "ЕГРИП", "abbr"), ("о о о", "ООО", "abbr"),
    ("и пэ", "ИП", "abbr"), ("ка бэ ка", "КБК", "abbr"), ("октмо", "ОКТМО", "abbr"),
    ("эн дэ эф эл", "НДФЛ", "abbr"), ("эдо", "ЭДО", "abbr"), ("тэ зэ", "ТЗ", "abbr"),
    ("ка пэ", "КП", "abbr"), ("пэ эф эр", "ПФР", "abbr"), ("эф эн эс", "ФНС", "abbr"),
    ("эр эс бэ у", "РСБУ", "abbr"), ("эй пи ай", "API", "abbr"), ("пэ дэ эф", "PDF", "abbr"),
    ("си ар эм", "CRM", "abbr"), ("си эс ви", "CSV", "abbr"), ("пэ пэ тэ икс", "PPTX", "abbr"),
    ("эс кью эль", "SQL", "abbr"), ("кей пи ай", "KPI", "abbr"), ("эм вэ пэ", "MVP", "abbr"),
    ("фигма", "Figma", "brand"), ("ноушен", "Notion", "brand"), ("слак", "Slack", "brand"),
    ("зум", "Zoom", "brand"), ("гитхаб", "GitHub", "brand"), ("телеграм", "Telegram", "brand"),
    ("ватсап", "WhatsApp", "brand"), ("эксель", "Excel", "brand"), ("пауэрпоинт", "PowerPoint", "brand"),
    ("гугл драйв", "Google Drive", "brand"), ("гугл мит", "Google Meet", "brand"),
    ("версель", "Vercel", "brand"), ("страйп", "Stripe", "brand"), ("сентри", "Sentry", "brand"),
    ("джира", "Jira", "brand"), ("конфлюенс", "Confluence", "brand"), ("миро", "Miro", "brand"),
    ("чат джи пи ти", "ChatGPT", "brand"), ("клод", "Claude", "brand"), ("дейзи", "Daisy", "brand"),
    ("пиджо", "Pidgo", "brand"), ("карто", "Karto", "brand"), ("линкедин", "LinkedIn", "brand"),
    ("Сазанов", "Сазанов", "name"), ("Нестеров", "Нестеров", "name"), ("Бикбаев", "Бикбаев", "name"),
    ("Цхакая", "Цхакая", "name"), ("Гамкрелидзе", "Гамкрелидзе", "name"), ("Тбилиси", "Тбилиси", "name"),
    ("Батуми", "Батуми", "name"), ("Кутаиси", "Кутаиси", "name"),
]

# Ordinary sentences with words that look like a term or a brand. A pair with no term teaches the
# model to leave text alone. None of them is a bench trap.
PLAIN = [
    "Зуммер на кухне опять пищит без причины.", "Мир тесен, мы снова встретились в аэропорту.",
    "Курсор мыши дёргается, наверное, батарейка села.", "Гость опоздал на полчаса, но принёс торт.",
    "Опыт у неё большой, но зарплату просит скромную.", "Мне снилось, что я опоздал на поезд.",
    "Принцип простой: сначала думаем, потом делаем.", "Слаксы лучше погладить перед встречей.",
    "Канва для вышивки лежит в верхнем ящике.", "Асана в йоге называется поза горы.",
    "Хром на смесителе потускнел от воды.", "Питон в зоопарке спал весь день.",
    "Инна обещала перезвонить после обеда.", "Бик у быка, а у нас был обычный вторник.",
    "Зум на камере сломался, снимаю как есть.", "Сон был странный, но запомнился надолго.",
    "Ипотеку одобрили, переезжаем весной.", "Телеграмму дедушке отправили ещё утром.",
    "Редиску посадили рано, и она взошла.", "Карта лежит в бардачке, возьми её.",
]

# {t} is a term in the nominative. Frames are deliberately not the bench's sentences.
FRAMES = [
    "Уточни, пожалуйста, {t} у клиента.", "Я не нашёл {t} в документах.",
    "Давай обсудим {t} на созвоне.", "Ответ про {t} нужен до вечера.",
    "Коллеги спрашивали про {t} утром.", "Запиши: {t}, срок до понедельника.",
    "Это про {t}, а не про оплату.", "У нас вопрос по {t} и по срокам.",
    "Сначала {t}, потом всё остальное.", "Кто отвечает за {t} в этом проекте?",
    "Напомни мне завтра про {t}.", "В письме было {t}, проверь ещё раз.",
    "{t} и {u} нужны к четвергу.", "Сравни {t} с {u}, пожалуйста.",
    "Без {t} мы не успеем, а {u} подождёт.", "Пункт первый {t}, пункт второй {u}.",
]

def main():
    out_dir, cli = sys.argv[1], sys.argv[2]
    n = int(sys.argv[3]) if len(sys.argv) > 3 else 300
    rnd = random.Random(int(sys.argv[4]) if len(sys.argv) > 4 else 6122026)
    start = int(sys.argv[5]) if len(sys.argv) > 5 else 0
    os.makedirs(f"{out_dir}/wav", exist_ok=True)
    path = f"{out_dir}/pairs.jsonl"
    done = {json.loads(l)["id"] for l in open(path)} if os.path.exists(path) else set()
    with open(path, "a") as out:
        for i in range(n):
            frame = rnd.choice(FRAMES)
            t, u = rnd.sample(TERMS, 2)
            rate = rnd.choice([160, 180, 200, 220])
            pid = f"syn-{start + i:04d}"
            if pid in done:
                continue
            if start and rnd.random() < 0.15:
                say = gold = rnd.choice(PLAIN)
                ents = []
            else:
                say = frame.format(t=t[0], u=u[0])
                gold = frame.format(t=t[1], u=u[1])
                ents = [t[1]] + ([u[1]] if "{u}" in frame else [])
            wav = f"{out_dir}/wav/{pid}.wav"
            subprocess.run(["say", "-v", "Milena", "-r", str(rate), "-o", wav,
                            "--data-format=LEI16@16000", say], check=True)
            p = subprocess.run(["nice", "-n", "19", cli, "transcribe", wav, "--model-version", "v3"],
                               capture_output=True, text=True, check=True)
            heard = [x for x in p.stdout.splitlines() if x.strip()][-1].strip()
            out.write(json.dumps({"id": pid, "say": say, "gold": gold, "heard": heard,
                                  "ents": ents, "rate": rate}, ensure_ascii=False) + "\n")
            out.flush()
            os.remove(wav)

if __name__ == "__main__":
    main()
