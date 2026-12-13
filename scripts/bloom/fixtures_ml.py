# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""fixtures/candidates-ml.jsonl: what candidates.py offers on each language's held-out phrases (13.12),
for BloomCandidatesTests. One line per phrase: {"lang", "text", "cands": [[span, term, score], ...]}.

    python -I fixtures_ml.py
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cls_data_ml import dictionary  # noqa: E402

with open("fixtures/candidates-ml.jsonl", "w") as out:
    for lang in ["de", "uk", "es", "fr", "it", "pt", "pl", "ja", "ko", "zh"]:
        d = dictionary(lang)
        for line in open(f"ml/{lang}/heldout.jsonl"):
            x = json.loads(line)["heard"]
            out.write(json.dumps({"lang": lang, "text": x, "cands": [list(c) for c in d.candidates(x)]},
                                 ensure_ascii=False) + "\n")
