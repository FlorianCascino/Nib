import json, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
PAGE = """<!doctype html><meta charset=utf-8><title>verstuurd 0</title><body style="font:16px sans-serif">
<h1>Chat</h1><textarea id=a aria-label="Bericht" rows=6 cols=60 autofocus></textarea>
<div id=b aria-label="Opsteller" role=textbox aria-multiline=true contenteditable style="border:1px solid;width:480px;height:120px;white-space:pre-wrap"></div>
<button aria-label="Send message" onclick="send()">^</button>
<script>let n=0;let last=a;function send(){n++;document.title='verstuurd '+n;if(last===a)a.value='';else b.innerText=''}
for(const e of [a,b]){e.addEventListener('focus',()=>last=e);e.addEventListener('keydown',k=>{if(k.key==='Enter'&&!k.shiftKey){k.preventDefault();send()}})}</script>"""
MODEL = "ggml-org/Qwen3.5-4B-GGUF:Q4_K_M"
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, body, kind="application/json"):
        data = body.encode(); self.send_response(200); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def do_GET(self):
        if self.path.startswith("/chat"): return self.reply(PAGE, "text/html; charset=utf-8")
        self.reply(json.dumps({"data": [{"id": MODEL, "status": {"value": "loaded"}}]}))
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])) or b"{}")
        text = json.dumps(body.get("messages", ""))
        print("MODEL got", text[-500:], flush=True)
        answer = "Korter." if "korter" in text else "Vat deze pagina samen in vijf punten."
        self.reply(json.dumps({"choices": [{"message": {"content": answer}, "finish_reason": "stop"}]}))
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
