# Masters a UI cue for Daisy (03.12.2026): trims it to its sound, rolls off
# sub-bass below 100 Hz (2nd order) that laptop speakers do not play, short fades, and
# matches its loudness above 200 Hz (LUFS) to a reference cue, so cues played
# at the same NSSound volume sound equally loud on a MacBook.
# Usage: uv run --with numpy --with scipy --with pyloudnorm --with soundfile \
#   python -I scripts/sounds/master_cue.py SOURCE.wav REFERENCE.wav OUT.wav [--reverse]
# --reverse plays the source backwards first (Daisy's start cue: a woosh that
# swells and opens instead of fading, Egor 03.12).

import numpy as np, soundfile as sf, pyloudnorm as pyln
from scipy.signal import butter, sosfilt
import sys
src, ref, out = sys.argv[1], sys.argv[2], sys.argv[3]
reverse = "--reverse" in sys.argv[4:]
def load(p):
    x,sr=sf.read(p); return (x.mean(1) if x.ndim>1 else x), sr
def band_lufs(x,sr):
    y=sosfilt(butter(4,200,'hp',fs=sr,output='sos'),x)
    return pyln.Meter(sr,block_size=min(0.4,len(y)/sr*0.9)).integrated_loudness(y)
x,sr=load(src); r,rsr=load(ref)
if reverse: x=x[::-1].copy()
assert sr==48000 and rsr==48000, "source and reference must both be 48 kHz"
env=np.abs(x); thr=10**(-50/20)*env.max(); nz=np.where(env>thr)[0]
a=max(0,nz[0]-int(0.005*sr)); b=min(len(x),nz[-1]+int(0.12*sr)); y=x[a:b].copy()
# roll off sub-bass laptops can't play (keeps headroom), gentle 2nd order at 100 Hz
y=sosfilt(butter(2,100,'hp',fs=sr,output='sos'),y)
# fades
fi=int(0.004*sr); fo=int(0.06*sr); y[:fi]*=np.linspace(0,1,fi); y[-fo:]*=np.cos(np.linspace(0,np.pi/2,fo))**2
# match audible-band loudness to the text-sent cue
g=band_lufs(r,sr)-band_lufs(y,sr); y*=10**(g/20)
pk=np.abs(y).max()
if pk>0.89: y*=0.89/pk
sf.write(out, y.astype(np.float32), sr, subtype="PCM_16")
print(f"gain {g:+.1f} dB, length {len(y)/sr:.2f}s, peak {20*np.log10(np.abs(y).max()):.1f} dBFS, LUFS>200 {band_lufs(y,sr):.1f} vs ref {band_lufs(r,sr):.1f}")
