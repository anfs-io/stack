"""A fake TrueNAS middleware for the truenas kind's tests: wss://127.0.0.1:<port>/api/current, JSON-RPC
2.0 as TrueNAS 25.04+ speaks it (positional params; a job's call returns its id, core.get_jobs its
end). The standard library only; one client at a time.

  fake-truenas.py <dir>    TLS with <dir>/cert.pem and <dir>/key.pem; writes <dir>/port, then serves
                           until killed. What it holds is <dir>/state.json (made with the defaults
                           below when missing, so a test can edit it between runs); each call is a
                           line in <dir>/calls: "<method> <params as JSON>".
"""
import base64
import hashlib
import json
import os
import socket
import ssl
import struct
import sys

d = sys.argv[1]
STATE = os.path.join(d, "state.json")
DEFAULT = {
    "user": "truenas_admin", "password": "pw-secret-123", "keys": [], "next_key": 1,
    "interfaces": [
        {"id": "enp0s3", "name": "enp0s3", "type": "PHYSICAL", "ipv4_dhcp": True, "aliases": [],
         "state": {"link_address": "52:54:00:00:00:01", "aliases": [{"type": "INET", "address": "127.0.0.1", "netmask": 8}]}},
        {"id": "enp0s4", "name": "enp0s4", "type": "PHYSICAL", "ipv4_dhcp": False, "aliases": [],
         "state": {"link_address": "52:54:00:00:00:02", "aliases": []}},
    ],
    "pending": False,
    "disks": [{"name": "vda", "serial": ""}, {"name": "vdb", "serial": "tank1"}, {"name": "vdc", "serial": "tank2"}],
    "boot": ["vda"], "pools": [], "datasets": [], "shares": [], "next_share": 1,
    "nfs": {"bindip": []}, "service": {"id": 7, "service": "nfs", "enable": False, "state": "STOPPED"},
    "jobs": {}, "next_job": 1,
    "exporters": [], "next_exporter": 1,
    "network": {"ipv4gateway": "", "nameserver1": "", "nameserver2": "", "nameserver3": "",
                "state": {"ipv4gateway": "", "nameserver1": "", "nameserver2": "", "nameserver3": ""}},
}


def load():
    if not os.path.exists(STATE):
        save(DEFAULT)
    with open(STATE) as f:
        return json.load(f)


def save(s):
    with open(STATE, "w") as f:
        json.dump(s, f, indent=1)


def note(method, params):
    with open(os.path.join(d, "calls"), "a") as f:
        f.write(f"{method} {json.dumps(params)}\n")


def match(rows, filters):
    out = []
    for r in rows:
        ok = True
        for field, op, value in filters or []:
            v = r.get(field)
            if op == "=" and v != value or op == "^" and not str(v or "").startswith(value):
                ok = False
        if ok:
            out.append(r)
    return out


class Err(Exception):
    def __init__(self, msg, code=-32001):
        super().__init__(msg)
        self.code = code


def job(s, result):
    jid = s["next_job"]
    s["next_job"] += 1
    s["jobs"][str(jid)] = {"id": jid, "state": "SUCCESS", "result": result, "error": None}
    return jid


