#!/usr/bin/env python3
"""A stand-in for pcm's dnsmasq, for the pcm-dnsmasq kind's play (tests/cim.bats): a UDP DNS
server on 127.0.0.1 that answers as cim.conf says, reading it at each query.

  fake-dnsmasq.py <dir> <cim.conf>

Writes its port to <dir>/port and each name asked to <dir>/calls. A name a host-record= gives:
its address. Another in local=/<domain>/: NXDOMAIN. Any other: 192.0.2.53 when cim.conf has a
server= (forwarded), else REFUSED. <dir>/down present: no answer at all."""

import os
import socket
import struct
import sys

d, conf = sys.argv[1], sys.argv[2]
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", 0))
with open(os.path.join(d, "port.tmp"), "w") as f:
    f.write(str(s.getsockname()[1]))
os.rename(os.path.join(d, "port.tmp"), os.path.join(d, "port"))


def config():
    records, local, servers = {}, None, False
    try:
        with open(conf) as f:
            for line in f:
                line = line.strip()
                if line.startswith("host-record="):
                    name, addr = line.split("=", 1)[1].split(",")[:2]
                    records[name.lower()] = addr
                elif line.startswith("local=/"):
                    local = line.split("/")[1].lower()
                elif line.startswith("server="):
                    servers = True
    except OSError:
        pass
    return records, local, servers


while True:
    msg, peer = s.recvfrom(4096)
    if os.path.exists(os.path.join(d, "down")):
        continue
    qid, flags = struct.unpack(">HH", msg[:4])
    i, labels = 12, []
    while msg[i]:
        labels.append(msg[i + 1:i + 1 + msg[i]].decode())
        i += msg[i] + 1
    question = msg[12:i + 5]
    name = ".".join(labels).lower()
    with open(os.path.join(d, "calls"), "a") as f:
        f.write(name + "\n")
    records, local, servers = config()
    addr, rcode = None, 0
    if name in records:
        addr = records[name]
    elif local and (name == local or name.endswith("." + local)):
        rcode = 3
    elif servers:
        addr = "192.0.2.53"
    else:
        rcode = 5
    answer = b""
    if addr:
        answer = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(addr)
    head = struct.pack(">HHHHHH", qid, 0x8180 | rcode, 1, 1 if addr else 0, 0, 0)
    s.sendto(head + question + answer, peer)
