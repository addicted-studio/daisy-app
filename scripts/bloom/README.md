# Bloom bench

Bloom is the working name for Daisy's own correction model on top of the speech recogniser
(Egor, 06.12.2026). This bench is step 1 of its plan: measure what Parakeet v3 hears and how much
Daisy's built-in rules already fix, so a model can later be compared against both.

## Files

- `corpus.jsonl`: phrases, one JSON object per line: `id`, `say` (what the voice reads: «и эн эн»),
  `gold` (how it is written: «ИНН»), `ents` (the words that must come out exactly). Phrases with empty
  `ents` are traps: ordinary Russian words that look like an abbreviation or a brand. A column that
  changes a trap is making false substitutions. Synthetic: nobody's real dictation
- `run.sh`: voices every phrase with `say` (Milena by default, `BLOOM_VOICE` to change), transcribes it with
  FluidAudio's CLI on Parakeet v3, applies `BrandCorrections` then `SpokenAbbreviations` (the order
  `DictationPaste.correct` uses), and scores
- `rules.swift`: the tiny CLI that applies those two rules, compiled from DaisyCore's own sources
- `score.py`: WER (case and punctuation ignored), exact entities, harmed traps; then every phrase the
  last column still gets wrong
- `raw.jsonl`, `rules.jsonl`, `results-2026-12-06.txt`: the first run
- `llm.jsonl`, `llm-bench-2026-12-06.txt`: the same Parakeet output through the app's own
  «Fix dictation by context» (`--daisy-dictation-cleanup-bench` on Daisy Subscription, synthetic terms,
  no deadline). Rejected or timed-out answers count as the rules' text, as in the app
- `gen_pairs.py`: synthetic training pairs `heard → gold` from term × frame, none of the bench's sentences

## Run of 06.12.2026

| column | WER | entities | traps harmed |
|---|---|---|---|
| Parakeet v3 | 24.0% | 14/62 | 0/5 |
| + rules | 19.8% | 29/62 | 0/5 |
| + LLM cleanup | 15.6% | 36/62 | 1/5 («зуммер» → Zoom) |

## Not covered yet

- The person's vocabulary (none is applied)
- Real voices: one synthetic voice reads clearly and the same way every time
- English phrases

## Synthetic pairs of 06.12.2026

`pairs-2026-12-06.jsonl`: 300 phrases from `gen_pairs.py` (Milena, rates 160–220). Parakeet wrote 98 of
377 terms right. Never right: Figma, Slack, Claude, ChatGPT, Jira, Confluence, LinkedIn, Google Drive,
Sentry, БИК, ЕГРИП, ЕГРЮЛ, ОКВЭД, Сазанов, Бикбаев. Frames put every term in the nominative, so names
after «про», «без», «по» read ungrammatically; one voice only.

## Bloom v0 and v1 (07.12.2026)

A LoRA adapter (8M parameters, 16 layers) on `mlx-community/Qwen3.5-4B-MLX-4bit`, the local model
Daisy already ships (`ModelsManifest.json`). It sits after the rules: input is `rules.jsonl`. Trained
with `mlx_lm lora` on this Mac; adapters are in `adapters-v0/`, `adapters-v1/` (gitignored, 31 MB each).
Run: `python -I bloom_infer.py adapters-v1 rules.jsonl out.jsonl` (needs mlx-lm).

| column | WER | entities | traps harmed | where |
|---|---|---|---|---|
| Parakeet v3 | 24.0% | 14/62 | 0/5 | Mac |
| + rules | 19.8% | 29/62 | 0/5 | Mac |
| + LLM cleanup (Daisy Subscription) | 15.6% | 36/62 | 1/5 | cloud, ~1.1 s |
| + Bloom v0 | 45.5% | 40/62 | 4/5 | Mac, ~0.9 s |
| + Bloom v1 | **13.5%** | **46/62** | 2/5 | Mac, ~0.8 s |

- **v0**: 1500 pairs from `gen_pairs.py`, 16 frames. It learned the frames by heart and wrote them over
  real speech («Мы на УСН…» → «Мы не успеем, а НДС подождёт»). Templates are the wrong data
- **v1**: 948 varied sentences written by the same local Qwen (`gen_sentences.py`, a third with no term
  at all), voiced by `voice_pairs.py`, plus 150 v0 pairs. lr 5e-5, 400 steps, batch 2 × 2
- v1's traps: «Опыт показывает» → «ОКВЭД показывает» (a real false substitution); «принес» → «принёс»
  (only ё). Other inventions: «сиар эм» → «Slack, ЭДО», «Регистрируй П» → «Регистрирую ЕГРЮЛ»
- Caveats: one synthetic voice for training and bench; the bench's surnames are among the training
  terms; 42 phrases is a small bench

## Bloom v3: candidates by sound (08.12.2026)

Bloom no longer guesses terms from memory. `candidates.py` matches every 1–3-word span (and glued
capitals) against a dictionary by a sound key: Cyrillic letter names for capitals, Latin
transliteration, voiced → voiceless, merged vowels, word stems for Russian endings. The prompt lists
the candidates («НДС и → НДС; …»), and Bloom only decides whether one fits. A phrase with no
candidates skips the model. A new term needs a dictionary line, not retraining.

- Dictionary: `bloom-dict.tsv` (spoken form, written form; 220 entries incl. the held-out terms)
- Data: `pairs-v3-train-2026-12-08.jsonl` / `-valid-` (4.6k + 192 voiced pairs, 51% teach "change nothing",
  incl. lookalikes such as «карта», «зуммер»)
- Training: lr 5e-5, batch 2 × 2, 600 steps; checkpoint 200 is kept in `adapters-v3/` (gitignored).
  Steps 400 and 600 were no better (`results-2026-12-08.txt`)
