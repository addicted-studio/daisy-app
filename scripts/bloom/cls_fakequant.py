# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""What MLX's affine quantization would do to the classifier, measured in PyTorch: each weight
quantized and back (groups of 64 along the last axis), saved as an ordinary checkpoint to evaluate.

    python -I cls_fakequant.py SRC DST EMB_BITS LINEAR_BITS
"""
import sys, torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer

def fq(w, bits, group=64):
    shape = w.shape
    g = w.reshape(-1, group)
    lo, hi = g.min(1, keepdim=True).values, g.max(1, keepdim=True).values
    scale = ((hi - lo) / (2 ** bits - 1)).clamp(min=1e-8)
    q = ((g - lo) / scale).round().clamp(0, 2 ** bits - 1)
    return (q * scale + lo).reshape(shape)

src, dst, eb, lb = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
m = AutoModelForSequenceClassification.from_pretrained(src)
with torch.no_grad():
    for name, mod in m.named_modules():
        if isinstance(mod, torch.nn.Embedding) and name.endswith("word_embeddings") and eb < 16:
            mod.weight.copy_(fq(mod.weight, eb))
        elif isinstance(mod, torch.nn.Linear) and lb < 16 and mod.in_features % 64 == 0 and mod.out_features > 2:
            mod.weight.copy_(fq(mod.weight, lb))
m.save_pretrained(dst)
AutoTokenizer.from_pretrained(src).save_pretrained(dst)
print("saved", dst)
