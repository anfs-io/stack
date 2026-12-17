# The cluster role's filters: what Proxmox's tools say, read into data, and the cluster that runs
# compared with the one cluster.yml declares. Plain Python, no Ansible import, so cim's tests run
# it on its own (tests/cim.bats). Every reader takes text as the tool printed it.
#
#   corosync_conf(text)          /etc/pve/corosync.conf: {name, version, nodes: [{name, nodeid,
#                                addrs: [link0's, link1's, ...]}]}; {} for no text
#   pvecm_status(text)           `pvecm status`: {name, quorate, nodes (how many are in), expected}
#   corosync_links(text)         `corosync-cfgtool -s`: {nodeid, links: {"0": {addr, nodes:
#                                {"2": "connected", ...}}}} (the local node's own entry left out)
#   cluster_compare(observed, declared)
#                                observed: {member: corosync_conf(...) or {}}; declared: {name,
#                                members: [...], links: [...], addrs: {member: [addr per link]}}.
#                                {state, name, create, join, via, differences}: state none (no member
#                                in a cluster: create on the first, join the rest), join (the
#                                declared cluster runs, members to join it), matches, differs (what
#                                runs is not what is declared, and cim never re-creates, renames or
#                                takes a member out of a cluster by itself: differences say what);
#                                via, the member the others join through (the first in it)
#   cluster_verify(member, declared, status, links, conf)
#                                what is wrong as <member> sees it, a line each: quorum, the name,
#                                the members, each declared link up to every other member
import re


def corosync_conf(text):
    if not text or not text.strip():
        return {}
    out = {"name": "", "version": 0, "nodes": []}
    stack = []
    node = None
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        m = re.match(r"^([A-Za-z0-9_]+)\s*\{$", line)
        if m:
            stack.append(m.group(1))
            if stack == ["nodelist", "node"]:
                node = {"name": "", "nodeid": 0, "addrs": {}}
            continue
        if line == "}":
            if stack == ["nodelist", "node"] and node is not None:
                n = max(node["addrs"]) + 1 if node["addrs"] else 0
                node["addrs"] = [node["addrs"].get(i, "") for i in range(n)]
                out["nodes"].append(node)
                node = None
            if stack:
                stack.pop()
            continue
        m = re.match(r"^([A-Za-z0-9_]+)\s*:\s*(.*)$", line)
        if not m:
            continue
        key, value = m.group(1), m.group(2).strip()
        if stack == ["totem"] and key == "cluster_name":
            out["name"] = value
        elif stack == ["totem"] and key == "config_version":
            out["version"] = int(value) if value.isdigit() else 0
        elif stack == ["nodelist", "node"] and node is not None:
            if key == "name":
                node["name"] = value
            elif key == "nodeid":
                node["nodeid"] = int(value) if value.isdigit() else 0
            else:
                r = re.match(r"^ring(\d+)_addr$", key)
                if r:
                    node["addrs"][int(r.group(1))] = value
    out["nodes"].sort(key=lambda n: n["nodeid"])
    return out


def pvecm_status(text):
    out = {"name": "", "quorate": False, "nodes": 0, "expected": 0}
    for line in (text or "").splitlines():
        m = re.match(r"^\s*([A-Za-z ]+?):\s+(.*?)\s*$", line)
        if not m:
            continue
        key, value = m.group(1).strip(), m.group(2)
        if key == "Name":
            out["name"] = value
        elif key == "Quorate":
            out["quorate"] = value.lower().startswith("yes")
        elif key == "Nodes" and value.isdigit():
            out["nodes"] = int(value)
        elif key == "Expected votes" and value.isdigit():
            out["expected"] = int(value)
    return out


def corosync_links(text):
    out = {"nodeid": 0, "links": {}}
    link = None
    for line in (text or "").splitlines():
        s = line.strip()
        m = re.match(r"^Local node ID (\d+)", s)
        if m:
            out["nodeid"] = int(m.group(1))
            continue
        m = re.match(r"^LINK ID (\d+)", s)
        if m:
            link = {"addr": "", "nodes": {}}
            out["links"][m.group(1)] = link
            continue
        if link is None:
            continue
        m = re.match(r"^addr\s*=\s*(\S+)", s)
        if m:
            link["addr"] = m.group(1)
            continue
        m = re.match(r"^nodeid:?\s+(\d+):\s*(.*)$", s)
        if m:
            status = m.group(2).strip()
            if status != "localhost":
                link["nodes"][m.group(1)] = status
    return out


