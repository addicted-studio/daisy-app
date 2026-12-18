#!/bin/zsh
# 18.12: GigaAM v3 (e2e RNNT: punctuation and normalization, like Parakeet's output) on Egor's live phrases and the big test.
cd ~/bloom; mkdir -p asr/out
exec >> asr/giga.log 2>&1
caffeinate -ims -w $$ &
if [ ! -x gvenv/bin/python ]; then
  python3 -m venv gvenv
  gvenv/bin/pip install -q torch torchaudio "hydra-core==1.3.*" "omegaconf==2.3.*" soundfile sentencepiece tqdm "numpy==2.*" || exit 1
  gvenv/bin/pip install -q --no-deps -e gigaam || exit 1
fi
while [ ! -f asr/asr1.done ]; do sleep 60; done
cat > asr/giga.py <<'PY'
import json, os, sys, time, glob
import soundfile, torch
import gigaam, gigaam.preprocess
def load_audio(path, sample_rate=16000):  # no ffmpeg on this Mac; the wavs are 16 kHz mono already
    a, sr = soundfile.read(path, dtype="float32"); assert sr == sample_rate, sr
    return torch.from_numpy(a if a.ndim == 1 else a.mean(1))
gigaam.preprocess.load_audio = load_audio
for m in list(sys.modules.values()):
    if getattr(m, "__name__", "").startswith("gigaam") and hasattr(m, "load_audio"):
        m.load_audio = load_audio
name = sys.argv[1]
model = gigaam.load_model(name, device="cpu")
for tag, d in (("live", "live/wav16"), ("big", "asr/bigwav")):
    out = f"asr/out/{tag}_{name}.jsonl"
    if os.path.exists(out + ".done"): continue
    t0 = time.time(); secs = 0
    with open(out, "w") as o:
        for f in sorted(glob.glob(d + "/*.wav")):
            secs += soundfile.info(f).duration
            r = model.transcribe(f)
            text = r if isinstance(r, str) else getattr(r, "text", str(r))
            o.write(json.dumps({"id": os.path.basename(f)[:-4], "text": text}, ensure_ascii=False) + "\n"); o.flush()
    open(out + ".done", "w").write(f"{secs:.0f} s of audio in {time.time()-t0:.0f} s\n")
    print(tag, name, open(out + ".done").read())
PY
for m in v3_e2e_rnnt v3_e2e_ctc; do nice -n 19 gvenv/bin/python asr/giga.py $m || echo "FAILED $m"; done
date > asr/giga.done
