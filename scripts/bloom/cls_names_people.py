# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""The other side of cls_names_more.py (18.12): after it the classifier stopped writing a person from the
dictionary the way the user spells them (Kiran stayed Kiran with Ciaran in the dictionary, Dimitri stayed with
Dmitri there). A colleague's name is what people add first, so here are label 1 rows where the term is a
person's name and the heard word is its plain spelling, in the same kind of sentences the refused names sit
in. None of the names is in bloom-dict-en.tsv, so the English bench stays unseen.

    python -I cls_names_people.py BASE_DATA OUT_DIR
"""
import json, os, random, shutil, sys

PAIRS = """Aisling:Ashling,Ashlyn|Eoin:Owen,Oin|Caoimhe:Keeva,Kweeva|Sinead:Shinade,Shanaid|Oisin:Osheen,Ocean|
Grainne:Gronya,Grania|Maeve:Mave,Maive|Ruairi:Rory,Ruri|Mateusz:Matays,Matteush|Agnieszka:Agneshka,Agnieshka|
Katarzyna:Katajina,Katarina|Zbigniew:Zbignev,Sbignev|Dmytro:Dimitro,Dmitro|Sergei:Sergey,Sergay|Aleksei:Alexey,Alexei|
Yevgeny:Evgeny,Evgeni|Huong:Hwong,Hong|Xiaoming:Shaoming,Showming|Zhang:Jang,Chang|Bjorn:Byorn,Beyorn|
Jorge:Horhay,Hor hey|Javier:Havier,Haviair|Guillermo:Giyermo,Gilermo|Thierry:Tierry,Terry|Benoit:Benwa,Ben wa|
Francois:Franswa,Fran swa|Joerg:Yorg,York|Giuseppe:Juseppe,Jusepe|Chiara:Kiara,Kiera|Gianluca:Janluca,John Luca|
Akhil:Akeel,Akil|Sanjay:Sunjay,Sanjai|Deepika:Dipika,Deepica|Kwame:Kwami,Kwamay|Ngozi:Engozi,Nagozi|
Tariq:Tarik,Tarek|Khalid:Kalid,Halid|Yusuf:Yousef,Yusef|Ayesha:Aisha,Aiesha|Mehmet:Memet,Mehmed|
Katja:Katya,Katia|Maciej:Machey,Machek|Jakub:Yakub,Jacob|Lukasz:Lukash,Wukash|Malgorzata:Malgojata,Mawgojata|
Anh:Ahn,Ann|Hyun:Hyoon,Hune|Seo-yeon:Soyon,So yeon|Tomasz:Tomash,Thomas|Rafael:Raphael,Rafiel"""
S = """Did {n} finish the report by Friday?|{n} is on his way to the meeting.|{n} just moved to a new team.|Ask {n} to review the contract.|
I'll forward this to {n} tonight.|{n} said the launch is on Tuesday.|Can you add {n} to the call?|Thanks to {n} for the quick fix.|
{n} and I will take the client call.|Send the invoice to {n}, please.|{n} is out of office until Monday.|I talked to {n} about the budget.|
Let {n} know when the build is ready.|{n} owns this project from now on."""

def main():
    base, out = sys.argv[1:3]
    rnd = random.Random(1812202612)
    sentences = [x.strip() for x in S.replace("\n", "").split("|") if x.strip()]
    extra = []
    for pair in PAIRS.replace("\n", "").split("|"):
        term, heard = pair.split(":")
        for h in heard.split(","):
            for s in rnd.sample(sentences, 5):
                extra.append({"text": s.format(n=h), "span": h, "term": term, "label": 1, "lang": "en"})
    rnd.shuffle(extra)
    k = len(extra) // 20
    train = [json.loads(l) for l in open(f"{base}/train.jsonl")] + extra[k:]
    valid = [json.loads(l) for l in open(f"{base}/valid.jsonl")] + extra[:k]
    rnd.shuffle(train)
    os.makedirs(out, exist_ok=True)
    for name, rows in [("train", train), ("valid", valid)]:
        with open(f"{out}/{name}.jsonl", "w") as o:
            o.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in rows)
    for f in os.listdir(base):
        if "test" in f:
            shutil.copy(f"{base}/{f}", f"{out}/{f}")
    print(len(extra), "people kept,", len(train), "train")

if __name__ == "__main__":
    main()