- Run: `python -I bloom3_infer.py adapters-v3 bloom-dict.tsv rules.jsonl out.jsonl`

| column | main WER | main entities | held-out WER | held-out entities | traps harmed | false subst. |
|---|---|---|---|---|---|---|
| + rules | 19.8% | 29/62 | 17.3% | 19/38 | 0 / 0 | 6 |
| + LLM cleanup (cloud) | 15.6% | 36/62 | 13.2% | 24/38 | 1 / 0 | 6 / 6 |
| + Bloom v1 | 13.5% | 46/62 | 16.9% | 20/38 | 1 / 3 | 15 / 12 |
| + Bloom v3 | **12.5%** | **48/62** | **12.8%** | **27/38** | 0 / 1 | 7 / 4 |
| + Bloom v3 + guard | 12.5% | 44/62 | 13.6% | 25/38 | 0 / 1 | 5 / 3 |

- v3 is the first local column that beats the cloud LLM on terms it never saw in training
- Left: «Карта» → Karto (the trap it still fails); surnames lose their case («Горбунову» → «Горбунов»);
  ФСС → ФНС; «КПИ» → «КП и»
- Speed: ~1.5 s median per phrase with candidates on this Mac (2.8 s under memory pressure)
- Caveats: 4.8k pairs, not the planned 20–50k; one synthetic voice; small benches

## Case endings and Bloom v4 (09.12.2026)

`candidates.py` now gives the term the ending the speaker said («Горбунову», «ОКВЭДы», «МРОТа»; not
for letter-spelled abbreviations, where «кбэка» ends in a letter name) and drops a term the text
already has, so «Шевчуку и» no longer offers Шевчук and eats the «и». Bloom v3 with it
(`bloom-v3-inflect.jsonl`): main 12.5% / 49 of 62, held-out 14.4% / 26 of 38. Names now keep their
case; the held-out drop is two phrases (Trello, ОСНО) where the shorter candidate span changed v3's answer.

**v4 did not work.** `build_v4.py` grew the set to 20k: the 4.3k voiced pairs plus 15.7k text
pairs, each a voiced sentence with another term of the same kind swapped in, written the way
Parakeet heard that term. v4 (1200 steps) and v4b (hearings that swallowed a neighbour word
filtered out, 800 steps) were both worse than v3: main 13.2–15.3%, held-out 14.0–15.2%, and new
false substitutions («Телеграмма» → Telegram, «Слаксы» → Slack, ЭДО → Notion). A swapped term
often makes no sense in its sentence («выполнять Canva»), so the model learns to take the
candidate regardless of meaning. Kept: Bloom v3. More data has to be real sentences, not swaps.

## Bloom v5: more voiced pairs, on the second Mac (09.12.2026)

The second Mac (M1, 8 GB, `egor@Egors-MacBook-Air.local`, Remote Login with this Mac's key) did all
of it: the local Qwen wrote 3,836 new whole sentences (`gen_sentences.py … v3`: names and word-like
abbreviations in any case, «ЕГРЮЛа», «ОКВЭДом»; 1,069 with no term), Milena read them, Parakeet
heard them (`pairs-v5-2026-12-09.jsonl`). `build_v5.py` is v3's recipe on all 8.2k voiced pairs.
LoRA training fits on the M1 with batch 1 × 4 and grad checkpointing (~10 min per 100 steps).
Checkpoint 400 is in `adapters-v5/` (gitignored). The scripts on the M1 live in `~/bloom`.

| column (run on the M1) | main WER | main entities | held-out WER | held-out entities | traps | false subst. |
|---|---|---|---|---|---|---|
| Bloom v3 | 12.2% | 50/62 | 14.0% | 26/38 | 0 / 1 | 6 / 7 |
| Bloom v5, step 400 | 13.5% | 49/62 | 13.6% | **29/38** | 0 / 1 | 5 / 6 |
| Bloom v5, step 600 | 12.2% | 47/62 | 13.6% | 26/38 | 0 / 1 | 6 / 4 |

Twice the voiced data is a tie with v3: every difference is one to three phrases. The benches
(42 + 36 phrases, one synthetic voice) can no longer tell these models apart. Before more training,
the bench needs real voices: phrases Egor reads himself, or recordings from Daisy with his consent.

## Live voice (09.12.2026)

Egor read 50 bench phrases (`live/phrases.jsonl`: 36 held-out incl. 10 traps, 14 from the main
bench) on `live/index.html` (served by `live/server.py`; recordings stay in `live/rec/`, gitignored).
`live/eval_live.sh` runs the rest on the M1. Results in `results-live-2026-12-09.txt`:

| column | WER | entities |
|---|---|---|
| Parakeet v3 | 20.7% | 7/53 |
| + rules | 19.2% | 27/53 |
| + Bloom v3 | 12.4% | 42/53 |
| + Bloom v5 | **10.9%** | **46/53** |

- On a real voice v5 is clearly ahead of v3, unlike on the synthetic benches. It also keeps «Карта»
  (v3 writes Karto). v5's one real harm: «облез» heard as «об лес» was dropped
- The «harmed» column counts any word change on a trap phrase, including fixes («зумер» → «зуммер»)
- The spelling guard hurts on live speech (v5 46 → 38 entities): it reverts right fixes whose
  heard form is a Russian word. Leave it off
- Left: «Ннн» for ИНН (no candidate), «горниб» for ОГРНИП, «Джипяти» for ChatGPT, «Амацрм» for amoCRM,
  «в центре» for Sentry; НКО → РКО (both are candidates, Bloom picked the wrong one)
