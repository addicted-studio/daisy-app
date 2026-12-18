# Three measurements on the M1, 18.12.2026

Egor asked what else could make dictation write terms right. All three ran on the second Mac (`~/bloom/asr`,
`~/bloom/mleval`), on his 50 live phrases (`live/`) and the big test (`big/`, 384 voiced phrases). Numbers:
`results-2026-12-18.txt`.

1. **The dictionary as Parakeet's custom vocabulary** (`fluidaudiocli --custom-vocab`, `asr1.sh`). Terms right
   97 → 122 of 298, but 11–14 of 86 plain phrases spoiled («с грантов» → «Сазанов», «с НДС» → «СНИЛС») and WER
   up. Rules and Bloom after plain Parakeet give 263 with 2 spoiled. Not worth it.
2. **GigaAM v3** (e2e RNNT and CTC, `giga.sh`; official code from github.com/salute-developers/GigaAM, no ffmpeg
   on the M1, so the script reads the wavs itself). Alone it hears Egor better: WER 16.3% against 20.7%, terms
   31 of 53 against 7. After Daisy's rules and Bloom the order turns: Parakeet 43 of 53 and 263 of 298, GigaAM
   40–41 and 232–243, WER level. Bloom was trained on what Parakeet mishears; GigaAM is Russian only. No switch.
3. **Why Bloom misses terms in other languages** (`ml_miss.py`, cls9-c2 on `ml/LANG/heldout.jsonl`). Spanish and
   French lose 20 and 23 terms because nothing in the heard text sounds like the term («Le commandant» for
   Vinted), and only 6 and 4 because the classifier refused. German, Italian, Portuguese, Polish, Ukrainian:
   2–3 refused each. So more classifier training buys little there; the loss is in what Parakeet hears.
   Japanese, Korean, Chinese were not run: the M1 has no `icu` module.
