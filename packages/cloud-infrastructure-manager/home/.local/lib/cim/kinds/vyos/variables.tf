# vyos: the site's router, VyOS: one VM or a VRRP pair on the LAN's routing block
#
# What every entry of a kind gets: the site (from its inventory, rendered by cim) and the
# entry's own definition (its key in the site's network.yml).

variable "site" {
  description = "The site's facts, rendered by cim from inventory/group_vars/all.yml, hosts.yml and ssh/authorized_keys"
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
  })
}

variable "entry" {
  description = "The entry: its key in sites/<site>/network.yml, with its name"
  type = object({
    name        = string
    kind        = string
    description = optional(string, "The site's router: the tenants' gateway, their SNAT, DNAT for the exposed block")

    # A VyOS image with cloud-init (NoCloud), built with vyos-vm-images: on the nodes already
    # (file_id), or downloaded to each member's node (url)
    image = object({
      file_id            = optional(string) # <datastore>:import/<file>.qcow2
      url                = optional(string)
      file_name          = optional(string)
      checksum           = optional(string)
      checksum_algorithm = optional(string, "sha256")
      datastore          = optional(string, "local") # content type import
    })
    datastore          = optional(string, "local-lvm") # its disk and cloud-init drive
    snippets_datastore = optional(string, "local")     # its user-data (content type snippets)
    bridge             = optional(string, "vmbr0")     # the LAN
    vm_id_base         = optional(number, 1000)        # VM ID = base + its LAN address's last octet
    cores              = optional(number, 2)
    memory             = optional(number, 2048)
    disk_size          = optional(number, 10)

    # The members: vyos1, vyos2 (the index is in the name: .41, .42; the block's .40 is the VIP),
    # each on its own node
    members = map(object({
      node = string
    }))

    nat = optional(object({
      # SNAT to the VIP: what is translated (default: the site's tenant supernet)
      source = optional(list(string))
      # DNAT: an address of the exposed block to a tenant's address
      destination = optional(list(object({
        address  = string # on the LAN, in the exposed block
        to       = string # the tenant's address
        protocol = optional(string, "tcp")
        port     = optional(number)
        to_port  = optional(number)
      })), [])
    }), {})

    # The legs beyond the LAN, eth1 onward: the transit to the SDN, or a tenant network each.
    # What they are depends on the SDN zone type (cim.md O5); the router takes any.
    legs = optional(list(object({
      name    = string # VRRP group and description
      bridge  = string # an SDN vnet, or a bridge
      vlan_id = optional(number)
      mtu     = optional(number) # default the site's tenant_mtu
      cidr    = string
      vip     = number # host number of the shared address in cidr
      first   = number # host number of member 1; member N is first + N - 1
      routes = optional(list(object({
        to  = string
        via = string
      })), [])
    })), [])

    # Where it sends its logs: host names (hosts.yml) or addresses
    syslog = optional(list(string), [])

    # Any other set commands, appended as written
    commands = optional(list(string), [])
  })

  validation {
    condition     = var.entry.image.file_id != null || var.entry.image.url != null
    error_message = "image: give file_id (an image on the nodes) or url (downloaded to them)."
  }

  validation {
    condition     = alltrue([for n in keys(var.entry.members) : can(regex("[0-9]+$", n))])
    error_message = "members: each name ends in its index (vyos1, vyos2): that is its address in the routing block."
  }

  validation {
    condition     = length(var.entry.members) >= 1 && length(var.entry.members) <= 2
    error_message = "members: one router, or a pair."
  }
}
