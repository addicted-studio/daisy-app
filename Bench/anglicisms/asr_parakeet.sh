#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
# The bench's WAVs through Parakeet v3 (FluidAudio's CLI, as scripts/bloom/run.sh):
#   zsh asr_parakeet.sh path/to/fluidaudiocli WAV_DIR OUT.jsonl
# Lines already in OUT are skipped. Meant for the second Mac, at the lowest priority.
set -u
cli=$1 dir=$2 out=$3
touch $out
for f in $dir/*.wav; do
  name=${f:t}
  grep -q "\"file\": \"$name\"" $out && continue
  t=$(nice -n 19 $cli transcribe $f --model-version v3 2>/dev/null | grep -v '^$' | tail -1)
  python3 -I -c 'import json,re,sys; f=sys.argv[1]; print(json.dumps({"file": f, "id": re.sub(r"@.*$", "", f), "rate": (re.search(r"@(\d+)", f) or [0, ""])[1], "text": sys.argv[2].strip()}, ensure_ascii=False))' $name "$t" >> $out
done
date > $out.done
