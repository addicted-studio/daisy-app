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
