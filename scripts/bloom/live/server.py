# SPDX-License-Identifier: AGPL-3.0-only
# Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
"""A page to read the Bloom bench aloud: one phrase at a time, record, next. Local only.

    python3 -I server.py [PORT]      → open http://127.0.0.1:8765

Recordings go to rec/<id>.wav next to this file (gitignored: it is a person's voice).
"""
import http.server, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REC = os.path.join(HERE, "rec")

class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=HERE, **k)

    def do_GET(self):
        if self.path == "/done":
            have = sorted(f[:-4] for f in os.listdir(REC) if f.endswith(".wav"))
            body = json.dumps(have).encode()
            self.send_response(200); self.send_header("Content-Type", "application/json")
            self.end_headers(); self.wfile.write(body); return
        if self.path not in ("/", "/index.html", "/phrases.jsonl"):
            self.send_error(404); return
        super().do_GET()

    def do_POST(self):
        m = re.fullmatch(r"/save/([\w-]+)", self.path)
        if not m:
            self.send_error(404); return
        data = self.rfile.read(int(self.headers["Content-Length"]))
        with open(os.path.join(REC, m.group(1) + ".wav"), "wb") as f:
            f.write(data)
        self.send_response(204); self.end_headers()

if __name__ == "__main__":
    os.makedirs(REC, exist_ok=True)
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    http.server.ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
