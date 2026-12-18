# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""Bloom classifier (12.12): a small encoder reads the sentence with the heard span marked and the
offered term, and says whether the swap fits. No text is written, so no large language model.

    python -I cls_train.py BASE DATA_DIR OUT_DIR [EPOCHS] [LR] [MICRO]

MICRO: rows on the GPU at once, the step stays 32 (8 for the M1 with 8 GB, 15.12).

BASE: a Hugging Face encoder, e.g. cointegrated/rubert-tiny2 (29M parameters, Russian and English).
"""
import json, math, os, random, sys, time
import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer

def mark(text, span):
    i = text.find(span)
    return text if i < 0 else text[:i] + "[" + span + "]" + text[i + len(span):]

def load(path):
    return [json.loads(l) for l in open(path)]

def batches(rows, tok, size, shuffle, rnd):
    idx = list(range(len(rows)))
    if shuffle:
        rnd.shuffle(idx)
    for i in range(0, len(idx), size):
        b = [rows[j] for j in idx[i:i + size]]
        enc = tok([mark(r["text"], r["span"]) for r in b], [r["term"] for r in b],
                  padding=True, pad_to_multiple_of=32, truncation=True, max_length=128, return_tensors="pt")
        yield enc, torch.tensor([r["label"] for r in b])

def evaluate(model, tok, rows, dev):
    model.eval(); tp = fp = fn = right = 0
    with torch.no_grad():
        for enc, y in batches(rows, tok, 16, False, None):
            p = model(**{k: v.to(dev) for k, v in enc.items()}).logits.argmax(-1).cpu()
            right += int((p == y).sum()); tp += int(((p == 1) & (y == 1)).sum())
            fp += int(((p == 1) & (y == 0)).sum()); fn += int(((p == 0) & (y == 1)).sum())
    model.train()
    return right / len(rows), tp / max(1, tp + fp), tp / max(1, tp + fn)

def main():
    base, data, out = sys.argv[1:4]
    epochs = int(sys.argv[4]) if len(sys.argv) > 4 else 4
    lr = float(sys.argv[5]) if len(sys.argv) > 5 else 5e-5
    micro = int(sys.argv[6]) if len(sys.argv) > 6 else 32
    dev = "mps" if torch.backends.mps.is_available() else "cpu"
    seed = int(os.environ.get("SEED", "12122026")); torch.manual_seed(seed); rnd = random.Random(seed)
    tok = AutoTokenizer.from_pretrained(base)
    model = AutoModelForSequenceClassification.from_pretrained(base, num_labels=2).to(dev)
    train, valid = load(os.path.join(data, "train.jsonl")), load(os.path.join(data, "valid.jsonl"))
    steps = epochs * math.ceil(len(train) / 32)
    opt = torch.optim.AdamW(model.parameters(), lr=lr, weight_decay=0.01)
    sched = torch.optim.lr_scheduler.LambdaLR(opt, lambda s: min(1, s / (steps * 0.06)) * max(0.0, (steps - s) / steps))
    print(f"{base}: {sum(p.numel() for p in model.parameters()) / 1e6:.1f}M parameters, {len(train)} rows, {steps} steps", flush=True)
    best, t0 = -1, time.time()
    for ep in range(epochs):
        for n, (enc, y) in enumerate(batches(train, tok, 32, True, rnd)):
            for i in range(0, len(y), micro):
                part = y[i:i + micro]
                loss = model(**{k: v[i:i + micro].to(dev) for k, v in enc.items()}, labels=part.to(dev)).loss
                (loss * len(part) / len(y)).backward()
            if dev == "mps" and n % 50 == 0:
                torch.mps.empty_cache()
            if n % 200 == 0:
                print(f"epoch {ep + 1} step {n} loss {loss.item():.3f}, {time.time() - t0:.0f} s", flush=True)
            torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
            opt.step(); sched.step(); opt.zero_grad()
        acc, prec, rec = evaluate(model, tok, valid, dev)
        f1 = 2 * prec * rec / max(1e-9, prec + rec)
        print(f"epoch {ep + 1}: valid accuracy {acc:.3f}, precision {prec:.3f}, recall {rec:.3f}, F1 {f1:.3f}, {time.time() - t0:.0f} s", flush=True)
        if f1 > best:
            best = f1; model.save_pretrained(out); tok.save_pretrained(out)
    print("saved", out)

if __name__ == "__main__":
    main()
