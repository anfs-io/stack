# The truenas kind's filter: the Proxmox storages its shares are, against what the cluster has
# (`pvesh get /storage --output-format json`). Plain Python, no Ansible import, so cim's tests run
# it on its own (tests/cim.bats).
#
#   pve_storage_plan(want, have)   want: [{id, server, export, content: [...]}]; have: pvesh's list.
#                                  {add: [want...], set: [{id, content}], differs: [what...],
#                                   lines: [[sign, what]...]}: a storage missing is added, one whose
#                                  content differs is set; one with another type, server or export
#                                  is a difference cim does not touch (pvesm cannot change those:
#                                  remove it by hand, then apply)


def _content(v):
    if isinstance(v, str):
        v = v.split(",")
    return sorted(c.strip() for c in v or [] if c and c.strip())


def pve_storage_plan(want, have):
    have = {h.get("storage"): h for h in have or []}
    out = {"add": [], "set": [], "differs": [], "lines": []}
    for w in want or []:
        sid, content = w["id"], _content(w.get("content"))
        h = have.get(sid)
        where = "%s:%s" % (w["server"], w["export"])
        if h is None:
            out["add"].append(dict(w, content=content))
            out["lines"].append(["+", "proxmox storage %s: nfs %s (%s)" % (sid, where, ", ".join(content))])
            continue
        if h.get("type") != "nfs" or h.get("server") != w["server"] or h.get("export") != w["export"]:
            d = "proxmox storage %s is %s %s:%s, not nfs %s: cim does not change it (pvesm remove %s, then apply)" % (
                sid, h.get("type"), h.get("server", "-"), h.get("export", "-"), where, sid)
            out["differs"].append(d)
            out["lines"].append(["~", d])
            continue
        if _content(h.get("content")) != content:
            out["set"].append({"id": sid, "content": content})
            out["lines"].append(["~", "proxmox storage %s: content %s -> %s" % (
                sid, ", ".join(_content(h.get("content"))) or "none", ", ".join(content))])
    return out


class FilterModule:
    def filters(self):
        return {"pve_storage_plan": pve_storage_plan}
