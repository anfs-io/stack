"""truenas.py: a TrueNAS (25.04 and later; the lab's is 27.0) as cim's truenas kind sees it, through
its middleware's JSON-RPC 2.0 API over a WebSocket (wss://<address>/api/current). The standard
library only, so it runs in cim's venv with nothing added.

  truenas.py plan|apply|verify <entry_dir> <secrets_dir>

<entry_dir> is the entry's run directory (entry.json, site.json: play.sh); <secrets_dir> is where
cim keeps the entry's secrets (0700). It prints one JSON object on stdout:

  {"lines": [[sign, what], ...],   what it would do (plan), did (apply), or finds wrong (verify)
   "changed": n,                   how many of those apply did
   "problems": [...],              verify: what is not as declared (empty: it passes)
   "notes": [...],                 what a person should know (a share no longer declared, kept)
   "storages": [...],              the Proxmox storages the shares are: {id, server, export, content}
   "outputs": {...}}               what the entry publishes

and exits 1 with one line on stderr when it cannot go on. No secret reaches either.

The steps, each looked at first and done only when it is not so already:

  1. the API key: cim logs in with its own key (secrets_dir/api-key, 0600); with none yet (or a
     key the NAS no longer takes) it logs in once as the admin, with the password from the file
     the entry names (admin.password_file, 0600 or 0400: the lab's is pmm's), and makes a key
     named cim-<site>-<entry> for that user, keeping it. From then on the password is not read.
     The NAS's certificate is pinned at that first login (secrets_dir/cert-sha256): another one
     later is refused.
  2. the interfaces (anfs-pj692), each port matched by its MAC (the entry's mac and storage_mac,
     else the NAS's in hosts.yml, which the playbook passes in CIM_TRUENAS_HOST; else the port the
     API answers on, and the one other physical port): mgmt as declared (mgmt: static, its address
     on the LAN's prefix; mgmt: dhcp; unset, either, as long as it is at its address: a DHCP
     reservation is as declared); the storage network's storage_address a static alias (TrueNAS
     takes DHCP on one interface only), DHCP off. Each port that differs is staged
     (interface.update), then committed with a rollback (interface.commit) and checked in
     (interface.checkin; from the address again when the change cut the connection): a change
     that cuts the NAS off undoes itself. Then the default route and DNS, the site's lan.gateway
     and lan.dns (network.configuration.update); with DHCP on mgmt, the lease's are compared
     (its state): DNS set when they differ, a gateway that differs a note (mgmt: static sets it)
  3. the pool: made when missing (pool.create, a job), from the disks named (by serial or name),
     never from a disk another pool or the boot pool uses
  4. a dataset per share (<pool>/<share>) and its NFS share, open to the storage network alone
     (networks: [storage_cidr], root mapped to root: Proxmox writes as root), or to the share's
     networks:. A share that is not a Proxmox storage (storage: false) may name its writer,
     mapall: {uid, gid, name}: the group and the user made when missing (no password, nologin),
     the dataset theirs (filesystem.setperm, mode 0750), every client user mapped to them (a
     rootless podman's container root is its account's uid on the client)
  5. the NFS service: bound to storage_address, enabled, running
  6. the Graphite exporter (Reporting, the only exporter TrueNAS 27 has): the NAS's metrics to
     the site's telemetry (site.json's telemetry: a pcm-telemetry entry's address, Graphite on
     2003, VictoriaMetrics' listener), named cim, prefix truenas, namespace the entry's name.
     reporting.exporters.* is TrueNAS's documented API, unverified on a real NAS: one without it
     is a note (a problem for verify), never a failure of the rest

Nothing is ever taken away: a share or dataset no longer declared stays, and is said.
"""

import base64
import hashlib
import json
import os
import socket
import ssl
import struct
import sys
import time

API_PATH = "/api/current"
PLAIN = ("PASSWORD_PLAIN", "API_KEY_PLAIN")


class Fail(Exception):
    pass


def say(msg):
    print(msg, file=sys.stderr, flush=True)


# --- WebSocket (client side, over TLS) ----------------------------------------------------------

