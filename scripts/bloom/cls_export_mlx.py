# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""The classifier for Daisy: MLX affine quantization, word embeddings at 4 bits and every linear
layer of the encoder at 8 (groups of 64; cls_fakequant.py measured no loss), in the layout
mlx-swift-lm's MLXEmbedders loads (BertSequenceClassificationRerankerModel).

    python -I cls_export_mlx.py SRC DST
"""
import json, os, shutil, sys
import mlx.core as mx
from safetensors.numpy import load_file

src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)
weights = load_file(os.path.join(src, "model.safetensors"))
out = {}
for k, v in weights.items():
    a = mx.array(v.astype("float32"))
    if k == "bert.embeddings.word_embeddings.weight":
        bits = 4
    elif k.startswith("bert.") and k.endswith(".weight") and a.ndim == 2 and "embeddings" not in k:
        bits = 8
    else:
        out[k] = a.astype(mx.float16)
        continue
    w, scales, biases = mx.quantize(a, group_size=64, bits=bits)
    base = k[: -len(".weight")]
    out[base + ".weight"], out[base + ".scales"], out[base + ".biases"] = w, scales.astype(mx.float16), biases.astype(mx.float16)
mx.save_safetensors(os.path.join(dst, "model.safetensors"), out, metadata={"format": "mlx"})

config = json.load(open(os.path.join(src, "config.json")))
config["id2label"] = {"0": "no", "1": "yes"}
config["label2id"] = {"no": 0, "yes": 1}
config["quantization"] = {"group_size": 64, "bits": 8,
                          "embeddings.word_embeddings": {"group_size": 64, "bits": 4}}
json.dump(config, open(os.path.join(dst, "config.json"), "w"), indent=2)
for f in ("tokenizer.json", "tokenizer_config.json"):
    shutil.copy(os.path.join(src, f), os.path.join(dst, f))
print(dst, round(os.path.getsize(os.path.join(dst, "model.safetensors")) / 1e6, 1), "MB")
