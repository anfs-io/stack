#!/usr/bin/env python3
"""A fake pveum for the cluster role's token tasks: what Proxmox keeps of users, roles, ACLs and
API tokens, in $FAKE_PVEUM_STATE (JSON; made when missing, with PVE 9's Administrator role: its
privileges are what the cluster knows). Each call is a line in $FAKE_PVEUM_STATE.calls (a token's
secret never is). The standard library only. As Proxmox: a token's secret is printed once, by
token add; a token removed takes its ACLs with it; a role's privileges must be ones it knows.

  pveum user list|add <userid> [--comment C]
  pveum user token list|add|remove <userid> [<tokenid>] [--privsep 0|1] [--comment C]
  pveum role list|add|modify [<roleid>] [--privs A,B]
  pveum acl list|modify <path> (--users U | --tokens T) --roles R [--propagate 0|1]
  (each with --output-format json, ignored: the output is JSON)
"""
import json
import os
import sys
import uuid

STATE = os.environ["FAKE_PVEUM_STATE"]
ADMIN = [
    "Datastore.Allocate", "Datastore.AllocateSpace", "Datastore.AllocateTemplate", "Datastore.Audit",
    "Group.Allocate", "Mapping.Audit", "Mapping.Modify", "Mapping.Use", "Permissions.Modify",
    "Pool.Allocate", "Pool.Audit", "Realm.Allocate", "Realm.AllocateUser", "SDN.Allocate", "SDN.Audit",
    "SDN.Use", "Sys.AccessNetwork", "Sys.Audit", "Sys.Console", "Sys.Incoming", "Sys.Modify",
    "Sys.PowerMgmt", "Sys.Syslog", "User.Modify", "VM.Allocate", "VM.Audit", "VM.Backup", "VM.Clone",
    "VM.Config.CDROM", "VM.Config.CPU", "VM.Config.Cloudinit", "VM.Config.Disk", "VM.Config.HWType",
    "VM.Config.Memory", "VM.Config.Network", "VM.Config.Options", "VM.Console", "VM.GuestAgent.Audit",
    "VM.GuestAgent.FileRead", "VM.GuestAgent.FileSystemMgmt", "VM.GuestAgent.FileWrite",
    "VM.GuestAgent.Unrestricted", "VM.Migrate", "VM.PowerMgmt", "VM.Replicate", "VM.Snapshot",
    "VM.Snapshot.Rollback",
]


def load():
    if not os.path.exists(STATE):
        return {"users": [{"userid": "root@pam"}], "roles": [{"roleid": "Administrator", "privs": ",".join(ADMIN), "special": 1}],
                "acls": [], "tokens": {}}
    with open(STATE) as f:
        return json.load(f)


def die(msg, rc=255):
    print(msg, file=sys.stderr)
    return rc


def main(argv):
    words, opts, i = [], {}, 0
    rest = argv[1:]
    while i < len(rest):
        if rest[i].startswith("--"):
            opts[rest[i][2:]] = rest[i + 1]
            i += 2
        else:
            words.append(rest[i])
            i += 1
    opts.pop("output-format", None)
    with open(STATE + ".calls", "a") as f:
        f.write(" ".join(words) + "\n")
    s = load()
    out = None
    if words[:2] == ["user", "list"]:
        out = s["users"]
    elif words[:2] == ["user", "add"]:
        if any(u["userid"] == words[2] for u in s["users"]):
            return die(f"create user failed: user '{words[2]}' already exists")
        s["users"].append({"userid": words[2], **opts})
    elif words[:2] == ["user", "token"]:
        verb, user = words[2], words[3]
        if not any(u["userid"] == user for u in s["users"]):
            return die(f"no such user ('{user}')")
        toks = s["tokens"].setdefault(user, [])
        if verb == "list":
            out = toks
        elif verb == "add":
            if any(t["tokenid"] == words[4] for t in toks):
                return die(f"Token already exists.")
            toks.append({"tokenid": words[4], "privsep": int(opts.get("privsep", 1)), "comment": opts.get("comment", "")})
            secret = str(uuid.uuid4())
            s.setdefault("secrets", {})[f"{user}!{words[4]}"] = secret
            out = {"full-tokenid": f"{user}!{words[4]}", "info": {"privsep": opts.get("privsep", "1")}, "value": secret}
        elif verb == "remove":
            tid = f"{user}!{words[4]}"
            if not any(t["tokenid"] == words[4] for t in toks):
                return die(f"no such token '{words[4]}' for user '{user}'")
            s["tokens"][user] = [t for t in toks if t["tokenid"] != words[4]]
            s["acls"] = [a for a in s["acls"] if not (a["type"] == "token" and a["ugid"] == tid)]
            s.get("secrets", {}).pop(tid, None)
    elif words[:2] == ["role", "list"]:
        out = s["roles"]
    elif words[:2] in (["role", "add"], ["role", "modify"]):
        privs = [p for p in opts.get("privs", "").split(",") if p]
        bad = [p for p in privs if p not in ADMIN]
        if bad:
            return die(f"invalid privilege '{bad[0]}'")
        have = next((r for r in s["roles"] if r["roleid"] == words[2]), None)
        if words[1] == "add":
            if have is not None:
                return die(f"role '{words[2]}' already exists")
            s["roles"].append({"roleid": words[2], "privs": ",".join(privs), "special": 0})
        else:
            if have is None:
                return die(f"role '{words[2]}' does not exist")
            have["privs"] = ",".join(privs)
    elif words[:2] == ["acl", "list"]:
        out = s["acls"]
    elif words[:2] == ["acl", "modify"]:
        kind, ugid = ("user", opts["users"]) if "users" in opts else ("token", opts["tokens"])
        if kind == "token":
            u, t = ugid.split("!")
            if not any(x["tokenid"] == t for x in s["tokens"].get(u, [])):
                return die(f"no such token '{t}' for user '{u}'")
        s["acls"] = [a for a in s["acls"] if not (a["path"] == words[2] and a["type"] == kind and a["ugid"] == ugid)]
        s["acls"].append({"path": words[2], "type": kind, "ugid": ugid, "roleid": opts["roles"],
                          "propagate": int(opts.get("propagate", 1))})
    else:
        return die(f"pveum {' '.join(words)}: not here", 2)
    with open(STATE, "w") as f:
        json.dump(s, f, indent=1)
    if out is not None:
        print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
