#!/usr/bin/env python3
"""A fake pvesh for the cluster role's telemetry tasks: what Proxmox's API keeps of the metric
servers, the notification webhooks and matchers, in $FAKE_PVESH_STATE (JSON; made empty when
missing). Each call is a line in $FAKE_PVESH_STATE.calls. The standard library only.

  pvesh get|create|set|delete <path> [--<key> <value>]... [--output-format json]
"""
import json
import os
import sys

STATE = os.environ["FAKE_PVESH_STATE"]
COLLECTIONS = {
    "/cluster/metrics/server": "id",
    "/cluster/notifications/endpoints/webhook": "name",
    "/cluster/notifications/matchers": "name",
}
LISTS = ("header", "target")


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
    s = load()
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
        if have is not None:
            print(f"'{name}' already exists", file=sys.stderr)
            return 255
        items.append({key: name, **opts})
    elif verb == "set":
        if have is None:
            return 2
        have.update(opts)
    elif verb == "delete":
        s[coll] = [x for x in items if x.get(key) != name]
    with open(STATE, "w") as f:
        json.dump(s, f, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
