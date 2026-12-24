# Anglicisms bench

Does Daisy keep the English loanwords a Russian speaker says («ресерч», «задеплоил», «по ресерчу», «футер»),
and which step of a dictation spoils them when it doesn't (Egor, 24.12.2026)? This bench only measures.
Nothing here trains or changes the product.

## The set

- `ru.jsonl`: 176 synthetic phrases. Categories: `it` (IT slang), `inflect` (cases and verbs), `biz`
  (marketing and business), `daily` (everyday), `mixed` (English put in Latin letters), `trap` (a real
  term of the dictionary stands beside the loanword and must be written: Jira, Vercel, Figma…)
- `private/ru-real.jsonl`: 134 phrases from Egor's own dictations of 17–24.12.2026, with names of people,
  sums and anything personal taken out, plus `plain`: ordinary words Daisy once turned into a brand.
  **Private: `private/` is ignored here and never pushed.** It is kept in the local branch
  `claude/anglicisms-private`, with the results that quote those phrases

One JSON object per line:

- `gold`: the text as it should come out
- `anglicisms`: the loanwords in it, as written in `gold`
- `plain`: ordinary words in it that have been taken for a term («версию» → Vercel)
- `terms`: real terms that must be written (traps)
- `heard`: what a recogniser hands over, when it isn't `gold` (in traps the term in Cyrillic: «джиру»)
- `seen`: for a real phrase, what Daisy pasted at the time, when it got the word wrong
- `source`: `real` or `synthetic`; `category`

`lexicon.py` is the list of stems the real phrases were found with.

## The steps of a dictation

recogniser (Parakeet v3 on the Mac, or the cloud stream with the vocabulary as context) → rules
(`DictationPaste.correct`: the person's vocabulary, brands, abbreviations…) → Bloom (`BloomCandidates`
offers terms by sound, the classifier says yes or no, `isNeverATerm` stops plain words) → the cloud
polish («Fix dictation by context») with its check (`DictationCleanup`).

## Running it

Work files go to a run directory outside the repository (`$RUN` below); the person's vocabulary is
exported there too and is not part of the bench.

```
zsh build.sh $RUN/stage                      # the rules and Bloom's offers, from DaisyCore's sources
ANGL_VOCAB=$RUN/vocab.json $RUN/stage Daisy/Resources/bloom-dict.tsv < in.jsonl > stage.jsonl
python -I score_cls.py CLASSIFIER_DIR stage.jsonl scored.jsonl    # on the second Mac: mlx, torch
python3 -I bloom_apply.py scored.jsonl $RUN/text/bloom.jsonl
```

`in.jsonl` is `{"id","text"}` per phrase (`heard`, else `gold`). The result is checked against the app
itself: `Daisy --daisy-bloom-bench` on the same `rules` text gave the same 310 texts (24.12.2026,
1.0.8.87).

The cloud polish is the app's own bench, on Bloom's output, with the person's vocabulary as a real
dictation sends it and no deadline:

```
python3 -I chain.py cleanup-in $RUN/text/bloom.jsonl > corpus.jsonl
/Applications/Daisy.app/Contents/MacOS/Daisy --daisy-dictation-cleanup-bench corpus.jsonl --allow-cloud --with-terms --no-deadline > out.txt
python3 -I chain.py cleanup-out $RUN/text/cleanup.json out.txt    # prints ids that failed: run those again
```

The same bench on the polish model that runs on the Mac (it must be installed already), without
touching Settings: the two arguments at the end override the stored choice for that launch only.
Merge its output into `cleanup-local.json` beside `cleanup.json`:

```
/Applications/Daisy.app/Contents/MacOS/Daisy --daisy-dictation-cleanup-bench corpus.jsonl --with-terms --no-deadline \
    -daisy.summaryProvider daisyLocal -daisy.summaryProvider.own daisyLocal > out-local.txt
python3 -I chain.py cleanup-out $RUN/text/cleanup-local.json out-local.txt
```

The server refuses a burst of requests after about a hundred in a row (`failed`); the ones it refused
pass on a second run a minute later.

Recognisers, on phrases voiced by macOS (`tts.py`: Milena, two rates):

```
python3 -I tts.py $RUN/wav ru.jsonl private/ru-real.jsonl
zsh asr_parakeet.sh path/to/fluidaudiocli $RUN/wav $RUN/asr/parakeet.jsonl          # on the second Mac
$RUN/stage --terms Daisy/Resources/bloom-dict.tsv Daisy/Resources/bloom-dict-en.tsv > $RUN/terms.json
SONIOX_API_KEY=… node asr_soniox.mjs $RUN/wav $RUN/asr/soniox-terms.jsonl --terms $RUN/terms.json
SONIOX_API_KEY=… node asr_soniox.mjs $RUN/wav $RUN/asr/soniox.jsonl
```

