#!/usr/bin/env python3
"""A fake pvesh for the cluster role's telemetry tasks: what Proxmox's API keeps of the metric
servers, the notification webhooks and matchers, in $FAKE_PVESH_STATE (JSON; made empty when
missing). Each call is a line in $FAKE_PVESH_STATE.calls. The standard library only. As Proxmox:
webhook endpoints and matchers share one namespace (a name in one cannot be made in the other),
and an OpenTelemetry metric server's create and set test the connection, a disabled one's too
(pve-manager PVE/Status/OpenTelemetry.pm), here a TCP connect to its server and port.

  pvesh get|create|set|delete <path> [--<key> <value>]... [--output-format json]

A storage's definition (the cluster role's storage.yml): /storage/<id>, get and set, in the
state's "storage" (local made as a node has it, content iso,vztmpl,backup, when missing).

And a node's DNS (the resolvers role): /nodes/<node>/dns, get and set, as Proxmox does it from
and to resolv.conf, here $FAKE_PVESH_RESOLV (search, nameserver lines; set rewrites it whole).
"""
import json
import os
import socket
import sys

STATE = os.environ["FAKE_PVESH_STATE"]
COLLECTIONS = {
    "/cluster/metrics/server": "id",
    "/cluster/notifications/endpoints/webhook": "name",
    "/cluster/notifications/matchers": "name",
}
LISTS = ("header", "target")
NAMESPACE = ("/cluster/notifications/endpoints/webhook", "/cluster/notifications/matchers")


def connects(cfg):
    try:
        socket.create_connection((cfg.get("server", ""), int(cfg.get("port", 0))), timeout=2).close()
        return True
    except (OSError, ValueError):
        return False


def load():
    if not os.path.exists(STATE):
        return {k: [] for k in COLLECTIONS}
    with open(STATE) as f:
        return json.load(f)


def main(argv):
    verb, path, rest = argv[1], argv[2], argv[3:]
    with open(STATE + ".calls", "a") as f:
        f.write(" ".join(argv[1:4]) + "\n")
    opts = {}
    i = 0
    while i < len(rest):
        k = rest[i][2:]
        v = rest[i + 1]
        i += 2
        if k == "output-format":
            continue
        if k in LISTS:
            opts.setdefault(k, []).append(v)
        else:
            opts[k] = v
    if path.startswith("/nodes/") and path.endswith("/dns"):
        return node_dns(verb, opts)
    s = load()
    if path.startswith("/storage/"):
        return storage(s, verb, path[len("/storage/"):], opts)
    coll = next((c for c in COLLECTIONS if path == c or path.startswith(c + "/")), None)
    if coll is None:
        print(f"no such path {path}", file=sys.stderr)
        return 2
    key = COLLECTIONS[coll]
    name = path[len(coll) + 1:] if path != coll else opts.pop(key, opts.pop("name", None))
    items = s[coll]
    have = next((x for x in items if x.get(key) == name), None)
    if verb == "get":
        if path == coll:
            print(json.dumps(items))
            return 0
        if have is None:
            print(f"'{name}' does not exist", file=sys.stderr)
            return 2
        print(json.dumps(have))
        return 0
    if verb == "create":
        if have is not None or (coll in NAMESPACE and any(x.get("name") == name for c in NAMESPACE for x in s[c])):
            print(f"400 Cannot create '{name}', an entity with the same name already exists", file=sys.stderr)
            return 255
        new = {key: name, **opts}
        if coll == "/cluster/metrics/server" and new.get("type") == "opentelemetry" and not connects(new):
            print(f"Connection test failed: 500 Can't connect to {new.get('server')}:{new.get('port')}", file=sys.stderr)
            return 111
        items.append(new)
    elif verb == "set":
        if have is None:
            return 2
        new = {**have, **opts}
        if coll == "/cluster/metrics/server" and new.get("type") == "opentelemetry" and not connects(new):
            print(f"Connection test failed: 500 Can't connect to {new.get('server')}:{new.get('port')}", file=sys.stderr)
            return 111
        have.update(opts)
    elif verb == "delete":
        s[coll] = [x for x in items if x.get(key) != name]
    with open(STATE, "w") as f:
        json.dump(s, f, indent=1)
    return 0


def storage(s, verb, sid, opts):
    stores = s.setdefault("storage", {})
    stores.setdefault("local", {"storage": "local", "type": "dir", "path": "/var/lib/vz", "content": "iso,vztmpl,backup"})
    have = stores.get(sid)
    if have is None:
        print(f"storage '{sid}' does not exist", file=sys.stderr)
        return 2
    if verb == "get":
        print(json.dumps(have))
        return 0
    if verb != "set":
        return 2
    have.update(opts)
    with open(STATE, "w") as f:
        json.dump(s, f, indent=1)
    return 0


def node_dns(verb, opts):
    resolv = os.environ["FAKE_PVESH_RESOLV"]
    if verb == "get":
        have = {}
        n = 0
        with open(resolv) as f:
            for line in f:
                w = line.split()
                if len(w) >= 2 and w[0] == "search":
                    have["search"] = w[1]
                elif len(w) >= 2 and w[0] == "nameserver" and n < 3:
                    n += 1
                    have[f"dns{n}"] = w[1]
        print(json.dumps(have))
        return 0
    if verb != "set" or "search" not in opts:
        print(f"{verb} /nodes/<node>/dns: not here (search is required)", file=sys.stderr)
        return 2
    with open(resolv, "w") as f:
        f.write(f"search {opts['search']}\n")
        for k in ("dns1", "dns2", "dns3"):
            if k in opts:
                f.write(f"nameserver {opts[k]}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
