# The address role's filter for TrueNAS: a port as TrueNAS's interface.query returns it, reduced
# to what the role compares: DHCP on or off, the configured MTU, the IPv4 addresses as
# address/prefix. So the play can say "same" or show the difference without Jinja gymnastics.


def truenas_port(port):
    if not port:
        return {}
    aliases = [a for a in port.get("aliases") or [] if a.get("type") == "INET"]
    return {
        "dhcp": bool(port.get("ipv4_dhcp")),
        "mtu": int(port.get("mtu") or 1500),
        "addrs": ["%s/%s" % (a["address"], a["netmask"]) for a in aliases],
    }


class FilterModule:
    def filters(self):
        return {"truenas_port": truenas_port}
