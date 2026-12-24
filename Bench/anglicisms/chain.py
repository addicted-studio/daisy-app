# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Glue for running a recogniser's text through the text steps.

    python3 -I chain.py prep ASR.jsonl [RATE] > stage-in.jsonl      ids become <id>@<rate>
    python3 -I chain.py join ASR.jsonl BLOOM.jsonl > chain/bloom.jsonl   adds id, rate, heard
    python3 -I chain.py cleanup-in BLOOM.jsonl > corpus.jsonl       for --daisy-dictation-cleanup-bench
    python3 -I chain.py cleanup-out OUT.json BENCH_STDOUT…          merges the bench's printed answers;
                                                                     prints the ids that failed
"""
import json, re, sys

def main():
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "prep":
        rate = args[1] if len(args) > 1 else None
        for line in open(args[0]):
            r = json.loads(line)
            if rate and r["rate"] != rate: continue
            print(json.dumps({"id": f"{r['id']}@{r['rate']}", "text": r["text"]}, ensure_ascii=False))
    elif cmd == "join":
        heard = {f"{r['id']}@{r['rate']}": r for r in map(json.loads, open(args[0]))}
        for line in open(args[1]):
            b = json.loads(line)
            a = heard[b["id"]]
            b.update(id=a["id"], rate=a["rate"], heard=a["text"])
            print(json.dumps(b, ensure_ascii=False))
    elif cmd == "cleanup-in":
        for line in open(args[0]):
            b = json.loads(line)
            i = f"{b['id']}@{b['rate']}" if b.get("rate") else b["id"]
            print(json.dumps({"id": i, "lang": "ru", "raw": b["bloom"], "want": ""}, ensure_ascii=False))
    elif cmd == "cleanup-out":
        try: res = json.load(open(args[0]))
        except FileNotFoundError: res = {}
        for path in args[1:]:
            for m in re.finditer(r"^(\S+)\t(\d+) ms\t(.+)\n  raw:     (.*)\n  cleaned: (.*)$", open(path).read(), re.M):
                i, ms, outcome, raw, text = m.groups()
                if outcome != "failed" or i not in res:
                    res[i] = {"outcome": outcome, "raw": raw, "text": text, "ms": int(ms)}
        json.dump(res, open(args[0], "w"), ensure_ascii=False)
        for i, r in res.items():
            if r["outcome"] == "failed": print(i)

if __name__ == "__main__":
    main()
