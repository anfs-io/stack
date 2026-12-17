"""A fake of pcm's OpenBao, as the pcm-openbao kind reaches it: /v1/sys/health over TLS, with the
test certificate in fixtures/openbao-tls (a CA of its own, the server's for 127.0.0.1; test-only
keys). The standard library only.

  fake-openbao.py <dir>    writes <dir>/port, then serves until killed. <dir>/health, read on
                           every request, is the status /v1/sys/health answers (200 when missing:
                           unsealed and active; 503 sealed); each request is a line in <dir>/calls
"""
import json
import os
import socketserver
import ssl
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

d = sys.argv[1]
tls = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures", "openbao-tls")


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        with open(os.path.join(d, "calls"), "a") as f:
            f.write(f"GET {self.path}\n")
        try:
            with open(os.path.join(d, "health")) as f:
                code = int(f.read().strip())
        except OSError:
            code = 200
        body = json.dumps({"initialized": True, "sealed": code == 503, "standby": False}).encode()
        self.send_response(code if self.path.startswith("/v1/sys/health") else 404)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class S(socketserver.ThreadingMixIn, HTTPServer):
    daemon_threads = True


srv = S(("127.0.0.1", 0), H)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(os.path.join(tls, "server.pem"), os.path.join(tls, "server-key.pem"))
srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
with open(os.path.join(d, "port.part"), "w") as f:
    f.write(str(srv.server_address[1]))
os.rename(os.path.join(d, "port.part"), os.path.join(d, "port"))
srv.serve_forever()
