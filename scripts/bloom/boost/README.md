# Dictionary in recognition (FluidAudio vocabulary boosting), 08.12.2026

FluidAudio can boost a custom vocabulary while Parakeet v3 transcribes (`--custom-vocab`): a second
CTC model spots the terms in the audio and swaps them into the transcript. That spotter
(parakeet-ctc-110m) is English, so:

- a **Latin** term works if its aliases are the Cyrillic forms Parakeet writes: `Slack: слак`,
  `Notion: ноушен, ноушене…` → «в Слаки» becomes «в Slack»
- a **Cyrillic** term (ИНН, ОКВЭД, surnames) can't be boosted: the English tokenizer can't spell it.
  Those stay with the rules and Bloom

`vocab_boost.txt`: the 140 Latin terms of `terms_v2.py` plus the held-out bench's, each with its spoken
form and a few case endings as aliases (a person's real vocabulary would be far shorter).

## Thresholds

With FluidAudio's defaults a vocabulary this size fires everywhere: «нужен» → Notion, «слишком» →
Slack, «Мир» → Miro (held-out: 7 of 10 traps changed, 32 false terms, WER 25.9%). What works:

    --vocab-min-similarity 0.80 --vocab-spotter-min-sim 0.9 --vocab-spotter-min-sim-multi 0.9

Then it only fixes brands (Dropbox, Discord, Shopify, Tilda, YouTube, Bitrix, JSON, Slack, Jira,
Confluence, LinkedIn, Claude) and its two remaining false swaps («Карта» → Karto, «Слаксы» → Slack)
are real words, which `guard.py` puts back. Boosted output loses some punctuation.

## Result (see ../results-2026-12-08.txt)

| | main WER | main terms | held-out WER | held-out terms | traps changed |
|---|---|---|---|---|---|
| rules | 19.8% | 29/62 | 17.3% | 19/38 | 0 |
| cloud LLM | 15.6% | 36/62 | 13.2% | 24/38 | 1 |
| boost + guard + rules | 19.1% | 34/62 | 16.5% | 22/38 | 0 |
| boost + rules + Bloom v1 + guard | 14.9% | 43/62 | 16.5% | 19/38 | 1 |

Boosting is safe with the guard and helps on brands nobody trained for, but only on Latin ones. On
new words the cloud LLM is still best.
