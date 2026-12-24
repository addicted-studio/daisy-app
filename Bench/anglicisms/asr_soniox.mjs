// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
// The bench's WAVs through Soniox's realtime stream, the way Daisy's cloud dictation opens it
// (CloudDictationStream: model, pcm_s16le 16 kHz, language_hints, context.terms).
//
//   SONIOX_API_KEY=… node asr_soniox.mjs WAV_DIR OUT.jsonl [--terms terms.json] [--lang ru] [--max-usd 0.5]
//
// terms.json: `stage --terms …` output (the person's vocabulary and the names Daisy knows).
// Sound is sent about ten times faster than it was said; lines already in OUT are skipped.
// The key is read from the environment and never printed.
import { readFileSync, readdirSync, existsSync, appendFileSync } from "node:fs";

const [dir, out, ...rest] = process.argv.slice(2);
const opt = (name, d) => { const i = rest.indexOf("--" + name); return i < 0 ? d : rest[i + 1]; };
const key = process.env.SONIOX_API_KEY;
if (!dir || !out || !key) { console.error("usage: SONIOX_API_KEY=… node asr_soniox.mjs WAV_DIR OUT.jsonl [--terms f] [--lang ru]"); process.exit(64); }
const terms = opt("terms") ? JSON.parse(readFileSync(opt("terms"), "utf8")) : [];
const lang = opt("lang", "ru");
const maxUSD = Number(opt("max-usd", "0.5"));
const PRICE = 0.12 / 3600; // $ per second of sound, realtime, price page of 19.12.2026
// The terms are billed too, as text tokens of every request, and for short clips they are nearly
// the whole bill: about $0.007 a request with 431 terms (Soniox console, 24.12.2026).
const HINTS = terms.length ? 0.007 * terms.length / 431 : 0;

const pcmOf = buf => { const at = buf.indexOf("data"); return buf.subarray(at + 8); };
const done = new Set(existsSync(out) ? readFileSync(out, "utf8").split("\n").filter(Boolean).map(l => JSON.parse(l).file) : []);
const files = readdirSync(dir).filter(f => f.endsWith(".wav") && !done.has(f)).sort();
const seconds = files.reduce((s, f) => s + pcmOf(readFileSync(`${dir}/${f}`)).length / 32000, 0);
const cost = seconds * PRICE + files.length * HINTS;
console.log(`${files.length} files, ${Math.round(seconds)} s, about $${cost.toFixed(2)}; terms: ${terms.length}`);
if (cost > maxUSD) { console.error("over --max-usd, stopping"); process.exit(77); }
const sleep = ms => new Promise(r => setTimeout(r, ms));

const one = file => new Promise((resolve, reject) => {
  const pcm = pcmOf(readFileSync(`${dir}/${file}`));
  const socket = new WebSocket("wss://stt-rt.soniox.com/transcribe-websocket");
  const final = [];
  const timer = setTimeout(() => { try { socket.close(); } catch {} reject(new Error("timeout")); }, 60_000);
  socket.onerror = () => { clearTimeout(timer); reject(new Error("connection")); };
  socket.onopen = async () => {
    socket.send(JSON.stringify({ api_key: key, model: "stt-rt-v6", audio_format: "pcm_s16le", sample_rate: 16000, num_channels: 1,
                                 language_hints: [lang], ...(terms.length ? { context: { terms } } : {}) }));
    for (let at = 0; at < pcm.length; at += 3200) { socket.send(pcm.subarray(at, at + 3200)); await sleep(10); }
    socket.send("");
  };
  socket.onmessage = event => {
    const m = JSON.parse(event.data);
    if (m.error_code) { clearTimeout(timer); try { socket.close(); } catch {} return reject(new Error(`${m.error_code} ${m.error_message ?? ""}`)); }
    for (const t of m.tokens ?? []) if (t.is_final && t.text !== "<end>" && t.text !== "<fin>") final.push(t.text);
    if (m.finished) { clearTimeout(timer); socket.close(); resolve(final.join("").trim()); }
  };
});

let next = 0, failed = 0;
const worker = async () => {
  while (next < files.length) {
    const file = files[next++];
    for (let attempt = 1; ; attempt++) {
      try {
        const text = await one(file);
        appendFileSync(out, JSON.stringify({ file, id: file.replace(/@.*$/, ""), rate: file.match(/@(\d+)/)?.[1] ?? "", text }) + "\n");
        break;
      } catch (e) {
        if (attempt === 3) { failed++; console.error(file, String(e.message).slice(0, 120)); break; }
        await sleep(1500 * attempt);
      }
    }
  }
};
await Promise.all([1, 2, 3, 4].map(worker));
console.log(`done, ${failed} failed`);
