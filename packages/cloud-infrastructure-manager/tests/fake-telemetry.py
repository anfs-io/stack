"""A fake of pcm's telemetry, as the pcm-telemetry kind reaches it over HTTP, for its tests: one
port for VictoriaMetrics, VictoriaLogs and Grafana (their paths do not overlap). The standard
library only.

  fake-telemetry.py <dir>    writes <dir>/port, then serves until killed. What it answers is read
                             from <dir> on every request, so a test can change it between runs:
    grafana-password         Grafana's admin password (/api/user takes admin:<it>, else 401)
    seen.json                {"proxmox": [<node>...], "node": [<host>...], "logs": [<hostname>...]}:
                             the series and logs it has (none when missing)
                             each request is a line in <dir>/calls: "<method> <path>"
"""
import base64
import json
import os
import socketserver
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

d = sys.argv[1]


def read(name, default):
    try:
        with open(os.path.join(d, name)) as f:
            return f.read()
    except OSError:
        return default


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def answer(self, code, body, ctype="application/json"):
        b = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        with open(os.path.join(d, "calls"), "a") as f:
            f.write(f"GET {self.path}\n")
        u = urlparse(self.path)
        q = parse_qs(u.query).get("query", [""])[0]
        seen = json.loads(read("seen.json", "{}") or "{}")
        if u.path == "/health":
            return self.answer(200, "OK", "text/plain")
        if u.path == "/api/health":
            return self.answer(200, '{"database": "ok"}')
        if u.path == "/api/user":
            auth = self.headers.get("Authorization", "")
            want = "Basic " + base64.b64encode(f"admin:{read('grafana-password', '').strip()}".encode()).decode()
            return self.answer(200, '{"login": "admin"}') if auth == want else self.answer(401, '{"message": "invalid"}')
        if u.path == "/api/v1/query":
            if "proxmox_node_" in q:
                rows = [{"metric": {"proxmox_node": n}, "value": [0, "12"]} for n in seen.get("proxmox", [])]
            elif "node_uname_info" in q:
                rows = [{"metric": {"host": n}, "value": [0, "1"]} for n in seen.get("node", [])]
            else:
                rows = []
            return self.answer(200, json.dumps({"status": "success", "data": {"resultType": "vector", "result": rows}}))
        if u.path == "/select/logsql/query":
            lines = [json.dumps({"_HOSTNAME": n, "logs": "7"}) for n in seen.get("logs", [])]
            return self.answer(200, "\n".join(lines) + ("\n" if lines else ""), "application/stream+json")
        return self.answer(404, "{}")


class Server(HTTPServer):
    """HTTPServer without its bind's getfqdn (a reverse lookup that can hang where DNS is slow)"""

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


def main():
    srv = Server(("127.0.0.1", 0), H)
    with open(os.path.join(d, "port.tmp"), "w") as f:
        f.write(str(srv.server_address[1]))
    os.replace(os.path.join(d, "port.tmp"), os.path.join(d, "port"))
    srv.serve_forever()


if __name__ == "__main__":
    main()
