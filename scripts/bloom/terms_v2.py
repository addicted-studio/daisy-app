# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Terms and look-alike words for Bloom v2.

v1 learned the 63 terms it saw and nothing else (held-out bench, 07.12). v2 sees many more, so it
can learn the pattern rather than the list. Nothing from corpus-heldout.jsonl is here: that bench
stays a test of terms the model has never seen.
"""
from gen_pairs import TERMS as V1

MORE = [
    # abbreviations, letter by letter or as a word
    ("эр ка о", "РКО", "abbr"), ("пэ тэ эс", "ПТС", "abbr"), ("о эс а гэ о", "ОСАГО", "abbr"),
    ("каско", "КАСКО", "abbr"), ("эм эф ц", "МФЦ", "abbr"), ("гибэдэдэ", "ГИБДД", "abbr"),
    ("эр эф", "РФ", "abbr"), ("эс эн гэ", "СНГ", "abbr"), ("вэ эн жэ", "ВНЖ", "abbr"),
    ("эн дэ", "НДА", "abbr"), ("гэ эр", "HR", "abbr"), ("си и о", "CEO", "abbr"), ("си ти о", "CTO", "abbr"),
    ("пи эм", "PM", "abbr"), ("кью эй", "QA", "abbr"), ("ю экс", "UX", "abbr"), ("эс ди кей", "SDK", "abbr"),
    ("эс эм эс", "SMS", "abbr"), ("ви пи эн", "VPN", "abbr"), ("ю эр эль", "URL", "abbr"),
    ("эйч ти эм эль", "HTML", "abbr"), ("си эс эс", "CSS", "abbr"), ("ай ос", "iOS", "abbr"),
    ("эс эй эй эс", "SaaS", "abbr"), ("би ту би", "B2B", "abbr"), ("эр о ай", "ROI", "abbr"),
    ("кью эр", "QR", "abbr"), ("ю эс би", "USB", "abbr"), ("пэ эр", "PR-отдел", "abbr"),
    ("эй ай", "AI", "abbr"), ("эм эль", "ML", "abbr"), ("эл эл эм", "LLM", "abbr"), ("джи пи ю", "GPU", "abbr"),
    ("ти ди эс", "TDS", "abbr"), ("ай би эй эн", "IBAN", "abbr"), ("свифт", "SWIFT", "abbr"),
    ("эн эф си", "NFC", "abbr"), ("о кей ар", "OKR", "abbr"), ("эс эл эй", "SLA", "abbr"),
    # brands and products
    ("тимс", "Teams", "brand"), ("аутлук", "Outlook", "brand"), ("джимейл", "Gmail", "brand"),
    ("ворд", "Word", "brand"), ("кейнот", "Keynote", "brand"), ("айклауд", "iCloud", "brand"),
    ("эйрдроп", "AirDrop", "brand"), ("фейстайм", "FaceTime", "brand"), ("спотифай", "Spotify", "brand"),
    ("нетфликс", "Netflix", "brand"), ("инстаграм", "Instagram", "brand"), ("тикток", "TikTok", "brand"),
    ("реддит", "Reddit", "brand"), ("убер", "Uber", "brand"), ("эйрбиэнби", "Airbnb", "brand"),
    ("букинг", "Booking", "brand"), ("амазон", "Amazon", "brand"), ("озон", "Ozon", "brand"),
    ("вайлдберриз", "Wildberries", "brand"), ("авито", "Avito", "brand"), ("кинопоиск", "Кинопоиск", "brand"),
    ("постман", "Postman", "brand"), ("докер", "Docker", "brand"), ("кубернетис", "Kubernetes", "brand"),
    ("терраформ", "Terraform", "brand"), ("графана", "Grafana", "brand"), ("постгрес", "Postgres", "brand"),
    ("монго", "MongoDB", "brand"), ("суперсет", "Superset", "brand"), ("линеар", "Linear", "brand"),
    ("кликап", "ClickUp", "brand"), ("эйртейбл", "Airtable", "brand"), ("зэпиер", "Zapier", "brand"),
    ("хабспот", "HubSpot", "brand"), ("сейлсфорс", "Salesforce", "brand"), ("мейлчимп", "Mailchimp", "brand"),
    ("канва", "Canva", "brand"), ("фреймер", "Framer", "brand"), ("вебфлоу", "Webflow", "brand"),
    ("вордпресс", "WordPress", "brand"), ("клаудфлер", "Cloudflare", "brand"), ("нетлифай", "Netlify", "brand"),
    ("хероку", "Heroku", "brand"), ("гитлаб", "GitLab", "brand"), ("битбакет", "Bitbucket", "brand"),
    ("ксикод", "Xcode", "brand"), ("свифт ю ай", "SwiftUI", "brand"), ("котлин", "Kotlin", "brand"),
    ("тайпскрипт", "TypeScript", "brand"), ("некст джи эс", "Next.js", "brand"), ("реакт", "React", "brand"),
    ("джемини", "Gemini", "brand"), ("перплексити", "Perplexity", "brand"), ("курсор ай ди и", "Cursor IDE", "brand"),
    ("опен эй ай", "OpenAI", "brand"), ("антропик", "Anthropic", "brand"), ("эпл", "Apple", "brand"),
    ("самсунг", "Samsung", "brand"), ("айфон", "iPhone", "brand"), ("айпад", "iPad", "brand"),
    ("макбук", "MacBook", "brand"), ("эйрподс", "AirPods", "brand"), ("гармин", "Garmin", "brand"),
    ("страва", "Strava", "brand"), ("тинькофф", "Тинькофф", "brand"), ("сбер", "Сбер", "brand"),
    ("пэйпал", "PayPal", "brand"), ("ревелют", "Revolut", "brand"), ("вайз", "Wise", "brand"),
    ("апп стор", "App Store", "brand"), ("гугл плей", "Google Play", "brand"), ("тест флайт", "TestFlight", "brand"),
    # people and places
    ("Кузнецов", "Кузнецов", "name"), ("Лебедева", "Лебедева", "name"), ("Мамедов", "Мамедов", "name"),
    ("Хачатурян", "Хачатурян", "name"), ("Джапаридзе", "Джапаридзе", "name"), ("Беридзе", "Беридзе", "name"),
    ("Чавчавадзе", "Чавчавадзе", "name"), ("Нуриев", "Нуриев", "name"), ("Ковальчук", "Ковальчук", "name"),
    ("Ткаченко", "Ткаченко", "name"), ("Сафронова", "Сафронова", "name"), ("Зурабишвили", "Зурабишвили", "name"),
    ("Мцхета", "Мцхета", "name"), ("Гудаури", "Гудаури", "name"), ("Алматы", "Алматы", "name"),
    ("Ташкент", "Ташкент", "name"), ("Белград", "Белград", "name"), ("Лимасол", "Лимасол", "name"),
    ("Дубай", "Дубай", "name"), ("Бангкок", "Бангкок", "name"),
]

TERMS = list(V1) + MORE

# Real Russian words a model like v1 turned into terms, and their neighbours. Sentences with these
# and no term teach it to leave them alone.
LOOKALIKES = ["опыт", "карта", "слаксы", "снился", "снилось", "зуммер", "мир", "курсор", "хром", "гость",
              "канва", "асана", "питон", "редиска", "телеграмма", "бик", "инна", "ипотека", "принцип",
              "озон", "ворд", "реакция", "свифт", "кликать", "докер", "линия", "слово", "клод", "сбор",
              "вайс", "зум", "эпос", "окно", "кадр", "пиджак", "картон", "сантехник", "эдем", "ника"]
