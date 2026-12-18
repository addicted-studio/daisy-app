# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""cls_names.py for English (17.12): people, pets and bots whose names only sound like a term in
bloom-dict-en.tsv («our bot Jerry» → Jira, «Kira» → Miro), label 0, and as many label 1 rows with English
words really misheard, in plain work sentences. Test names and sentences never meet the training part.

    python -I cls_names_en.py BASE_DATA OUT_DIR     (BASE_DATA = the Russian names set; writes train, valid,
                                                    names-test-en .jsonl; names-test is copied through)
"""
import json, os, random, shutil, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidates import Dictionary

NAMES = """Jerry Gerry Jira Kira Keira Mira Myra Miro Mike Mickey Nick Nico Nora Lina Linus Lionel Lena Leah Zoe Zoey Sammy
Sam Sally Slade Slack Jack Jake Jade Jess Jessie Josh Joey Jo Gemma Jemma Jim Jimmy Gina Tina Tim Timmy Terry Teddy Ted
Rick Ricky Rex Rita Rosie Ross Max Maxie Mark Marty Martha Molly Milo Miles Mila Mona Noah Nola Notty Neil Nell Ollie
Oscar Otto Olive Penny Percy Peggy Pip Piper Pixie Riley Ruby Rudy Sadie Shira Sierra Sienna Stella Stevie Sky Skye
Toby Tony Tom Tommy Vinnie Vera Vicky Walter Wes Willa Willow Winnie Zack Zara Zed Ziggy Coco Cody Cole Connie Corey
Kitty Kirby Kelly Kenny Kevin Kiki Lola Lou Lucy Luke Lulu Maddie Mabel Mia Bella Benny Betty Billy Bobby Buddy Charlie
Daisy Dexter Dina Dino Doug Eddie Ella Ellie Elsa Emma Finn Fiona Frankie Gary Gigi Gus Harry Hank Holly Iris Ivy Izzy""".split()
WHO = """Our bot {n} answers clients too dryly.|Can you teach our assistant {n} to keep it short?|My cat {n} knocked the vase over again.|
Our dog {n} loves walks by the sea.|{n} won't come today, he's sick.|{n} already left, he'll be here in an hour.|
{n} said he agrees to our terms.|{n} called yesterday and said hi.|This is my friend {n}, we studied together.|
Meet {n}, our new designer.|Hi {n}, how are you doing?|{n}, please look at the last email.|Thanks, {n}, that helped a lot.|
My brother's name is {n}.|Our agent is called {n}, he writes to clients himself.|We named the puppy {n} after grandpa.|
When {n} comes, we'll start the meeting.|{n} and I are going there tomorrow.|Let {n} check the contract before Friday.|
I think {n} got upset after yesterday.|{n} has handled this client from the start.|The new intern is called {n}.|
{n} is cooking dinner for everyone tonight.|{n} sent the photos from the trip.|Ask {n} what she thinks about the price."""
WHO_TEST = """Look into our agent called {n} and tell me what to improve.|The bot {n} has been silent for two days.|
{n} handed the papers to the accountant.|The cat {n} is sleeping on the keyboard.|Listen, {n}, let's call tomorrow.|
{n}, my neighbour, is coming with us.|The assistant {n} answered the client on its own."""
WORK = """Put the task in {n} and ping me.|Open {n} and find yesterday's thread.|We've tracked this in {n} since last year.|
Drop the link to {n} in the chat.|Check what's in {n}.|We need to pay for {n} before the end of the month.|
I uploaded everything to {n}, take a look.|Go to {n} and change the password.|The bot writes reports to {n} every evening.|
Our agent pulls the data from {n}."""
INTERJ = "Yo Hey Wow Oops Yay Whoa Okay Alright Gosh Dude Bro Yikes".split()
INTERJ_S = ["{n}, subscribe to the channel.", "{n}, you're something else.", "That {n} line doesn't belong there.",
            "{n}, let's take it from the top.", "And at the end he goes: {n}, bye everyone."]

def split(s):
    return [x.strip() for x in s.replace("\n", "").split("|") if x.strip()]

def main():
    base, out = sys.argv[1:3]
    rnd = random.Random(17122026)
    d = Dictionary([tuple(l.rstrip("\n").split("\t")) for l in open("bloom-dict-en.tsv") if "\t" in l])
    terms = {t.lower() for _, t, *_ in [tuple(l.rstrip("\n").split("\t")) for l in open("bloom-dict-en.tsv") if "\t" in l]}
    # A name spelled exactly like a term (Jira, Miro, Slack) is the term in a work sentence: keep it out.
    names = sorted({n for n in NAMES if n.lower() not in terms}); rnd.shuffle(names)
    cut = len(names) // 5
    test_names, train_names = names[:cut], names[cut:]

    def offers(sentences, words, per):
        rows = []
        for w in words:
            for s in rnd.sample(sentences, min(per, len(sentences))):
                text = s.format(n=w)
                for span, term, _ in d.candidates(text):
                    if w.lower() in span.lower() and term.lower() != w.lower():
                        rows.append({"text": text, "span": span, "term": term, "label": 0, "lang": "en"})
        return rows

    neg = offers(split(WHO), train_names, 25) + offers(INTERJ_S, INTERJ, 5)
    test = offers(split(WHO_TEST), test_names, 7)
    train = [json.loads(l) for l in open(f"{base}/train.jsonl")]
    taken = {n.lower() for n in NAMES}
    heard = sorted({(r["span"], r["term"]) for r in train if r["label"] == 1 and r["span"].isascii()
                    and r["span"].replace(" ", "").isalpha() and r["term"].isascii() and len(r["span"]) > 3
                    and r["span"].lower() not in taken and r["span"].lower() != r["term"].lower()})
    work, pos = split(WORK), []
    for span, term in rnd.sample(heard, min(len(heard), max(1, len(neg) // 2))):
        for s in rnd.sample(work, 2):
            pos.append({"text": s.format(n=span), "span": span, "term": term, "label": 1, "lang": "en"})
    extra = neg + pos; rnd.shuffle(extra)
    k = len(extra) // 20
    valid = [json.loads(l) for l in open(f"{base}/valid.jsonl")] + extra[:k]
    train += extra[k:]; rnd.shuffle(train)
    os.makedirs(out, exist_ok=True)
    for name, rows in [("train", train), ("valid", valid), ("names-test-en", test)]:
        with open(f"{out}/{name}.jsonl", "w") as o:
            o.writelines(json.dumps(r, ensure_ascii=False) + "\n" for r in rows)
    shutil.copy(f"{base}/names-test.jsonl", f"{out}/names-test.jsonl")
    print(len(neg), "names refused,", len(pos), "terms kept,", len(train), "train,", len(test), "names test")

if __name__ == "__main__":
    main()
