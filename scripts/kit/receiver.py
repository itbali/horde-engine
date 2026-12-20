"""Приёмник картинок из браузера: страница Gemini шлёт POST http://127.0.0.1:8765/save?path=<путь внутри art/>
с байтами картинки — файл ложится в art/ проекта, мимо ~/Downloads (туда процессам терминала macOS не даёт доступа).
Только 127.0.0.1, только внутрь art/.  Запуск из корня игры: python3 engine/scripts/kit/receiver.py"""
import base64
import os
import http.server
import json
import pathlib
import urllib.parse

ART = (pathlib.Path(os.environ.get("GAME_ROOT", ".")) / "art").resolve()


class Handler(http.server.BaseHTTPRequestHandler):
    def cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "POST, OPTIONS, GET")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Access-Control-Allow-Private-Network", "true")

    def do_OPTIONS(self):
        self.send_response(204)
        self.cors()
        self.end_headers()

    # Страница-перевалка: CSP Gemini не пускает fetch на 127.0.0.1, поэтому вкладка переходит сюда с картинкой
    # в адресе: /upload#path=<путь в art/>&data=<data:image/...;base64,...> — страница сама шлёт её в /save
    UPLOAD_PAGE = b"""<!doctype html><meta charset=utf-8><title>upload</title><pre id=r>...</pre><script>
const q = new URLSearchParams(location.hash.slice(1));
(async () => {
  try {
    const blob = await (await fetch(q.get('data'))).blob();
    const res = await fetch('/save?path=' + encodeURIComponent(q.get('path')), {method: 'POST', body: blob});
    document.getElementById('r').textContent = 'SAVED ' + await res.text();
  } catch (e) { document.getElementById('r').textContent = 'ERROR ' + e; }
})();
</script>"""

    def do_GET(self):
        self.send_response(200)
        self.cors()
        if self.path.startswith("/upload"):
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(self.UPLOAD_PAGE)
            return
        self.end_headers()
        self.wfile.write(b"ok")

    def do_POST(self):
        if self.path.startswith("/form"):
            return self.save_form()
        query = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        target = (ART / query.get("path", ["inbox/unnamed.png"])[0]).resolve()
        if ART not in target.parents:
            self.send_response(403); self.cors(); self.end_headers(); return
        data = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        self.send_response(200)
        self.cors()
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({"saved": str(target), "bytes": len(data)}).encode())

    # Обычная POST-форма: поля path (путь внутри art/) и data (data:…;base64,…). Со страницы Gemini НЕ работает —
    # CSP form-action блокирует 127.0.0.1 (20.12.2026); музыка идёт через «Загрузки» (scripts/gen_music.sh)
    def save_form(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode("ascii", "replace")
        fields = urllib.parse.parse_qs(body, max_num_fields=10)
        rel = fields.get("path", ["inbox/unnamed.bin"])[0]
        data_url = fields.get("data", [""])[0]
        target = (ART / rel).resolve()
        if ART not in target.parents or "," not in data_url:
            self.send_response(400); self.end_headers(); self.wfile.write(b"ERROR bad form"); return
        data = base64.b64decode(data_url.split(",", 1)[1])
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(("<pre>SAVED " + json.dumps({"saved": str(target), "bytes": len(data)}) + "</pre>").encode())

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8765), Handler).serve_forever()
