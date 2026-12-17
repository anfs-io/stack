"""A fake TrueNAS installer API for the truenas kind's tests: ws://127.0.0.1:<port>/ws, JSON-RPC 2.0
as truenas-installer's server speaks it (positional params; installation_progress notifications;
adoption). The standard library only.

  fake-installer.py <dir>     writes <dir>/port, then serves until killed. Each call is a line in
                              <dir>/calls; install's params are <dir>/install.json.
  FAKE_REFUSE=<n>             the first n connections are closed at once (a guest still booting)
  FAKE_EFI=1                  system_info says EFI
  FAKE_DISKS=<json>           list_disks's answer
  FAKE_INSTALL_ERROR=1        install fails, its message echoing the password (as a schema error does)
"""
import base64
import hashlib
import json
import os
import socket
import struct
import sys

d = sys.argv[1]
refuse = int(os.environ.get("FAKE_REFUSE", "0"))
adopted = {"key": None}


def note(line):
    with open(os.path.join(d, "calls"), "a") as f:
        f.write(line + "\n")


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
    key = [l.split(b":", 1)[1].strip() for l in head.split(b"\r\n") if l.lower().startswith(b"sec-websocket-key:")][0]
    accept = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
    c.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
              b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")
    authed = False
    while True:
        b0, b1 = recv_exact(c, 2, buf)
        n = b1 & 0x7F
        if n == 126:
            n = struct.unpack("!H", recv_exact(c, 2, buf))[0]
        elif n == 127:
            n = struct.unpack("!Q", recv_exact(c, 8, buf))[0]
        assert b1 & 0x80, "a client frame is masked"
        mask = recv_exact(c, 4, buf)
        data = bytes(b ^ mask[i % 4] for i, b in enumerate(recv_exact(c, n, buf)))
        if b0 & 0x0F == 0x8:
            return
        req = json.loads(data)
        m, params, rid = req["method"], req.get("params", []), req["id"]
        note(m)
        if adopted["key"] and not authed and m not in ("is_adopted", "authenticate", "adopt"):
            send(c, {"jsonrpc": "2.0", "id": rid, "error": {"code": -32602, "message": "You must authenticate"}})
            continue
        result, error = None, None
        if m == "is_adopted":
            result = adopted["key"] is not None
        elif m == "adopt":
            adopted["key"] = "k3y"
            authed = True
            result = "k3y"
        elif m == "authenticate":
            authed = params == ["k3y"]
            result = authed
        elif m == "system_info":
            result = {"installation_running": False, "installation_completed": False,
                      "installation_error": None, "version": "27.0.1", "efi": os.environ.get("FAKE_EFI") == "1"}
        elif m == "list_disks":
            result = json.loads(os.environ.get("FAKE_DISKS", '[{"name": "vda", "size": 34359738368, "removable": false}]'))
        elif m == "list_network_interfaces":
            result = [{"name": "enp0s2"}]
        elif m == "install":
            with open(os.path.join(d, "install.json"), "w") as f:
                json.dump(params, f)
            for p, msg in ((0, "Formatting disk vda"), (0.5, "Installing"), (0.5, "Installing"), (1, "Done")):
                send(c, {"jsonrpc": "2.0", "method": "installation_progress", "params": [{"progress": p, "message": msg}]})
            if os.environ.get("FAKE_INSTALL_ERROR") == "1":
                error = {"code": 22, "message": f"{params[0]['authentication']} is not valid"}
        elif m == "reboot":
            c.close()
            return
        else:
            error = {"code": -32601, "message": f"no method {m}"}
        reply = {"jsonrpc": "2.0", "id": rid}
        if error:
            reply["error"] = error
        else:
            reply["result"] = result
        send(c, reply)


s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen(4)
with open(os.path.join(d, "port.tmp"), "w") as f:
    f.write(str(s.getsockname()[1]))
os.replace(os.path.join(d, "port.tmp"), os.path.join(d, "port"))
while True:
    c, _ = s.accept()
    if refuse > 0:
        refuse -= 1
        c.close()
        continue
    try:
        serve(c)
    except (ConnectionError, OSError):
        pass
    finally:
        c.close()
