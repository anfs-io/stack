#!/usr/bin/env python3
"""dnsq.py: what the pcm-dnsmasq kind asks on the site host. The standard library only (the host's
python3, which Ansible needs anyway: no package added), run by the playbook's script tasks.

  dnsq.py holders <address> <port> [--proc DIR]
      Who holds <port> on <address> (or on every address, 0.0.0.0), UDP or TCP listening, from
      /proc/net/{udp,tcp}: no root needed. A JSON list, one per socket: {proto, address, uid, user,
      mine (the uid running this), processes: the names of that uid's processes (their comm)}.

  dnsq.py query <server> <port> <name>...
      Asks <server>:<port> for each name's A records over UDP (2 s, one retry). A JSON object:
      {<name>: {"rcode": 0 NOERROR, 3 NXDOMAIN, ... or null (no answer), "addresses": [...]}}.
"""

import json
import os
import pwd
import random
import socket
import struct
import sys


def _hex_addr(h):
    ip, port = h.split(":")
    return socket.inet_ntoa(struct.pack("<I", int(ip, 16))), int(port, 16)


def holders(address, port, proc="/proc"):
    out = []
    for proto, listening in (("udp", "07"), ("tcp", "0A")):
        try:
            with open(os.path.join(proc, "net", proto)) as f:
                rows = f.read().splitlines()[1:]
        except OSError:
            continue
        for row in rows:
            c = row.split()
            if len(c) < 8 or c[3] != listening:
                continue
            a, p = _hex_addr(c[1])
            if p != port or a not in (address, "0.0.0.0"):
                continue
            uid = int(c[7])
            try:
                user = pwd.getpwuid(uid).pw_name
            except KeyError:
                user = str(uid)
            out.append({"proto": proto, "address": a, "uid": uid, "user": user, "mine": uid == os.getuid(),
                        "processes": _comms(uid, proc)})
    return out


def _comms(uid, proc):
    names = set()
    for pid in os.listdir(proc):
        if not pid.isdigit():
            continue
        try:
            with open(os.path.join(proc, pid, "status")) as f:
                status = f.read()
        except OSError:
            continue
        line = [l for l in status.splitlines() if l.startswith("Uid:")]
        if line and int(line[0].split()[1]) == uid:
            names.add(status.splitlines()[0].split(None, 1)[-1].strip())
    return sorted(names)


def _qname(name):
    return b"".join(bytes([len(p)]) + p.encode("ascii") for p in name.rstrip(".").split(".")) + b"\0"


def _skip_name(msg, i):
    while True:
        n = msg[i]
        if n == 0:
            return i + 1
        if n & 0xC0 == 0xC0:
            return i + 2
        i += n + 1


def query(server, port, name):
    qid = random.randint(0, 0xFFFF)
    packet = struct.pack(">HHHHHH", qid, 0x0100, 1, 0, 0, 0) + _qname(name) + struct.pack(">HH", 1, 1)
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(2)
    try:
        for _ in range(2):
            try:
                s.sendto(packet, (server, port))
                while True:
                    msg, _a = s.recvfrom(4096)
                    if len(msg) >= 12 and struct.unpack(">H", msg[:2])[0] == qid:
                        return _answers(msg)
            except socket.timeout:
                continue
            except OSError:
                break
    finally:
        s.close()
    return {"rcode": None, "addresses": []}


def _answers(msg):
    _id, flags, qd, an, _ns, _ar = struct.unpack(">HHHHHH", msg[:12])
    i = 12
    for _ in range(qd):
        i = _skip_name(msg, i) + 4
    addresses = []
    for _ in range(an):
        i = _skip_name(msg, i)
        rtype, _cls, _ttl, rdlen = struct.unpack(">HHIH", msg[i:i + 10])
        i += 10
        if rtype == 1 and rdlen == 4:
            addresses.append(socket.inet_ntoa(msg[i:i + 4]))
        i += rdlen
    return {"rcode": flags & 0xF, "addresses": addresses}


def main(argv):
    if len(argv) >= 3 and argv[0] == "holders":
        proc = argv[argv.index("--proc") + 1] if "--proc" in argv else "/proc"
        print(json.dumps(holders(argv[1], int(argv[2]), proc)))
        return 0
    if len(argv) >= 3 and argv[0] == "query":
        print(json.dumps({n: query(argv[1], int(argv[2]), n) for n in argv[3:]}))
        return 0
    sys.stderr.write(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