def cluster_compare(observed, declared):
    name = declared.get("name") or ""
    members = list(declared.get("members") or [])
    links = list(declared.get("links") or [])
    addrs = declared.get("addrs") or {}
    out = {"state": "matches", "name": name, "create": False, "join": [], "via": members[0] if members else "",
           "differences": []}
    diff = out["differences"]
    confs = {m: (observed or {}).get(m) or {} for m in members}
    clustered = {m: c for m, c in confs.items() if c.get("nodes")}
    if not clustered:
        out.update(state="none", create=True, join=members[1:])
        return out
    names = sorted(set(c.get("name", "") for c in clustered.values()))
    if len(names) > 1:
        diff.append("the members are in different clusters: " + ", ".join(
            "%s in %s" % (m, clustered[m].get("name") or "?") for m in members if m in clustered))
        out["state"] = "differs"
        return out
    running = names[0]
    if running != name:
        diff.append("the cluster that runs is named %s, cluster.yml says %s (cim never re-creates or renames a cluster)"
                    % (running or "?", name or "nothing"))
    # the members' view of it: the newest configuration among them
    conf = max(clustered.values(), key=lambda c: c.get("version", 0))
    by_name = {n["name"]: n for n in conf.get("nodes", [])}
    for n in conf.get("nodes", []):
        if n["name"] not in members:
            diff.append("%s is in the cluster, and not in cluster.yml's members (cim never takes one out by itself)" % n["name"])
    # a member that joins does so through one in it already
    out["via"] = next((m for m in members if m in by_name), out["via"])
    for m in members:
        if m not in by_name:
            if m in clustered:
                diff.append("%s is in a cluster that does not list it" % m)
            else:
                out["join"].append(m)
            continue
        have = by_name[m].get("addrs") or []
        want = addrs.get(m) or []
        for i in range(max(len(have), len(want))):
            h = have[i] if i < len(have) else ""
            w = want[i] if i < len(want) else ""
            if h == w:
                continue
            what = "link%d (%s)" % (i, links[i]) if i < len(links) else "link%d" % i
            if not w:
                diff.append("%s has %s at %s, which cluster.yml's links do not declare" % (m, what, h))
            elif not h:
                diff.append("%s has no %s: cluster.yml says %s" % (m, what, w))
            else:
                diff.append("%s's %s is %s, cluster.yml says %s" % (m, what, h, w))
    if diff:
        out["state"] = "differs"
    elif out["join"]:
        out["state"] = "join"
    return out


def cluster_verify(member, declared, status_text, links_text, conf):
    """What is wrong with the cluster as <member> sees it, one line each ([] when nothing):
    quorate, its name, every declared member in it and no other, each declared link up to
    every other member, at the member's declared address on it."""
    name = declared.get("name") or ""
    members = list(declared.get("members") or [])
    links = list(declared.get("links") or [])
    want = (declared.get("addrs") or {}).get(member) or []
    st = pvecm_status(status_text)
    lk = corosync_links(links_text)
    conf = conf or {}
    out = []
    if not status_text or not st["name"]:
        return ["%s is in no cluster (pvecm status)" % member]
    if st["name"] != name:
        out.append("%s is in the cluster %s, cluster.yml says %s" % (member, st["name"], name or "nothing"))
    if not st["quorate"]:
        out.append("%s: the cluster is not quorate" % member)
    if st["nodes"] != len(members):
        out.append("%s sees %d member(s) in it, cluster.yml declares %d" % (member, st["nodes"], len(members)))
    names = sorted(n["name"] for n in conf.get("nodes", []))
    if conf and names != sorted(members):
        out.append("%s: its members are %s, cluster.yml says %s" % (member, ", ".join(names) or "none", ", ".join(sorted(members))))
    others = len(members) - 1
    for i, net in enumerate(links):
        link = lk["links"].get(str(i))
        if link is None:
            out.append("%s: link%d (%s) is not up (corosync-cfgtool -s)" % (member, i, net))
            continue
        if i < len(want) and want[i] and link["addr"] != want[i]:
            out.append("%s: link%d (%s) is at %s, cluster.yml says %s" % (member, i, net, link["addr"], want[i]))
        down = sorted((k, v) for k, v in link["nodes"].items() if v != "connected")
        for k, v in down:
            out.append("%s: link%d (%s) to nodeid %s is %s" % (member, i, net, k, v))
        if len(link["nodes"]) < others:
            out.append("%s: link%d (%s) reaches %d of the %d other member(s)" % (member, i, net, len(link["nodes"]), others))
    return out


class FilterModule:
    def filters(self):
        return {
            "corosync_conf": corosync_conf,
            "pvecm_status": pvecm_status,
            "corosync_links": corosync_links,
            "cluster_compare": cluster_compare,
            "cluster_verify": cluster_verify,
        }
