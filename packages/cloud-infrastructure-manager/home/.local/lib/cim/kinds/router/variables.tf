# router: the site's router, Debian 13 (stack/router): one VM or a VRRP pair on the LAN's routing block
#
# What every entry of a kind gets: the site (from its inventory, rendered by cim) and the
# entry's own definition (its key in the site's network.yml). vyos's entry shape (anfs-p6yf §4):
# a site moves with `kind: vyos` -> `kind: router` and its members renamed.

variable "site" {
  description = "The site's facts, rendered by cim from inventory/group_vars/all.yml, hosts.yml, ssh/authorized_keys and services.yml's telemetry"
  type = object({
    name   = string # the site's directory name: sg
    domain = string # sg.rws.internal
    lan = object({
      cidr    = string
      gateway = string
      dns     = list(string)
      mtu     = optional(number, 1500)
    })
    ip_blocks       = map(list(number)) # role => [first, last] last octet
    tenant_supernet = string
    tenant_mtu      = optional(number, 1450)
    automation_user = string
    authorized_keys = list(string) # the site's keys: "ssh-ed25519 AAAA... comment"
    hosts           = map(string)  # name => target_ip, for naming a host instead of an address
    # The guests' disks: all.yml's guest_datastore; "" is local-zfs (a ZFS node: replication, HA)
    datastore = optional(string, "")
    # The site's telemetry (cim_telemetry_json): an address is node_exporter and journal-upload
    # on each member, as the hosts layer gives a Debian host (anfs-ro9hp)
    telemetry = optional(object({
      address      = optional(string, "")
      vl_http_port = optional(number, 9428)
    }), {})
  })
}

variable "entry" {
  description = "The entry: its key in sites/<site>/network.yml, with its name"
  type = object({
    name        = string
    kind        = string
    description = optional(string, "The site's router: the guests' gateway, their SNAT, DNAT for the exposed block, the firewall")

    # The stack/router image (pmm image export -c router), one of:
    #   path     a qcow2 on the machine cim runs on (the site host), uploaded to each member's
    #            node through the API (content type import): the lab's export on node2
    #   url      downloaded by each member's node
    #   file_id  already on the nodes (<datastore>:import/<file>.qcow2)
    # A new image is a new file name (pmm's export names carry the build key), so new VMs.
    image = object({
      path               = optional(string)
      url                = optional(string)
      file_id            = optional(string)
      file_name          = optional(string) # what it is called on the nodes (default: its own name)
      checksum           = optional(string) # sha256
      checksum_algorithm = optional(string, "sha256")
      datastore          = optional(string, "local") # content type import
    })
    datastore          = optional(string)              # its disk and cloud-init drive (default: the site's, else local-zfs)
    snippets_datastore = optional(string, "local")     # its user-data and network-config (content type snippets)
    bridge             = optional(string, "vmbr0")     # the uplink: the compute network (the LAN)
    vm_id_base         = optional(number, 1000)        # VM ID = base + its LAN address's last octet
    cores              = optional(number, 1)
    memory             = optional(number, 1024)
    disk_size          = optional(number, 20)              # GiB: at least the image's (pmm builds 20G)

    # The members: router1, router2 (the index is in the name: .41, .42; the block's .40 is the
    # shared address), each on its own node. One is a router alone (the lab); two are a VRRP pair
    # (keepalived, unicast between them).
    members = map(object({
      node = string
    }))

    nat = optional(object({
      # SNAT to the shared address, out the uplink: what is translated (default: the site's
      # tenant supernet). Each is also allowed out by the filter.
      source = optional(list(string))
      # DNAT: an address of the exposed block to a guest's address
      destination = optional(list(object({
        address  = string # on the LAN, in the exposed block
        to       = string # the guest's address
        protocol = optional(string, "tcp")
        port     = optional(number)
        to_port  = optional(number)
      })), [])
    }), {})

    # The guests' side: one leg per network behind the router (a VXLAN vnet, a bridge), leg1
    # onward. Today written here; `cim network leg` (anfs-vkl9) will add to this same list.
    legs = optional(list(object({
      name    = string # its VRRP instance and description
      bridge  = string # an SDN vnet, or a bridge
      vlan_id = optional(number)
      mtu     = optional(number) # default the site's tenant_mtu
      cidr    = string
      vip     = number # host number of the shared address in cidr: the guests' gateway
      first   = number # host number of member 1; member N is first + N - 1
      routes = optional(list(object({
        to  = string
        via = string
      })), [])
    })), [])

    # The filter (nftables, inet filter): input and forward policy drop, as the image's. In:
    # established, loopback, ICMP, ssh from the LAN, VRRP from the peer, node_exporter from the
    # telemetry host, DNS from the legs (dnsmasq), WireGuard's port. Forward: established, DNAT'd
    # flows, nat.source out the uplink. Guest to guest across legs is dropped. Extra rules, as
    # nft statements, appended to each chain.
    firewall = optional(object({
      input   = optional(list(string), [])
      forward = optional(list(string), [])
    }), {})

    # dnsmasq as the legs' DNS forwarder (to the site's lan.dns), no DHCP. Off by default.
    dnsmasq = optional(bool, false)

    # WireGuard (wg0): off unless given. The private key is made on the member at first boot
    # (a rebuild is a new key); keys from vsm and the sites' peers are anfs-llj7.
    wireguard = optional(object({
      address     = string # wg0's address, CIDR
      listen_port = optional(number, 51820)
      peers = optional(list(object({
        public_key  = string
        allowed_ips = list(string)
        endpoint    = optional(string)
      })), [])
    }))

    # No syslog: (vyos's): its journal goes to the site's telemetry (journal-upload), when the
    # site declares one

    # Any other cloud-init write_files entries ({path, content, permissions}), and nft
    # statements appended to the nftables.conf after the kind's tables
    files = optional(list(object({
      path        = string
      content     = string
      permissions = optional(string, "0644")
    })), [])
    nft = optional(list(string), [])
  })

  validation {
    condition     = length([for x in [var.entry.image.path, var.entry.image.url, var.entry.image.file_id] : x if x != null]) == 1
    error_message = "image: give one of path (a qcow2 on the site host), url (downloaded by the nodes) or file_id (on the nodes already)."
  }

  validation {
    condition     = alltrue([for n in keys(var.entry.members) : can(regex("[0-9]+$", n))])
    error_message = "members: each name ends in its index (router1, router2): that is its address in the routing block."
  }

  validation {
    condition     = length(var.entry.members) >= 1 && length(var.entry.members) <= 2
    error_message = "members: one router, or a pair."
  }
}
