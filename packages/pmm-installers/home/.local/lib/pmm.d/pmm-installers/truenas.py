"""truenas.py: install TrueNAS through its installer's JSON-RPC API (pmm's truenas kind, anfs-j00a).

Run by ~/.config/pmm/installers/truenas run, with pmm's ANFS_INSTALL_* (pmm's install.sh). The
standard library only: a small WebSocket client (RFC 6455, client side, text frames) and
JSON-RPC 2.0 over it, as the installer's server (aiohttp_rpc's WsJsonRpcServer) speaks it:
positional params, one object or none; notifications are requests with a method and no reply.

The steps: forward a host port to the guest's 8080; wait for the API; adopt (the connection is
then the installer's only client), authenticate with the key; system_info (the version, EFI or
BIOS), list_disks, list_network_interfaces; install {disks: [the system disk], set_pmbr: not EFI,
authentication: {truenas_admin, the password}, post_install: {DHCP on every interface}}, its
installation_progress notifications into the log; reboot. The VM was started with -no-reboot,
so the reboot ends it and pmm's build goes on to register the disk.

The admin password is ANFS_INSTALL_STATE/admin-password (0600), made here once and reused: it
never reaches the output, and an error the server sends back is scrubbed of it.
"""

import base64
import json
import os
import secrets
import shlex
import socket
import struct
import subprocess
import sys
import time

API_PORT = 8080
API_PATH = "/ws"
ADMIN = "truenas_admin"


class Fail(Exception):
    pass


def log(msg):
    print(msg, flush=True)


# --- WebSocket (client side) --------------------------------------------------------------------