class WebSocket:
    """RFC 6455's client side, text frames, over TLS. The NAS's certificate is its own (self-signed):
    it is not checked against a CA but pinned by its sha256 (the caller compares it)."""

    def __init__(self, host, port, path, timeout):
        raw = socket.create_connection((host, port), timeout=timeout)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        self.sock = ctx.wrap_socket(raw, server_hostname=host)
        self.cert_sha256 = hashlib.sha256(self.sock.getpeercert(binary_form=True) or b"").hexdigest()
        self.buf = b""
        key = base64.b64encode(os.urandom(16)).decode()
        req = (f"GET {path} HTTP/1.1\r\nHost: {host}\r\nUpgrade: websocket\r\n"
               f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n")
        self.sock.sendall(req.encode())
        while b"\r\n\r\n" not in self.buf:
            self._fill()
        head, self.buf = self.buf.split(b"\r\n\r\n", 1)
        status = head.split(b"\r\n", 1)[0].decode(errors="replace")
        if " 101 " not in status + " ":
            raise ConnectionError(f"no websocket at {path}: {status}")

    def settimeout(self, t):
        self.sock.settimeout(t)

    def _fill(self):
        data = self.sock.recv(65536)
        if not data:
            raise ConnectionError("the connection closed")
        self.buf += data

    def _take(self, n):
        while len(self.buf) < n:
            self._fill()
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def _send(self, opcode, payload):
        head = bytes([0x80 | opcode])
        n = len(payload)
        if n < 126:
            head += bytes([0x80 | n])
        elif n < 65536:
            head += bytes([0x80 | 126]) + struct.pack("!H", n)
        else:
            head += bytes([0x80 | 127]) + struct.pack("!Q", n)
        mask = os.urandom(4)
        self.sock.sendall(head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))

    def send(self, text):
        self._send(0x1, text.encode())

    def recv(self):
        """The next text message; None when the server closed the connection."""
        parts = []
        while True:
            b0, b1 = self._take(2)
            fin, opcode, n = b0 & 0x80, b0 & 0x0F, b1 & 0x7F
            if n == 126:
                n = struct.unpack("!H", self._take(2))[0]
            elif n == 127:
                n = struct.unpack("!Q", self._take(8))[0]
            mask = self._take(4) if b1 & 0x80 else None
            data = self._take(n)
            if mask:
                data = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
            if opcode == 0x8:
                return None
            if opcode == 0x9:
                self._send(0xA, data)
                continue
            if opcode == 0xA:
                continue
            parts.append(data)
            if fin:
                return b"".join(parts).decode()

    def close(self):
        try:
            self._send(0x8, b"")
        except OSError:
            pass
        self.sock.close()


# --- JSON-RPC ------------------------------------------------------------------------------------

class RPCError(Fail):
    def __init__(self, method, message, errname=""):
        super().__init__(f"{method}: {message}")
        self.errname = errname


