#!/bin/zsh
# 18.12: wavs for the big test (kept this time), then Parakeet with the dictionary as custom vocabulary, on the big test and Egor's live phrases.
cd ~/bloom; mkdir -p asr/bigwav asr/out
exec >> asr/asr1.log 2>&1
caffeinate -ims -w $$ &
python3 -I - <<'PY'
import json, glob, os, subprocess
rows = [json.loads(l) for f in sorted(glob.glob("big/v/pairs-*.jsonl")) for l in open(f)]
json.dump([{k: r[k] for k in ("id", "say", "gold", "ents", "heard")} for r in rows], open("asr/big.json", "w"), ensure_ascii=False)
for r in rows:
    wav = f"asr/bigwav/{r['id']}.wav"
    if not os.path.exists(wav):
        subprocess.run(["say", "-v", r["voice"], "-r", str(r["rate"]), "-o", wav, "--data-format=LEI16@16000", r["say"]], check=True)
print(len(rows), "wavs")
PY
date > asr/wav.done
# the dictionary's written terms, one per line
cut -f2 src/bloom-dict.tsv | sort -u > asr/vocab-all.txt
python3 -I - <<'PY'
import json
ents = sorted({e for r in json.load(open("asr/big.json")) for e in r["ents"]})
open("asr/vocab-ents.txt", "w").write("\n".join(ents) + "\n")
PY
run() {  # name set wavdir ids-json extra args…
  name=$1 dir=$2; shift 2
  [ -f asr/out/$name.jsonl.done ] && return
  : > asr/out/$name.jsonl
  for f in $dir/*.wav; do
    t=$(nice -n 19 ./fluidaudiocli transcribe $f --model-version v3 "$@" 2>/dev/null | grep -v '^$' | tail -1)
    python3 -I -c 'import json,sys; print(json.dumps({"id": sys.argv[1], "text": sys.argv[2].strip()}, ensure_ascii=False))' ${f:t:r} "$t" >> asr/out/$name.jsonl
  done
  touch asr/out/$name.jsonl.done; echo "$(date '+%H:%M') $name done"
}
run live_plain live/wav16
run live_vocab live/wav16 --custom-vocab asr/vocab-all.txt
run big_plain asr/bigwav
run big_vocab asr/bigwav --custom-vocab asr/vocab-all.txt
run big_vocab_ents asr/bigwav --custom-vocab asr/vocab-ents.txt
date > asr/asr1.done
