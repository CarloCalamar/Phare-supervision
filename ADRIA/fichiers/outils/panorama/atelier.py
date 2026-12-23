# serveur d'essai : sert un dossier, et accepte les images de l'atelier (PUT /rendu/<nom>.webp ou .png), rien d'autre
import http.server, os, re, sys, functools
RACINE = sys.argv[1]; SORTIE = sys.argv[2]; os.makedirs(SORTIE, exist_ok=True)
class H(http.server.SimpleHTTPRequestHandler):
    def do_PUT(self):
        m = re.fullmatch(r'/rendu/([a-z0-9-]{1,40}\.(webp|png|json))', self.path); n = int(self.headers.get('Content-Length') or 0)
        if not m or not 0 < n < 8_000_000: self.send_error(400); return
        with open(os.path.join(SORTIE, m.group(1)), 'wb') as f: f.write(self.rfile.read(n))
        self.send_response(204); self.end_headers()
    def end_headers(self): self.send_header('Cache-Control', 'no-store'); super().end_headers()
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(('0.0.0.0', 18080), functools.partial(H, directory=RACINE)).serve_forever()
