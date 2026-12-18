# The pcm-dnsmasq kind's filters: the site's names from its inventory, and dnsmasq's config for
# them. Plain Python, no Ansible import, so cim's tests run it on its own (tests/cim.bats).
#
#   dnsmasq_records(site, entries)   site: site.json (play.sh: domain, lan, ip_blocks, hosts);
#                                    entries: entries.json (play.sh, this kind alone: services,
#                                    network, lan_hosts). {records: [[fqdn, address, from]...],
#                                    notes: [...]}, in this order, the first of a name winning:
#                                      1. each host in hosts.yml with a target_ip: <name>.<domain>
#                                      2. each VM a network entry put on the LAN (its lan_hosts:
#                                         router1, router2)
#                                      3. each router (kind router or vyos) in network.yml: <entry>
#                                         at the shared address (the routing block's first)
#                                      4. each service in services.yml with an address of its own:
#                                         listen: (a pcm-* kind's default: its host's target_ip),
#                                         else address: (truenas); <entry> and each of its names:
#                                    A name given twice with another address is a note, the first kept.
#   dnsmasq_conf(records, listen, upstream, domain)
#                                    cim.conf's text: dnsmasq bound to listen alone, forwarding to
#                                    upstream, the domain local (a name not in it: NXDOMAIN)

import ipaddress
import re

LABEL = re.compile(r"^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$")


def _fqdn(name, domain):
    """<name>.<domain> for a label, the name itself when it is already in the domain; None else"""
    name = str(name or "").strip().rstrip(".").lower()
    domain = str(domain or "").strip().rstrip(".").lower()
    if LABEL.match(name):
        return "%s.%s" % (name, domain)
    if name.endswith("." + domain) and all(LABEL.match(p) for p in name.split(".")):
        return name
    return None


def _ipv4(a):
    try:
        return str(ipaddress.IPv4Address(str(a).strip()))
    except (ipaddress.AddressValueError, ValueError):
        return None


def _shared(site):
    """The routing block's first address on the LAN (a router's shared address), or None"""
    block = (site.get("ip_blocks") or {}).get("routing") or []
    cidr = (site.get("lan") or {}).get("cidr")
    if not block or not cidr:
        return None
    try:
        net = ipaddress.IPv4Network(str(cidr), strict=False)
        return str(net.network_address + int(block[0]))
    except (ValueError, TypeError):
        return None


def dnsmasq_records(site, entries):
    site = site or {}
    entries = entries or {}
    domain = str(site.get("domain") or "")
    hosts = site.get("hosts") or {}
    seen = {}
    records, notes = [], []

    def add(name, address, origin):
        fqdn = _fqdn(name, domain)
        ip = _ipv4(address)
        if fqdn is None or ip is None:
            notes.append("%s: %s -> %s is not a name and an IPv4 address dnsmasq can serve: left out" % (origin, name, address))
            return
        if fqdn in seen:
            if seen[fqdn][0] != ip:
                notes.append("%s: %s -> %s left out: %s already names %s (%s)" % (origin, fqdn, ip, fqdn, seen[fqdn][0], seen[fqdn][1]))
            return
        seen[fqdn] = (ip, origin)
        records.append([fqdn, ip, origin])

    for name in sorted(hosts):
        add(name, hosts[name], "hosts.yml")
    for h in sorted(entries.get("lan_hosts") or [], key=lambda h: h.get("name", "")):
        if h.get("address"):
            add(h.get("name"), h.get("address"), "network %s" % h.get("entry", "?"))
    shared = _shared(site)
    network = entries.get("network") or {}
    for name in sorted(network):
        e = network[name] or {}
        if e.get("kind") in ("router", "vyos") and shared:
            add(name, shared, "network %s (its shared address)" % name)
    services = entries.get("services") or {}
    for name in sorted(services):
        e = services[name] or {}
        kind = str(e.get("kind") or "")
        address = e.get("listen") or (hosts.get(e.get("host")) if kind.startswith("pcm-") else None) or e.get("address")
        if not address:
            continue
        for n in [name] + list(e.get("names") or []):
            add(n, address, "service %s" % name)
    return {"records": records, "notes": notes}


def dnsmasq_conf(records, listen, upstream, domain):
    domain = str(domain).strip().rstrip(".")
    lines = [
        "# cim (kinds/pcm-dnsmasq): the site's DNS, its names from the inventory. Written by",
        "# cim service apply; an edit here is undone by the next apply.",
        "listen-address=%s" % listen,
        "bind-interfaces",
        "no-resolv",
        "no-hosts",
        "domain-needed",
        "domain=%s" % domain,
        "local=/%s/" % domain,
    ]
    lines += ["server=%s" % u for u in upstream or []]
    lines += ["host-record=%s,%s" % (r[0], r[1]) for r in records or []]
    return "\n".join(lines) + "\n"


class FilterModule(object):
    def filters(self):
        return {"dnsmasq_records": dnsmasq_records, "dnsmasq_conf": dnsmasq_conf}
