# Bloom's bigger tests (18.12.2026)

The small tests (74 Russian names, 53 English, 38 held-out terms) could not rank classifiers: seven seeds of
one recipe spread 18–22 of 74. These are several times bigger, and nothing here is in any training set.

- `terms-ru.txt` → `corpus.jsonl`: 384 phrases written for the test (298 with a term from terms_v2.py, 86
  plain ones and traps), voiced by Milena on the M1, heard by Parakeet v3 (`raw.jsonl`), after Daisy's
  rules (`rules.jsonl`). Score: `python3 -I score.py big/corpus.jsonl big/rules.jsonl OUT_0.5.jsonl`,
  where OUT comes from `cls_infer.py MODEL bloom-dict.tsv big/rules.jsonl OUT 0.5`.
- `names-big-ru.jsonl` (591 rows), `names-big-en.jsonl` (934): `cls_names_big.py`, names and sentences that
  are in neither cls_names.py nor cls_names_en.py. Count: `cls_names_eval.py MODEL FILE`. The English part is
  hard on purpose (Pidge, Stripey, Trella next to Pidgo, Stripe, Trello).
- `res/`: what the classifiers of 13–18.12 did. One voice, clean speech: easier than Egor's live phrases.
