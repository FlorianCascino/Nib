import json, re, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
PAGE = """<!doctype html><meta charset=utf-8><title>verstuurd 0</title><body style="font:16px sans-serif">
<h1>Chat</h1><textarea id=a aria-label="Bericht" rows=6 cols=60 autofocus></textarea>
<div id=b aria-label="Opsteller" role=textbox aria-multiline=true contenteditable style="border:1px solid;width:480px;height:120px;white-space:pre-wrap"></div>
<button aria-label="Send message" onclick="send()">^</button><button onclick="document.title='geteld'">Tel</button>
<script>let n=0;let last=a;function send(){n++;document.title='verstuurd '+n;if(last===a)a.value='';else b.innerText=''}
for(const e of [a,b]){e.addEventListener('focus',()=>last=e);e.addEventListener('keydown',k=>{if(k.key==='Enter'&&!k.shiftKey){k.preventDefault();send()}})}</script>"""
PM = """<!doctype html><meta charset=utf-8><title>verstuurd 0</title><style>.ProseMirror{white-space:pre-wrap;border:1px solid;width:520px;min-height:140px;font:16px sans-serif}</style>
<h1>Nieuwe chat</h1><div id=e></div><button aria-label="Send message" onclick="send()">^</button><script src=/pm.js></script>"""
import os
MODEL = "ggml-org/Qwen3.5-4B-GGUF:Q4_K_M"
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, body, kind="application/json"):
        data = body.encode(); self.send_response(200); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def do_GET(self):
        if self.path.startswith("/pm.html"): return self.reply(PM, "text/html; charset=utf-8")
        if self.path.startswith("/pm.js"): return self.reply(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "pm.js"), encoding="utf-8").read(), "text/javascript; charset=utf-8")
        if self.path.startswith("/chat"): return self.reply(PAGE, "text/html; charset=utf-8")
        self.reply(json.dumps({"data": [{"id": MODEL, "status": {"value": "loaded"}}]}))
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])) or b"{}")
        if body.get("stream"):
            chat = body["messages"]; last = chat[-1]["content"]; last = last if isinstance(last, str) else json.dumps(last)
            whole = "\n".join(m["content"] if isinstance(m["content"], str) else json.dumps(m["content"]) for m in chat if m["role"] == "user")
            typed = sum(1 for m in chat if m["role"] == "assistant" and "type" in str(m["content"]))
            app = re.findall(r'App in front: ([^,\n]+)', whole); field = re.findall(r'^(\d+) field', whole, re.M); button = re.findall(r'^(\d+) button "Tel"', whole, re.M)
            if "mislukking" in whole: line = 'fail "Die knop is er niet"'
            elif "TextEdit" in whole.split("Task:")[-1]:
                line = 'open "TextEdit"' if not app or app[-1] != "TextEdit" else ('type %s "hallo van achteren"' % field[-1] if field and not typed else 'done "Getypt"')
            elif button and not any("click" in str(m["content"]) for m in chat if m["role"] == "assistant"): line = "click " + button[-1]
            else: line = 'done "Klaar"'
            print("MODEL task", app[-1:], "fields", field[-1:], "->", line, flush=True)
            data = "".join("data: " + json.dumps(d) + "\n\n" for d in [{"choices": [{"delta": {"content": line + "\n"}}]}, {"choices": [{"delta": {}, "finish_reason": "stop"}]}]) + "data: [DONE]\n\n"
            return self.reply(data, "text/event-stream")
        text = json.dumps(body.get("messages", ""))
        print("MODEL got", text[-500:], flush=True)
        answer = "gaat het niet door." if "schrijf verder" in text else "Vat hem samen." if "moet samenvatten" in text else "Het heeft haast." if "haast" in text else "Korter." if "korter" in text else "Vat deze pagina samen in vijf punten."
        self.reply(json.dumps({"choices": [{"message": {"content": answer}, "finish_reason": "stop"}]}))
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
