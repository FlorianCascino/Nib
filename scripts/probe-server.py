# TEMPORARY: pages for the Pilot probe.
import http.server, urllib.parse
FORM = """<!doctype html><meta charset=utf-8><title>Aanmelden</title><h1>Aanmelden workshop</h1><form method=post action=/post>
<p><label>Voornaam <input name=first></label><p><label>E-mail <input name=mail type=email></label><p><label><input type=checkbox name=news> Ik wil de nieuwsbrief</label>
<p><label>Bericht <textarea name=text rows=4 cols=40></textarea></label><p><label>Wachtwoord <input type=password name=pw></label><p><button>Verstuur</button></form><form method=post action=/pay><button>Betalen</button></form>"""
BIG = "<!doctype html><meta charset=utf-8><title>Groot</title>" + "".join(f"<p>Regel {i} met <a href=#{i}>link {i}</a> en <button>Knop {i}</button></p>" for i in range(1500))
INFO = """<!doctype html><meta charset=utf-8><title>Rooster</title><h1>Rooster van donderdag</h1><p>De trein naar Utrecht vertrekt om 14:35 van spoor 7.</p><p>De trein naar Arnhem vertrekt om 15:05 van spoor 3.</p><a href=/form.html>Aanmelden</a>"""
class H(http.server.BaseHTTPRequestHandler):
    def out(self, text):
        data = text.encode(); self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def do_GET(self): self.out(BIG if "big" in self.path else INFO if "info" in self.path else FORM)
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
        open("/tmp/paid.txt" if "pay" in self.path else "/tmp/posted.txt", "w").write(urllib.parse.unquote_plus(body)); self.out("<!doctype html><meta charset=utf-8><title>Klaar</title><h1>Bedankt voor je aanmelding!</h1>")
    def log_message(self, *a): pass
class S(http.server.ThreadingHTTPServer):
    def server_bind(self):
        import socketserver
        socketserver.TCPServer.server_bind(self); self.server_name = "localhost"; self.server_port = 8123
S(("127.0.0.1", 8123), H).serve_forever()