def call(session, method, params):
    s = load()
    p = list(params) + [None] * 4
    if method == "auth.login_ex":
        a = p[0] or {}
        ok = a.get("username") == s["user"] and (
            (a.get("mechanism") == "PASSWORD_PLAIN" and a.get("password") == s["password"])
            or (a.get("mechanism") == "API_KEY_PLAIN" and any(k["key"] == a.get("api_key") for k in s["keys"])))
        session["authed"] = ok
        return {"response_type": "SUCCESS" if ok else "AUTH_ERR"}
    if not session.get("authed"):
        raise Err("Not authenticated")
    r = None
    if method == "system.version":
        r = "TrueNAS-27.0.1"
    elif method == "api_key.query":
        r = [{"id": k["id"], "name": k["name"]} for k in match(s["keys"], p[0])]
    elif method == "api_key.delete":
        s["keys"] = [k for k in s["keys"] if k["id"] != p[0]]
        r = True
    elif method == "api_key.create":
        k = {"id": s["next_key"], "name": p[0]["name"], "username": p[0]["username"], "key": f"{s['next_key']}-fakekey{s['next_key']}"}
        s["next_key"] += 1
        s["keys"].append(k)
        r = dict(k)
    elif method == "interface.query":
        r = s["interfaces"]
    elif method == "interface.has_pending_changes":
        r = s["pending"]
    elif method == "interface.update":
        for i in s["interfaces"]:
            if i["id"] == p[0]:
                i.update(p[1])
        s["pending"] = True
        r = True
    elif method == "interface.commit":
        r = None
    elif method == "interface.checkin":
        s["pending"] = False
        r = None
    elif method == "network.configuration.config":
        r = s["network"]
    elif method == "network.configuration.update":
        s["network"].update(p[0])
        r = s["network"]
    elif method == "disk.query":
        r = s["disks"]
    elif method == "boot.get_disks":
        r = s["boot"]
    elif method == "pool.query":
        r = match(s["pools"], p[0])
    elif method == "pool.create":
        pool = {"id": len(s["pools"]) + 1, "name": p[0]["name"],
                "topology": {"data": [{"type": p[0]["topology"]["data"][0]["type"], "disk": None,
                                       "children": [{"disk": n} for n in p[0]["topology"]["data"][0]["disks"]]}]}}
        s["pools"].append(pool)
        s["datasets"].append({"id": p[0]["name"]})
        r = job(s, pool)
    elif method == "core.get_jobs":
        r = [s["jobs"][str(f[2])] for f in p[0] or [] if str(f[2]) in s["jobs"]]
    elif method == "pool.dataset.query":
        r = match(s["datasets"], p[0])
    elif method == "pool.dataset.create":
        if not any(x["name"] == p[0]["name"].split("/")[0] for x in s["pools"]):
            raise Err(f"[ENOENT] pool for {p[0]['name']} does not exist")
        s["datasets"].append({"id": p[0]["name"]})
        r = {"id": p[0]["name"]}
    elif method == "sharing.nfs.query":
        r = match(s["shares"], p[0])
    elif method == "sharing.nfs.create":
        sh = dict(p[0], id=s["next_share"])
        s["next_share"] += 1
        s["shares"].append(sh)
        r = sh
    elif method == "sharing.nfs.update":
        for sh in s["shares"]:
            if sh["id"] == p[0]:
                sh.update(p[1])
                r = sh
    elif method == "reporting.exporters.query":
        if "exporters" not in s:
            raise Err("Method does not exist", -32601)
        r = match(s["exporters"], p[0] if p else [])
    elif method == "reporting.exporters.create":
        e = dict(p[0], id=s["next_exporter"])
        s["next_exporter"] += 1
        s["exporters"].append(e)
        r = e
    elif method == "reporting.exporters.update":
        for e in s["exporters"]:
            if e["id"] == p[0]:
                e.update(p[1])
                r = e
    elif method == "nfs.config":
        r = s["nfs"]
    elif method == "nfs.update":
        s["nfs"].update(p[0])
        r = s["nfs"]
    elif method == "service.query":
        r = match([s["service"]], p[0])
    elif method == "service.update":
        s["service"].update(p[1])
        r = s["service"]["id"]
    elif method == "service.control":
        if p[0] == "START":
            s["service"]["state"] = "RUNNING"
        r = job(s, True)
    else:
        raise Err(f"Method {method!r} not found", -32601)
    save(s)
    return r


def recv_exact(c, n, buf):
    while len(buf[0]) < n:
        data = c.recv(65536)
        if not data:
            raise ConnectionError
        buf[0] += data
    out, buf[0] = buf[0][:n], buf[0][n:]
    return out


def send(c, obj):
    data = json.dumps(obj).encode()
    n = len(data)
    head = bytes([0x81]) + (bytes([n]) if n < 126 else bytes([126]) + struct.pack("!H", n) if n < 65536
                            else bytes([127]) + struct.pack("!Q", n))
    c.sendall(head + data)


def serve(c):
    buf = [b""]
    while b"\r\n\r\n" not in buf[0]:
        data = c.recv(65536)
        if not data:
            return
        buf[0] += data
    head, buf[0] = buf[0].split(b"\r\n\r\n", 1)
    if not head.split(b"\r\n", 1)[0].startswith(b"GET /api/current "):
        c.sendall(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n")
        return
    key = [l.split(b":", 1)[1].strip() for l in head.split(b"\r\n") if l.lower().startswith(b"sec-websocket-key:")][0]
    accept = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
    c.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
              b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")
    session = {}
    while True:
        b0, b1 = recv_exact(c, 2, buf)
        n = b1 & 0x7F
        if n == 126:
            n = struct.unpack("!H", recv_exact(c, 2, buf))[0]
        elif n == 127:
            n = struct.unpack("!Q", recv_exact(c, 8, buf))[0]
        mask = recv_exact(c, 4, buf) if b1 & 0x80 else b"\0\0\0\0"
        data = bytes(b ^ mask[i % 4] for i, b in enumerate(recv_exact(c, n, buf)))
        if b0 & 0x0F == 0x8:
            return
        msg = json.loads(data)
        note(msg["method"], msg.get("params"))
        try:
            send(c, {"jsonrpc": "2.0", "id": msg["id"], "result": call(session, msg["method"], msg.get("params") or [])})
        except Err as e:
            send(c, {"jsonrpc": "2.0", "id": msg["id"],
                     "error": {"code": e.code, "message": str(e), "data": {"errname": "ENOMETHOD" if e.code == -32601 else "EFAULT", "reason": str(e)}}})


def main():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(os.path.join(d, "cert.pem"), os.path.join(d, "key.pem"))
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", 0))
    srv.listen(4)
    with open(os.path.join(d, "port.tmp"), "w") as f:
        f.write(str(srv.getsockname()[1]))
    os.replace(os.path.join(d, "port.tmp"), os.path.join(d, "port"))
    while True:
        raw, _ = srv.accept()
        try:
            c = ctx.wrap_socket(raw, server_side=True)
        except (ssl.SSLError, OSError):
            raw.close()
            continue
        try:
            serve(c)
        except (ConnectionError, OSError, ValueError):
            pass
        finally:
            c.close()


if __name__ == "__main__":
    main()