class RPC:
    """JSON-RPC 2.0 as TrueNAS's middleware speaks it: positional params; a job's call returns its
    id, which job() follows to its end (core.get_jobs). Secrets given are scrubbed from errors."""

    def __init__(self, ws, secrets=()):
        self.ws = ws
        self.next_id = 0
        self.secrets = [s for s in secrets if s]

    def scrub(self, text):
        for s in self.secrets:
            text = text.replace(s, "<secret>")
        return text

    def call(self, method, *params, timeout=60):
        self.next_id += 1
        rid = self.next_id
        self.ws.settimeout(timeout)
        self.ws.send(json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": list(params)}))
        while True:
            text = self.ws.recv()
            if text is None:
                raise ConnectionError(f"{method}: the NAS closed the connection")
            msg = json.loads(text)
            if "method" in msg or msg.get("id") != rid:
                continue  # a notification, or an answer to something else
            err = msg.get("error")
            if err is not None:
                data = err.get("data") or {} if isinstance(err, dict) else {}
                detail = (data.get("reason") if isinstance(data, dict) else "") or (
                    err.get("message", "") if isinstance(err, dict) else str(err))
                raise RPCError(method, self.scrub(str(detail)), data.get("errname", "") if isinstance(data, dict) else "")
            return msg.get("result")

    def job(self, method, *params, timeout=900):
        """A job method: its id, then core.get_jobs until it ends; its result, or a Fail."""
        jid = self.call(method, *params)
        if not isinstance(jid, int):
            return jid  # an older middleware answering with the result itself
        deadline = time.time() + timeout
        while time.time() < deadline:
            jobs = self.call("core.get_jobs", [["id", "=", jid]])
            j = jobs[0] if jobs else {}
            state = j.get("state")
            if state == "SUCCESS":
                return j.get("result")
            if state in ("FAILED", "ABORTED"):
                raise Fail(self.scrub(f"{method}: {j.get('error') or state}"))
            time.sleep(1)
        raise Fail(f"{method}: job {jid} did not end in {timeout}s")


# --- what the entry declares ---------------------------------------------------------------------

def load(entry_dir):
    with open(os.path.join(entry_dir, "entry.json")) as f:
        entry = json.load(f)
    with open(os.path.join(entry_dir, "site.json")) as f:
        site = json.load(f)
    return entry, site


def declared(entry, site):
    """The entry with its defaults, checked: a dict of what the steps need."""
    name = entry.get("name", "")
    addr = str(entry.get("address") or "")
    hosts = site.get("hosts") or {}
    addr = hosts.get(addr, addr)  # a host's name in hosts.yml: its target address
    if not addr:
        raise Fail(f"{name}: address: the NAS's address (or its name in hosts.yml) is required")
    admin = entry.get("admin") or {}
    pool = entry.get("pool") or {}
    if not pool.get("name"):
        raise Fail(f"{name}: pool: {{name: <pool>, layout: mirror, disks: [<serial or name>, ...]}} is required")
    layout = str(pool.get("layout") or "mirror").upper()
    if layout not in ("MIRROR", "STRIPE", "RAIDZ1", "RAIDZ2", "RAIDZ3"):
        raise Fail(f"{name}: pool.layout {pool.get('layout')} is not one of mirror, stripe, raidz1, raidz2, raidz3")
    storage = (site.get("storage") or {}).get("cidr") or ""
    shares = entry.get("shares")
    if shares is None:
        shares = {"backups": {"content": ["backup"]}, "iso": {"content": ["iso"]}}
    if not isinstance(shares, dict) or not shares:
        raise Fail(f"{name}: shares: a map of <share>: {{content: [...]}} (default backups and iso)")
    out = []
    for share, spec in shares.items():
        spec = spec or {}
        is_storage = spec.get("storage", True)
        if not isinstance(is_storage, bool):
            raise Fail(f"{name}: share {share}: storage: true (a Proxmox storage, the default) or false")
        content = (spec.get("content") or ["backup" if share == "backups" else share]) if is_storage else []
        nets = spec.get("networks") or ([storage] if storage else [])
        if not nets:
            raise Fail(f"{name}: share {share}: the site has no storage network (storage_cidr in "
                       f"group_vars/all.yml) and the share names no networks: an NFS share is never open to all")
        out.append({"name": share, "dataset": f"{pool['name']}/{share}", "path": f"/mnt/{pool['name']}/{share}",
                    "networks": sorted(str(n) for n in nets), "content": sorted(content),
                    "storage": f"{name}-{share}" if is_storage else None,
                    "mapall": mapall(name, share, spec.get("mapall"), is_storage)})
    sa = str(entry.get("storage_address") or "")
    prefix = storage.split("/")[1] if "/" in storage else "24"
    host = host_facts(entry, site)
    mgmt = str(entry.get("mgmt") or "").lower()
    if mgmt not in ("", "static", "dhcp"):
        raise Fail(f"{name}: mgmt: static or dhcp (unset: either, as long as it is at {addr})")
    lan = site.get("lan") or {}
    lan_cidr = str(lan.get("cidr") or "")
    return {
        "name": name, "site": site.get("name", ""), "address": addr,
        "user": admin.get("user") or "truenas_admin",
        "password_file": os.path.expanduser(str(admin.get("password_file") or "")),
        "storage_address": sa, "storage_prefix": int(prefix),
        "storage_mac": str(entry.get("storage_mac") or host.get("storage_mac") or "").lower(),
        "mac": str(entry.get("mac") or host.get("mac") or "").lower(), "mgmt": mgmt,
        "lan_prefix": int(lan_cidr.split("/")[1]) if "/" in lan_cidr else None,
        "gateway": str(lan.get("gateway") or ""), "dns": [str(x) for x in (lan.get("dns") or [])][:3],
        "pool": pool["name"], "layout": layout, "disks": [str(d) for d in pool.get("disks") or []],
        "shares": out, "key_name": f"cim-{site.get('name', '')}-{name}",
        "port": int(entry.get("port") or 443),
        "graphite": graphite(site),
    }


def host_facts(entry, site):
    """The NAS's MACs in hosts.yml ({mac, storage_mac}), as the playbook passes them
    (CIM_TRUENAS_HOST, JSON); {} when it does not."""
    try:
        h = json.loads(os.environ.get("CIM_TRUENAS_HOST") or "{}")
    except ValueError:
        return {}
    return h if isinstance(h, dict) else {}


def mapall(name, share, spec, is_storage):
    """A share's writer, {uid, gid, name}: every client user mapped to it (NFS's mapall), the user
    and its group made on the NAS when missing, the dataset theirs. None: root mapped to root."""
    if spec is None:
        return None
    where = f"{name}: share {share}: mapall"
    if is_storage:
        raise Fail(f"{where} is for a share that is not a Proxmox storage (storage: false): Proxmox writes as root")
    if not isinstance(spec, dict) or not isinstance(spec.get("uid"), int) or not isinstance(spec.get("gid"), int) \
            or not spec.get("name"):
        raise Fail(f"{where}: {{uid: <n>, gid: <n>, name: <user and group>}}, e.g. {{uid: 1000, gid: 1000, name: node2-snap}}: "
                   f"the uid the client's writer has (rootless podman: the account's)")
    user = str(spec["name"])
    if not user.replace("-", "").replace("_", "").isalnum() or not user[0].isalpha() or len(user) > 32:
        raise Fail(f"{where}.name: {user} is not a user name (letters, digits, - and _)")
    if not (0 < spec["uid"] < 2**31 and 0 < spec["gid"] < 2**31):
        raise Fail(f"{where}: uid and gid are above 0 (never root's)")
    return {"uid": spec["uid"], "gid": spec["gid"], "name": user}


def graphite(site):
    """Where the NAS's Graphite exporter sends: the site's pcm-telemetry ({address, port}), else None."""
    t = site.get("telemetry") or {}
    if t.get("kind") != "pcm-telemetry" or not t.get("address"):
        return None
    return {"address": t["address"], "port": int(t.get("graphite_port") or 2003)}


# --- the secrets ---------------------------------------------------------------------------------

def read_secret(path, what):
    st = os.stat(path)
    if st.st_mode & 0o077:
        raise Fail(f"{path} ({what}) is readable by others (mode {oct(st.st_mode & 0o777)}): chmod 600 it")
    with open(path) as f:
        return f.read().strip()


def write_secret(path, value):
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(value + "\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


# --- the steps -----------------------------------------------------------------------------------

class Run:
    def __init__(self, mode, d, secrets_dir):
        self.mode, self.d, self.secrets_dir = mode, d, secrets_dir
        self.lines, self.problems, self.notes, self.changed = [], [], [], 0
        self.key_file = os.path.join(secrets_dir, "api-key")
        self.pin_file = os.path.join(secrets_dir, "cert-sha256")
        self.rpc = None

    @property
    def doing(self):
        return self.mode == "apply"

    def todo(self, sign, what, fn=None):
        """A step that is not so: a line; apply does it, verify counts it a problem."""
        self.lines.append([sign, what])
        if self.mode == "verify":
            self.problems.append(what)
        elif self.doing and fn:
            fn()
            self.changed += 1

    # 1. the connection, the login, the key
    def connect(self):
        d = self.d
        try:
            ws = WebSocket(d["address"], d["port"], API_PATH, timeout=20)
        except (OSError, ConnectionError, ssl.SSLError) as e:
            raise Fail(f"no API at wss://{d['address']}:{d['port']}{API_PATH} ({e}): TrueNAS 25.04 or later, its web UI up")
        if os.path.exists(self.pin_file):
            with open(self.pin_file) as f:
                pin = f.read().strip()
            if pin and pin != ws.cert_sha256:
                ws.close()
                raise Fail(f"{d['address']}'s certificate is not the one pinned at its adoption ({self.pin_file}): "
                           f"if it was replaced on purpose, remove that file and apply again")
        self.cert = ws.cert_sha256
        self.rpc = RPC(ws)

    def login(self, mechanism, secret):
        field = "password" if mechanism == "PASSWORD_PLAIN" else "api_key"
        self.rpc.secrets.append(secret)
        r = self.rpc.call("auth.login_ex", {"mechanism": mechanism, "username": self.d["user"], field: secret})
        return (r or {}).get("response_type") == "SUCCESS"

    def authenticate(self):
        d = self.d
        if os.path.exists(self.key_file):
            if self.login("API_KEY_PLAIN", read_secret(self.key_file, "cim's API key")):
                return
            if self.mode == "verify":
                raise Fail(f"{d['address']} does not take cim's API key ({self.key_file}): cim service apply {d['name']} makes a new one")
            say(f"{d['address']} does not take cim's API key any more: a new one, through the admin's password")
        elif self.mode == "verify":
            raise Fail(f"{d['name']} is not adopted yet (no API key of cim's): cim service apply {d['name']}")
        if not d["password_file"]:
            raise Fail(f"{d['name']}: admin.password_file: the file the admin's password is in (first contact only)")
        if not os.path.exists(d["password_file"]):
            raise Fail(f"{d['password_file']} (admin.password_file) is not there")
        password = read_secret(d["password_file"], "the admin's password")
        if not self.login("PASSWORD_PLAIN", password):
            raise Fail(f"{d['address']} refused {d['user']}'s password from {d['password_file']}")

        def make_key():
            for k in self.rpc.call("api_key.query", [["name", "=", d["key_name"]]]) or []:
                self.rpc.call("api_key.delete", k["id"])
            key = self.rpc.call("api_key.create", {"name": d["key_name"], "username": d["user"]})["key"]
            self.rpc.secrets.append(key)
            write_secret(self.key_file, key)
            write_secret(self.pin_file, self.cert)

        self.todo("+", f"api key {d['key_name']} for {d['user']}, kept in {self.key_file} (0600); "
                       f"the admin's password not read again", make_key)

    # 2. the interfaces: mgmt and the storage network's port, then the default route and DNS
    @staticmethod
    def port_mac(p):
        return str((p.get("state") or {}).get("link_address") or "").lower()

    @staticmethod
    def port_addrs(p, key):
        src = (p.get("state") or {}).get("aliases") if key == "state" else p.get("aliases")
        return [f"{a.get('address')}/{a.get('netmask')}" for a in src or [] if a.get("type") == "INET"]

    def interfaces(self):
        d = self.d
        mac, addrs = self.port_mac, self.port_addrs
        ports = [p for p in self.rpc.call("interface.query") or [] if p.get("type") == "PHYSICAL"]

        def listing(ps):
            return ", ".join(f"{p['name']} {mac(p)}" for p in ps) or "none"

        # mgmt: by its MAC, else the port the API answers on
        if d["mac"]:
            hit = [p for p in ports if mac(p) == d["mac"]]
            if not hit:
                raise Fail(f"no port with mac {d['mac']} (the NAS's in hosts.yml, or the entry's mac): {listing(ports)}")
        else:
            hit = [p for p in ports if any(a.split("/")[0] == d["address"] for a in addrs(p, "state"))]
        mgmt = hit[0] if hit else None
        stage = []  # (port, payload, what)
        if mgmt is not None:
            at = any(a.split("/")[0] == d["address"] for a in addrs(mgmt, "state"))
            static = f"{d['address']}/{d['lan_prefix']}" if d["lan_prefix"] else ""
            is_static = not mgmt.get("ipv4_dhcp") and static and addrs(mgmt, "config") == [static]
            if d["mgmt"] == "dhcp":
                ok = bool(mgmt.get("ipv4_dhcp"))
                payload, what = {"ipv4_dhcp": True, "aliases": []}, "DHCP"
            else:
                ok = is_static or (d["mgmt"] == "" and bool(mgmt.get("ipv4_dhcp")) and at)
                payload = {"ipv4_dhcp": False, "aliases": [{"type": "INET", "address": d["address"], "netmask": d["lan_prefix"]}]}
                what = f"{static} static"
                if not ok and not d["lan_prefix"]:
                    raise Fail(f"port {mgmt['name']} (mgmt) is not at {d['address']}, and the site has no lan cidr to make it static on")
            if not ok:
                stage.append((mgmt, payload, f"port {mgmt['name']} ({mac(mgmt)}): mgmt, {what}"))
        # the storage network's port: by storage_mac, else the one physical port that is not mgmt
        if d["storage_address"]:
            if d["storage_mac"]:
                cands = [p for p in ports if mac(p) == d["storage_mac"]]
                if not cands:
                    raise Fail(f"no port with storage_mac {d['storage_mac']}: {listing(ports)}")
            else:
                cands = [p for p in ports if p is not mgmt
                         and not any(a.split("/")[0] == d["address"] for a in addrs(p, "state"))]
                if len(cands) != 1:
                    raise Fail(f"which port is the storage network's? {listing(cands) if cands else 'none but the API one'}"
                               f": set storage_mac to it (the NAS needs a second NIC on the storage network)")
            port = cands[0]
            if mgmt is not None and port["id"] == mgmt["id"]:
                raise Fail(f"port {port['name']} is both mgmt and the storage network's: their MACs are the same")
            want = f"{d['storage_address']}/{d['storage_prefix']}"
            if port.get("ipv4_dhcp") or addrs(port, "config") != [want]:
                stage.append((port, {"ipv4_dhcp": False, "aliases": [{"type": "INET", "address": d["storage_address"],
                                                                      "netmask": d["storage_prefix"]}]},
                              f"port {port['name']} ({mac(port)}): {want} static on the storage network (DHCP off)"))
        if stage:
            self.todo("~", "; ".join(w for _, _, w in stage)
                      + " (interface.update, commit with a 60 s rollback, checkin)", lambda: self.commit(stage))
        self.network(mgmt)

    def commit(self, stage):
        """Stage each port, commit with a rollback, check in: from the address again when the
        commit cut the connection (TrueNAS puts the old configuration back unless checked in)."""
        d = self.d
        if self.rpc.call("interface.has_pending_changes"):
            raise Fail(f"{d['address']} has network changes pending (its web UI): commit or roll them back first")
        for port, payload, _ in stage:
            self.rpc.call("interface.update", port["id"], payload)
        try:
            self.rpc.call("interface.commit", {"rollback": True, "checkin_timeout": 60})
            self.rpc.call("interface.checkin")
            return
        except (OSError, ConnectionError, ssl.SSLError):
            pass
        deadline = time.time() + 50
        while True:
            try:
                self.connect()
                self.login("API_KEY_PLAIN", read_secret(self.key_file, "cim's API key"))
                self.rpc.call("interface.checkin")
                return
            except (OSError, ConnectionError, ssl.SSLError) as e:
                if time.time() > deadline:
                    raise Fail(f"{d['address']} did not answer after its network change ({e}): TrueNAS puts the "
                               f"old configuration back by itself within 60 s; look at its console before trying again")
                time.sleep(3)

    def network(self, mgmt):
        """The default route and DNS: the site's lan.gateway and lan.dns."""
        d = self.d
        if not d["gateway"] and not d["dns"]:
            return
        cfg = self.rpc.call("network.configuration.config") or {}
        dhcp = mgmt is not None and bool(mgmt.get("ipv4_dhcp")) and d["mgmt"] != "static"
        # with DHCP on mgmt, what runs (the lease's, its state) counts; the settings otherwise
        now = cfg.get("state") or cfg if dhcp else cfg
        want = {}
        if d["dns"]:
            want.update({f"nameserver{i + 1}": (d["dns"][i] if i < len(d["dns"]) else "") for i in range(3)})
        diff = {k: v for k, v in want.items() if str(now.get(k) or "") != v}
        if d["gateway"] and str(now.get("ipv4gateway") or "") != d["gateway"]:
            if dhcp:
                self.notes.append(f"default route: the DHCP lease's is {now.get('ipv4gateway') or 'none'}, the site's "
                                  f"{d['gateway']} (mgmt: static sets it)")
            else:
                diff["ipv4gateway"] = d["gateway"]
        if diff:
            self.todo("~", "network: " + ", ".join(f"{k} {now.get(k) or '-'} -> {v or '-'}" for k, v in diff.items()),
                      lambda: self.rpc.call("network.configuration.update", diff))

    # 3. the pool
    def pool(self):
        d = self.d
        if self.rpc.call("pool.query", [["name", "=", d["pool"]]]):
            return
        disks = self.rpc.call("disk.query") or []
        used = set()
        for p in self.rpc.call("pool.query") or []:
            stack = list(((p.get("topology") or {}).values()))
            while stack:
                v = stack.pop()
                if isinstance(v, list):
                    stack.extend(v)
                elif isinstance(v, dict):
                    if v.get("disk"):
                        used.add(v["disk"])
                    stack.extend(v.get("children") or [])
        try:
            used.update(self.rpc.call("boot.get_disks") or [])
        except RPCError:
            pass
        free = [x for x in disks if x.get("name") not in used]
        if not d["disks"]:
            raise Fail(f"pool {d['pool']} is not there and pool.disks names none to make it from; free: "
                       + (", ".join(f"{x['name']} (serial {x.get('serial') or '-'})" for x in free) or "none"))
        names = []
        for want in d["disks"]:
            hit = [x for x in disks if want in (x.get("serial"), x.get("name"))]
            if not hit:
                raise Fail(f"pool.disks: no disk {want} (by serial or name) on {d['address']}")
            if hit[0]["name"] in used:
                raise Fail(f"pool.disks: {want} ({hit[0]['name']}) is in another pool or the boot pool")
            names.append(hit[0]["name"])
        layout = d["layout"]

        def make():
            self.rpc.job("pool.create", {"name": d["pool"], "topology": {"data": [{"type": layout, "disks": names}]}})

        self.todo("+", f"pool {d['pool']}: {layout.lower()} of {', '.join(d['disks'])} (what is on them is lost)", make)

    # 4. the datasets and the shares (a share's writer first: its group and user, mapall)
    def writer(self, m):
        """The group and the user a mapall share writes as: made when missing; one of that name
        with another id is refused (cim renumbers nothing), as is the id held by another name."""
        groups = self.rpc.call("group.query", [["group", "=", m["name"]]]) or []
        by_gid = [g for g in self.rpc.call("group.query", [["gid", "=", m["gid"]]]) or [] if g.get("group") != m["name"]]
        if groups and groups[0].get("gid") != m["gid"]:
            raise Fail(f"group {m['name']} on the NAS has gid {groups[0].get('gid')}, not {m['gid']}: cim renumbers nothing")
        if not groups and by_gid:
            raise Fail(f"gid {m['gid']} on the NAS is group {by_gid[0].get('group')}'s, not {m['name']}'s")
        users = self.rpc.call("user.query", [["username", "=", m["name"]]]) or []
        by_uid = [u for u in self.rpc.call("user.query", [["uid", "=", m["uid"]]]) or [] if u.get("username") != m["name"]]
        if users and users[0].get("uid") != m["uid"]:
            raise Fail(f"user {m['name']} on the NAS has uid {users[0].get('uid')}, not {m['uid']}: cim renumbers nothing")
        if not users and by_uid:
            raise Fail(f"uid {m['uid']} on the NAS is user {by_uid[0].get('username')}'s, not {m['name']}'s")

        def group_id():
            return (self.rpc.call("group.query", [["group", "=", m["name"]]]) or [{}])[0].get("id")

        if not groups:
            self.todo("+", f"group {m['name']} (gid {m['gid']})",
                      lambda: self.rpc.call("group.create", {"name": m["name"], "gid": m["gid"], "smb": False}))
        if not users:
            self.todo("+", f"user {m['name']} (uid {m['uid']}, group {m['name']}; no password, nologin)",
                      lambda: self.rpc.call("user.create", {
                          "username": m["name"], "uid": m["uid"], "full_name": f"cim: {m['name']}, an NFS share's writer",
                          "group": group_id(), "group_create": False, "password_disabled": True,
                          "shell": "/usr/sbin/nologin", "home": "/var/empty", "smb": False}))
        else:
            u = users[0]
            primary = (u.get("group") or {}).get("bsdgrp_gid")
            if primary is not None and primary != m["gid"]:
                self.todo("~", f"user {m['name']}: primary group gid {primary} -> {m['gid']} ({m['name']})",
                          lambda: self.rpc.call("user.update", u["id"], {"group": group_id()}))
            if not u.get("password_disabled", True):
                self.todo("~", f"user {m['name']}: password disabled",
                          lambda: self.rpc.call("user.update", u["id"], {"password_disabled": True}))

    def owner(self, s):
        """A mapall share's dataset: its writer's, mode 0750."""
        m = s["mapall"]
        try:
            st = self.rpc.call("filesystem.stat", s["path"])
        except RPCError:
            st = None  # not there yet (a check run, before the dataset is made)
        have = (st["uid"], st["gid"], st["mode"] & 0o777) if st else None
        if have != (m["uid"], m["gid"], 0o750):
            was = f" (was {have[0]}:{have[1]} {have[2]:o})" if have else ""
            self.todo("~", f"dataset {s['dataset']}: owner {m['uid']}:{m['gid']}, mode 750{was}",
                      lambda: self.rpc.job("filesystem.setperm", {"path": s["path"], "mode": "750", "uid": m["uid"],
                                                                  "gid": m["gid"], "options": {"stripacl": True}}))

    def shares(self):
        d = self.d
        for s in d["shares"]:
            m = s["mapall"]
            if m:
                self.writer(m)
            if not self.rpc.call("pool.dataset.query", [["id", "=", s["dataset"]]]):
                self.todo("+", f"dataset {s['dataset']}",
                          lambda s=s: self.rpc.call("pool.dataset.create", {"name": s["dataset"], "type": "FILESYSTEM"}))
            if m:
                self.owner(s)
            what = f"Proxmox storage {s['storage']}" if s["storage"] else f"share {s['name']}, written as {m['name'] if m else 'root'}"
            want = {"path": s["path"], "networks": s["networks"],
                    "maproot_user": None if m else "root", "maproot_group": None if m else "root",
                    "mapall_user": m["name"] if m else None, "mapall_group": m["name"] if m else None,
                    "enabled": True, "comment": f"cim {d['site']}/{d['name']}: {what}"}
            have = (self.rpc.call("sharing.nfs.query", [["path", "=", s["path"]]]) or [None])[0]
            if have is None:
                self.todo("+", f"nfs share {s['path']} for {', '.join(s['networks'])}"
                               + (f", every user mapped to {m['name']}" if m else ""),
                          lambda w=want: self.rpc.call("sharing.nfs.create", w))
                continue
            diff = [k for k in ("networks", "maproot_user", "maproot_group", "mapall_user", "mapall_group", "enabled")
                    if (sorted(have.get(k) or []) if k == "networks" else have.get(k) or None) != want[k]]
            if diff:
                self.todo("~", f"nfs share {s['path']}: " + ", ".join(f"{k} {have.get(k)} -> {want[k]}" for k in diff),
                          lambda i=have["id"], w=want: self.rpc.call("sharing.nfs.update", i, {k: w[k] for k in w if k != "path"}))
        known = {s["path"] for s in d["shares"]}
        for have in self.rpc.call("sharing.nfs.query", [["path", "^", f"/mnt/{d['pool']}/"]]) or []:
            if have.get("path") not in known and str(have.get("comment", "")).startswith(f"cim {d['site']}/{d['name']}:"):
                self.notes.append(f"nfs share {have['path']} is no longer declared: left as it is (cim takes no data away)")

    # 5. the NFS service
    def nfs(self):
        d = self.d
        if d["storage_address"]:
            bind = (self.rpc.call("nfs.config") or {}).get("bindip") or []
            if bind != [d["storage_address"]]:
                self.todo("~", f"nfs service: bound to {d['storage_address']} (was {', '.join(bind) or 'every address'})",
                          lambda: self.rpc.call("nfs.update", {"bindip": [d["storage_address"]]}))
        svc = (self.rpc.call("service.query", [["service", "=", "nfs"]]) or [{}])[0]
        if not svc.get("enable"):
            self.todo("~", "nfs service: started at boot", lambda: self.rpc.call("service.update", svc.get("id", "nfs"), {"enable": True}))
        if svc.get("state") != "RUNNING":
            def start():
                try:
                    self.rpc.job("service.control", "START", "nfs", {"silent": False})
                except RPCError as e:
                    if "ENOMETHOD" not in e.errname and "not found" not in str(e).lower():
                        raise
                    self.rpc.call("service.start", "nfs")
            self.todo("~", "nfs service: running", start)

    # 6. the Graphite exporter, to the site's telemetry
    EXPORTER = "cim"

    def reporting(self):
        g, d = self.d["graphite"], self.d
        if not g:
            return
        want = {"exporter_type": "GRAPHITE", "destination_ip": g["address"], "destination_port": g["port"],
                "prefix": "truenas", "namespace": d["name"], "update_every": 10, "buffer_on_failures": 10,
                "send_names_instead_of_ids": True, "matching_charts": "*"}
        where = f"{g['address']}:{g['port']}"
        try:
            have = self.rpc.call("reporting.exporters.query", [["name", "=", self.EXPORTER]]) or []
        except RPCError as e:
            what = f"reporting: this TrueNAS has no reporting.exporters API ({e}): its Graphite exporter to {where} is not set"
            self.notes.append(what)
            if self.mode == "verify":
                self.problems.append(what)
            return
        if not have:
            self.todo("+", f"reporting: Graphite exporter {self.EXPORTER} to {where} (the site's telemetry)",
                      lambda: self.rpc.call("reporting.exporters.create",
                                            {"name": self.EXPORTER, "enabled": True, "attributes": want}))
            return
        h = have[0]
        attrs = h.get("attributes") or {}
        diff = [k for k, v in want.items() if attrs.get(k) != v] + ([] if h.get("enabled") else ["enabled"])
        if diff:
            self.todo("~", f"reporting: Graphite exporter {self.EXPORTER}: {', '.join(diff)} (to {where})",
                      lambda: self.rpc.call("reporting.exporters.update", h["id"], {"enabled": True, "attributes": want}))

    def storages(self):
        d = self.d
        server = d["storage_address"] or d["address"]
        return [{"id": s["storage"], "server": server, "export": s["path"], "content": s["content"]}
                for s in d["shares"] if s["storage"]]

    def go(self):
        self.connect()
        self.authenticate()
        version = self.rpc.call("system.version")
        self.interfaces()
        self.pool()
        self.shares()
        self.nfs()
        self.reporting()
        self.rpc.ws.close()
        d = self.d
        return {
            "lines": self.lines, "changed": self.changed, "problems": self.problems, "notes": self.notes,
            "storages": self.storages(),
            "outputs": {"address": d["address"], "api": f"wss://{d['address']}:{d['port']}{API_PATH}",
                        "version": version, "pool": d["pool"],
                        "graphite": f"{d['graphite']['address']}:{d['graphite']['port']}" if d["graphite"] else None,
                        "shares": {s["name"]: {"path": s["path"], "storage": s["storage"],
                                               "server": d["storage_address"] or d["address"],
                                               "networks": s["networks"],
                                               "mapall": s["mapall"]} for s in d["shares"]}},
        }


def main(argv):
    if len(argv) != 4 or argv[1] not in ("plan", "apply", "verify"):
        print("usage: truenas.py plan|apply|verify <entry_dir> <secrets_dir>", file=sys.stderr)
        return 64
    mode, entry_dir, secrets_dir = argv[1:]
    try:
        entry, site = load(entry_dir)
        d = declared(entry, site)
        os.makedirs(secrets_dir, mode=0o700, exist_ok=True)
        out = Run(mode, d, secrets_dir).go()
    except (Fail, OSError, ConnectionError, ValueError, KeyError) as e:
        print(f"truenas: {e}", file=sys.stderr, flush=True)
        return 1
    print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