class WebSocket:
    def __init__(self, host, port, path, timeout):
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.buf = b""
        key = base64.b64encode(os.urandom(16)).decode()
        req = (f"GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\nUpgrade: websocket\r\n"
               f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n")
        self.sock.sendall(req.encode())
        while b"\r\n\r\n" not in self.buf:
            self._fill()
        head, self.buf = self.buf.split(b"\r\n\r\n", 1)
        status = head.split(b"\r\n", 1)[0].decode(errors="replace")
        if " 101 " not in status + " ":
            raise ConnectionError(f"no websocket: {status}")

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

class RPC:
    def __init__(self, ws, secret=None):
        self.ws = ws
        self.next_id = 0
        self.secret = secret

    def _scrub(self, text):
        return text.replace(self.secret, "<the admin password>") if self.secret else text

    def call(self, method, param=None, on_note=None, timeout=60):
        self.next_id += 1
        rid = self.next_id
        req = {"jsonrpc": "2.0", "id": rid, "method": method, "params": [] if param is None else [param]}
        self.ws.settimeout(timeout)
        self.ws.send(json.dumps(req))
        while True:
            text = self.ws.recv()
            if text is None:
                raise ConnectionError(f"{method}: the installer closed the connection")
            msg = json.loads(text)
            if "method" in msg:
                if on_note:
                    on_note(msg["method"], msg.get("params"))
                continue
            if msg.get("id") != rid:
                continue
            if msg.get("error") is not None:
                err = msg["error"]
                detail = err.get("message", "") if isinstance(err, dict) else str(err)
                data = err.get("data") if isinstance(err, dict) else None
                if data:
                    detail += f" ({json.dumps(data)})"
                raise Fail(self._scrub(f"{method}: {detail}"))
            return msg.get("result")


# --- the install ---------------------------------------------------------------------------------

def env(name, default=None):
    v = os.environ.get(name, default)
    if v is None:
        raise Fail(f"{name} is not set: this runs as pmm's installer kind (pmm image build)")
    return v


def admin_password(state):
    """The password in <state>/admin-password, made (0600) when it is not there."""
    path = os.path.join(state, "admin-password")
    if os.path.exists(path):
        with open(path) as f:
            pw = f.read().strip()
        if len(pw) >= 6:
            log(f"admin password: {path} (kept from an earlier build)")
            return pw
    pw = secrets.token_urlsafe(24)
    os.makedirs(state, mode=0o700, exist_ok=True)
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(pw + "\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)
    log(f"admin password: {path} (made, 0600)")
    return pw


def forward(guest_port):
    cmd = shlex.split(env("ANFS_INSTALL_FORWARD")) + [str(guest_port)]
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if r.returncode != 0 or not r.stdout.strip().isdigit():
        raise Fail(f"no forward to the guest's {guest_port}: {r.stderr.strip() or r.stdout.strip()}")
    return int(r.stdout.strip())


def wait_api(port, deadline, secret):
    """An RPC connection once the installer's server answers (is_adopted works)."""
    start, said = time.time(), 0
    last = ""
    while time.time() < deadline:
        try:
            ws = WebSocket("127.0.0.1", port, API_PATH, timeout=10)
            rpc = RPC(ws, secret)
            adopted = rpc.call("is_adopted", timeout=10)
            log(f"the installer's API answers ({int(time.time() - start)}s)")
            return rpc, adopted
        except (OSError, ConnectionError, ValueError, Fail) as e:
            last = str(e)
        waited = int(time.time() - start)
        if waited - said >= 30:
            said = waited
            log(f"waiting for the installer's API ({waited}s; the ISO boots, GRUB waits 15s)")
        time.sleep(5)
    raise Fail(f"the installer's API did not answer at 127.0.0.1:{port} ({last or 'no answer'}); "
               f"the console: {os.environ.get('ANFS_INSTALL_SERIAL_LOG', '?')}")


def system_disk(disks):
    """The disk to install on: the build has one; else vda, the system disk pmm attaches first."""
    usable = [d for d in disks if not d.get("removable") and not d.get("name", "").startswith("sr")]
    names = [d.get("name") for d in usable]
    if len(usable) == 1:
        return usable[0]["name"]
    if "vda" in names:
        return "vda"
    raise Fail(f"which disk is the system disk? list_disks gives {names or 'none'}")


def main():
    start = time.time()
    timeout = int(env("ANFS_INSTALL_TIMEOUT", "3600"))
    deadline = start + timeout - 30
    secret = admin_password(env("ANFS_INSTALL_STATE"))

    port = forward(API_PORT)
    log(f"the guest's {API_PORT} is 127.0.0.1:{port}")
    rpc, adopted = wait_api(port, deadline, secret)
    if adopted:
        raise Fail("the installer is already adopted: another client is installing this machine")
    key = rpc.call("adopt")
    rpc.call("authenticate", key)
    log("adopted and authenticated")

    info = rpc.call("system_info") or {}
    if info.get("installation_running") or info.get("installation_completed"):
        raise Fail(f"the installer has run already: {json.dumps(info)}")
    efi = bool(info.get("efi"))
    disk = system_disk(rpc.call("list_disks") or [])
    nics = [n["name"] for n in (rpc.call("list_network_interfaces") or []) if n.get("name")]
    log(f"TrueNAS installer {info.get('version', '?')} ({'EFI' if efi else 'BIOS'}); "
        f"disk {disk}, set_pmbr {not efi}, {ADMIN}, DHCP on {', '.join(nics) or 'no interface'}")

    seen = {"last": None}

    def progress(method, params):
        if method != "installation_progress":
            return
        p = (params or [{}])[0] if isinstance(params, list) else (params or {})
        line = f"  {round(float(p.get('progress', 0)) * 100):3d}%  {p.get('message', '')}"
        if line != seen["last"]:
            seen["last"] = line
            log(line)

    t = time.time()
    rpc.call("install", {
        "disks": [disk],
        "set_pmbr": not efi,
        "authentication": {"username": ADMIN, "password": secret},
        "post_install": {"network_interfaces": [{"name": n, "ipv4_dhcp": True} for n in nics]},
    }, on_note=progress, timeout=max(60, deadline - time.time()))
    log(f"installed in {int(time.time() - t)}s; rebooting (the build's -no-reboot ends the VM)")

    # The reply may not come: the guest goes down under it
    try:
        rpc.call("reboot", timeout=30)
    except (OSError, ConnectionError, ValueError):
        pass
    rpc.ws.close()


if __name__ == "__main__":
    try:
        main()
    except (Fail, OSError, ValueError) as e:
        print(f"truenas: {e}", file=sys.stderr, flush=True)
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)
