# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom's shipped classifier asked about every offer `stage` made.

    python -I score_cls.py MODEL_DIR STAGE.jsonl OUT.jsonl
    python -I score_cls.py MODEL_DIR --save CHECKPOINT_DIR

MODEL_DIR is the classifier as the app has it (…/Daisy/models/llm/daisy/bloom-classifier-2: MLX,
embeddings at 4 bits, the rest at 8). It is put back into floats and run by transformers, so the
numbers are the shipped weights' and not the unquantized original's. Each offer gets `p`, the
classifier's «yes». Needs mlx, torch, transformers (the M1's ~/bloom/venv has them).
"""
import json, os, sys
import mlx.core as mx
import numpy as np
import torch
from transformers import AutoTokenizer, BertConfig, BertForSequenceClassification

def load(mdir):
    cfg = json.load(open(os.path.join(mdir, "config.json")))
    if "quantization" not in cfg:   # an ordinary checkpoint: a classifier in training
        from transformers import AutoModelForSequenceClassification
        return AutoModelForSequenceClassification.from_pretrained(mdir).eval()
    q = cfg.pop("quantization")
    raw = mx.load(os.path.join(mdir, "model.safetensors"))
    state = {}
    for k, v in raw.items():
        if k.endswith(".scales") or k.endswith(".biases"):
            continue
        base = k[: -len(".weight")] if k.endswith(".weight") else None
        if base and base + ".scales" in raw:
            bits = q["embeddings.word_embeddings"]["bits"] if "word_embeddings" in k else q["bits"]
            v = mx.dequantize(v, raw[base + ".scales"], raw[base + ".biases"], group_size=q["group_size"], bits=bits)
        state[k] = torch.from_numpy(np.array(v.astype(mx.float32)))
    model = BertForSequenceClassification(BertConfig(**{k: v for k, v in cfg.items() if k not in ("architectures", "dtype")}))
    missing, unexpected = model.load_state_dict(state, strict=False)
    assert not [m for m in missing if "position_ids" not in m], missing
    assert not unexpected, unexpected
    return model.eval()

def main():
    mdir, src, dst = sys.argv[1:4]
    tok = AutoTokenizer.from_pretrained(mdir)
    model = load(mdir)
    if src == "--save":             # the shipped weights as an ordinary checkpoint, for the other tools
        model.save_pretrained(dst); tok.save_pretrained(dst); return
    with open(dst, "w") as out:
        for line in open(src):
            r = json.loads(line)
            c = r["cands"]
            if c:
                enc = tok([x["marked"] for x in c], [x["term"] for x in c], padding=True, truncation=True,
                          max_length=128, return_tensors="pt")
                with torch.no_grad():
                    probs = torch.softmax(model(**enc).logits, -1)[:, 1].tolist()
                for x, p in zip(c, probs):
                    x["p"] = round(p, 4)
            out.write(json.dumps(r, ensure_ascii=False) + "\n")

if __name__ == "__main__":
    main()
