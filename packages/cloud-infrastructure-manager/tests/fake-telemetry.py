"""A fake of pcm's telemetry, as the pcm-telemetry kind reaches it over HTTP, for its tests: one
port for VictoriaMetrics, VictoriaLogs and Grafana (their paths do not overlap). The standard
library only.

  fake-telemetry.py <dir> [<socket>]
                             writes <dir>/port, then serves until killed; with <socket>, the same
                             on that unix socket too (Grafana's, GRAFANA_SOCKET). What it answers is
                             read from <dir> on every request, so a test can change it between runs:
    grafana-password         Grafana's admin password (/api/user takes admin:<it>, else 401)
    seen.json                {"proxmox": [<node>...], "node": [<host>...], "logs": [<hostname>...]}:
                             the series and logs it has (none when missing)
    accounts.json            Grafana's service accounts, {"next": <id>, "accounts": [{"id", "name",
                             "role", "tokens": [<key>...]}]}: the /api/serviceaccounts calls (as
                             admin by the Tailscale-User-Login header, else 401) change it; /api/search
                             takes "Authorization: Bearer <a key in it>", else 401. Removing the file
                             is Grafana's database made new (a recreate)
    dashboards.json          what /api/search answers (default: one dashboard)
                             each request is a line in <dir>/calls: "<method> <path>"
"""
import base64
import json
import os
import secrets
import socketserver
import sys
import threading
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

    def accounts(self):
        return json.loads(read("accounts.json", "") or '{"next": 1, "accounts": []}')

    def admin(self):
        return self.headers.get("Tailscale-User-Login", "") == "admin"

    def sa(self, method):
        """Grafana's /api/serviceaccounts, as its admin"""
        with open(os.path.join(d, "calls"), "a") as f:
            f.write(f"{method} {self.path}\n")
        if not self.admin():
            return self.answer(401, '{"message": "Unauthorized"}')
        a = self.accounts()
        u = urlparse(self.path)
        parts = u.path.strip("/").split("/")
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n) or b"{}") if n else {}
        if method == "GET" and parts == ["api", "serviceaccounts", "search"]:
            q = parse_qs(u.query).get("query", [""])[0]
            rows = [{"id": x["id"], "name": x["name"], "role": x["role"]} for x in a["accounts"] if q in x["name"]]
            return self.answer(200, json.dumps({"totalCount": len(rows), "serviceAccounts": rows}))
        if method == "POST" and parts == ["api", "serviceaccounts"]:
            x = {"id": a["next"], "name": body["name"], "role": body.get("role", "Viewer"), "tokens": []}
            a["next"] += 1
            a["accounts"].append(x)
            self.save(a)
            return self.answer(201, json.dumps({"id": x["id"], "name": x["name"], "role": x["role"]}))
        if method == "POST" and len(parts) == 4 and parts[3] == "tokens":
            for x in a["accounts"]:
                if str(x["id"]) == parts[2]:
                    key = "glsa_" + secrets.token_hex(16)
                    x["tokens"].append(key)
                    self.save(a)
                    return self.answer(200, json.dumps({"id": len(x["tokens"]), "name": body.get("name"), "key": key}))
            return self.answer(404, '{"message": "not found"}')
        if method == "DELETE" and len(parts) == 3:
            a["accounts"] = [x for x in a["accounts"] if str(x["id"]) != parts[2]]
            self.save(a)
            return self.answer(200, '{"message": "deleted"}')
        return self.answer(404, "{}")

    def save(self, a):
        with open(os.path.join(d, "accounts.json.tmp"), "w") as f:
            json.dump(a, f)
        os.replace(os.path.join(d, "accounts.json.tmp"), os.path.join(d, "accounts.json"))

    def do_POST(self):
        return self.sa("POST")

    def do_DELETE(self):
        return self.sa("DELETE")

    def do_GET(self):
        if self.path.startswith("/api/serviceaccounts"):
            return self.sa("GET")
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
        if u.path == "/api/search":
            auth = self.headers.get("Authorization", "")
            keys = [k for x in self.accounts()["accounts"] for k in x["tokens"]]
            if not (auth.startswith("Bearer ") and auth[7:] in keys):
                return self.answer(401, '{"message": "Unauthorized"}')
            return self.answer(200, read("dashboards.json", "") or '[{"uid": "site-overview", "type": "dash-db"}]')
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


class UnixServer(socketserver.UnixStreamServer):
    """The same answers on a unix socket (Grafana's, GRAFANA_SOCKET): no client address"""

    def get_request(self):
        req, _ = super().get_request()
        return req, ("local", 0)


def main():
    if len(sys.argv) > 2:
        try:
            os.unlink(sys.argv[2])
        except OSError:
            pass
        usrv = UnixServer(sys.argv[2], H)
        os.chmod(sys.argv[2], 0o600)
        threading.Thread(target=usrv.serve_forever, daemon=True).start()
    srv = Server(("127.0.0.1", 0), H)
    with open(os.path.join(d, "port.tmp"), "w") as f:
        f.write(str(srv.server_address[1]))
    os.replace(os.path.join(d, "port.tmp"), os.path.join(d, "port"))
    srv.serve_forever()


if __name__ == "__main__":
    main()