A recogniser's text through the same steps (`chain.py prep`, then `stage`, `score_cls.py`,
`bloom_apply.py`, `chain.py join` into `$RUN/chain-<engine>/bloom.jsonl`, and the polish as above).

```
python3 -I report.py $RUN $RUN/terms.json ru.jsonl private/ru-real.jsonl > private/results.md
ANGL_PUBLIC=1 python3 -I report.py … > results.md     # the same without the lines that quote a real phrase
```

**Cost.** A cloud request with terms is billed mostly for the terms, not the sound: about $0.007 each with
the 431 terms of the app (Soniox console), so 620 clips are about $4.4, not the $0.07 their sound costs.
The run of 24.12.2026 counted sound only, sent 402 clips with terms (about $2.8) and stopped when the
balance ran out; the pass without terms was never run.

## The fix and the retraining (24.12.2026)

`results-2026-12-24-fix.md` has the figures. Bloom now leaves the loanwords of `BloomLoanwords.swift`
alone; `stage` marks an offer the list stops as `"loan"`, and `compare.py` counts every bench with the
list and without, for one classifier or several:

```sh
ANGL_STAGE=$W/stage python3 -I compare.py $W/terms.json ru.jsonl private/ru-real.jsonl -- old=$W/scored-old new=$W/scored-new
```

A scored folder holds `score_cls.py`'s output for the `stage` files of this set (angl), the word probe,
the held words and the four old benches of scripts/bloom (live, main, ho, big).

The classifier was also taught on loanwords (`scripts/bloom/cls_loanwords.py`: words split into test,
held and train families, so no word of this set is in the rows) and not taken: it fixed a fifth of the
held words and rewrote more names. `ml/*.jsonl` are 35 phrases each in Ukrainian, German, Spanish and
French with loanwords and no term; `ml_check.py` counts what a classifier swaps in them.

## A loanword written in English (24.12.2026)

`results-2026-12-24-latin.md`. `LatinLoanwords` (DaisyCore) writes «backlog» as «бэклог» where the word
stands alone in a Russian sentence; `stage` runs it as the last of the rules, and alone with `--latin`:

```sh
ANGL_VOCAB=$RUN/vocab.json $RUN/stage --latin < in.jsonl > out.jsonl    # {"id","text"} in and out
```

It is measured two ways: the cloud records before and after it (`report.judge`), and every change it
makes in texts where the English is right (this set's gold, the old benches, the dictation history).

## A real voice

`reading-ru.md` is 70 phrases to read aloud, `reading-ru.jsonl` their markup (`anglicisms`, `terms`,
`english` for English said on purpose). None is a phrase of Egor's.

Recording: QuickTime Player → File → New Audio Recording, the microphone the dictation uses, quality
Maximum; read as a dictation, without the numbers, two seconds of silence between phrases; a phrase read
wrong is read again whole. One file, kept outside git: `~/Develop/daisy-voice-bench/reading-ru.m4a`.
The sound is a person's voice: it stays on the two Macs and is never pushed.

Then, all on the Macs, no cloud:

1. `ffmpeg -i reading-ru.m4a -ac 1 -ar 16000 all.wav`, and `silencedetect=noise=-35dB:d=0.9` for the pauses
2. cut at the middle of each pause, 0.2 s of margin; 70 pieces expected. If the count differs (a phrase
   read twice, a pause inside one), Parakeet reads each piece and the pieces are matched to the 70 phrases
   by likeness of text in order; a repeated phrase keeps its last reading
3. `asr_parakeet.sh` on the pieces (the second Mac), then `stage`, `score_cls.py`, `bloom_apply.py` and the
   polish model of the Mac, as for the synthetic voice
4. `report.py` with `reading-ru.jsonl` as the set: loanwords spoiled by step, terms written, and the same
   phrases beside the synthetic voice's

## What it can't tell

- The voice is synthetic: clear, always the same, and it reads English words its own way. Daisy keeps no
  sound of dictations, so there is no real voice saying these phrases
- The real phrases are what Daisy pasted and Egor kept: words it spoiled beyond recognition are
  under-counted, and words it kept are over-counted
- The dictation history holds the pasted text; only the voice-profile corpus (the last 16,000
  characters) holds the text before Bloom
