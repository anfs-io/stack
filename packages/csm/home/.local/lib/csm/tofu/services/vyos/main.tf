# vyos: the site's router, VyOS: one VM or a VRRP pair on the LAN's routing block
#
# The routing block of the IP plan (ip-plan §2): vyos1 .41, vyos2 .42, the shared address .40.
# The tenants' gateway: their traffic out is SNATed to .40, and the exposed block's addresses
# (.150-.199) are DNATed to tenants' ones.
#
# Each member's whole configuration is set commands in its cloud-init user-data
# (vyos_config_commands; VyOS commits and saves them at first boot). A change is a new user-data,
# so a new VM: csm rebuilds the members one at a time, and the pair keeps .40 up meanwhile.
#
# Written against VyOS 1.5 (circinus) syntax: interface names in NAT rules
# (`outbound-interface name`), `vrrp group ... address`, `system syslog remote`.

terraform {
  required_providers {
    proxmox = { source = "bpg/proxmox" }
  }
}

locals {
  s     = var.service
  lan   = var.site.lan
  bits  = split("/", local.lan.cidr)[1]
  block = var.site.ip_blocks["routing"]
  vip   = cidrhost(local.lan.cidr, local.block[0])
  names = sort(keys(local.s.members))
  pair  = length(local.names) == 2

  index = { for n in local.names : n => tonumber(regex("([0-9]+)$", n)[0]) }
  rank  = { for i, n in local.names : n => i } # 0 is the VRRP master's priority
  addr  = { for n in local.names : n => cidrhost(local.lan.cidr, local.block[0] + local.index[n]) }
  vm_id = { for n in local.names : n => local.s.vm_id_base + tonumber(split(".", local.addr[n])[3]) }

  # A fixed MAC per NIC, from the site and the name: locally administered (02:), the same on
  # every rebuild, so discovery and the DHCP-less LAN always see the same one
  macs = { for n in local.names : n => [
    for j in range(1 + length(local.s.legs)) :
    upper(format("02:%s", join(":", regexall("..", substr(sha256("${var.site.name}/${n}/${j}"), 0, 10)))))
  ] }

  # The other member's address on each interface, for unicast VRRP (a pair only)
  peer = { for n in local.names : n => [for p in local.names : p if p != n] }

  exposed = distinct([for d in local.s.nat.destination : d.address])
  snat    = local.s.nat.source != null ? local.s.nat.source : [var.site.tenant_supernet]
  syslog  = [for h in local.s.syslog : lookup(var.site.hosts, h, h)]

  keys = [for k in var.site.authorized_keys : regex("^(\\S+)\\s+(\\S+)", trimspace(k)) if trimspace(k) != ""]
  user = var.site.automation_user

  # --- The configuration, as VyOS set commands ---------------------------------------------

  common = concat(
    ["set system domain-name '${var.site.domain}'"],
    [for d in local.lan.dns : "set system name-server '${d}'"],
    ["set protocols static route 0.0.0.0/0 next-hop '${local.lan.gateway}'"],

    # Login: the site's keys alone, for the automation account (D8, D19)
    ["set service ssh port '22'", "set service ssh disable-password-authentication"],
    flatten([for i, k in local.keys : [
      "set system login user '${local.user}' authentication public-keys 'site-${i + 1}' key '${k[1]}'",
      "set system login user '${local.user}' authentication public-keys 'site-${i + 1}' type '${k[0]}'",
    ]]),

    # SNAT: the tenants out through the shared address
    flatten([for i, src in local.snat : [
      "set nat source rule ${100 + i} description 'tenants out'",
      "set nat source rule ${100 + i} outbound-interface name 'eth0'",
      "set nat source rule ${100 + i} source address '${src}'",
      "set nat source rule ${100 + i} translation address '${local.vip}'",
    ]]),

    # DNAT: an exposed address to a tenant's
    flatten([for i, d in local.s.nat.destination : concat(
      [
        "set nat destination rule ${100 + i} description 'exposed ${d.address}'",
        "set nat destination rule ${100 + i} inbound-interface name 'eth0'",
        "set nat destination rule ${100 + i} destination address '${d.address}'",
      ],
      d.port == null ? [] : [
        "set nat destination rule ${100 + i} protocol '${d.protocol}'",
        "set nat destination rule ${100 + i} destination port '${d.port}'",
      ],
      ["set nat destination rule ${100 + i} translation address '${d.to}'"],
      d.to_port == null ? [] : ["set nat destination rule ${100 + i} translation port '${d.to_port}'"],
    )]),

    flatten([for h in local.syslog : [
      "set system syslog remote '${h}' facility all level 'info'",
      "set system syslog remote '${h}' protocol 'udp'",
    ]]),
  )

  member = { for n in local.names : n => concat(
    ["set system host-name '${n}'"],

    # eth0, the LAN: its own address, and the shared .40 and the exposed ones by VRRP
    [
      "set interfaces ethernet eth0 address '${local.addr[n]}/${local.bits}'",
      "set interfaces ethernet eth0 description 'LAN'",
      "set interfaces ethernet eth0 mtu '${local.lan.mtu}'",
      "set high-availability vrrp group LAN vrid '${local.block[0]}'",
      "set high-availability vrrp group LAN interface 'eth0'",
      "set high-availability vrrp group LAN priority '${200 - 100 * local.rank[n]}'",
      "set high-availability vrrp group LAN address '${local.vip}/${local.bits}'",
    ],
    [for a in local.exposed : "set high-availability vrrp group LAN address '${a}/${local.bits}'"],
    local.pair ? [
      "set high-availability vrrp group LAN hello-source-address '${local.addr[n]}'",
      "set high-availability vrrp group LAN peer-address '${local.addr[local.peer[n][0]]}'",
    ] : [],

    # eth1 onward: the legs, each with its own address and the leg's shared one
    flatten([for j, l in local.s.legs : concat(
      [
        "set interfaces ethernet eth${j + 1} address '${cidrhost(l.cidr, l.first + local.index[n] - 1)}/${split("/", l.cidr)[1]}'",
        "set interfaces ethernet eth${j + 1} description '${l.name}'",
        "set interfaces ethernet eth${j + 1} mtu '${coalesce(l.mtu, var.site.tenant_mtu)}'",
        "set high-availability vrrp group ${l.name} vrid '${local.block[0] + j + 1}'",
        "set high-availability vrrp group ${l.name} interface 'eth${j + 1}'",
        "set high-availability vrrp group ${l.name} priority '${200 - 100 * local.rank[n]}'",
        "set high-availability vrrp group ${l.name} address '${cidrhost(l.cidr, l.vip)}/${split("/", l.cidr)[1]}'",
      ],
      local.pair ? [
        "set high-availability vrrp group ${l.name} hello-source-address '${cidrhost(l.cidr, l.first + local.index[n] - 1)}'",
        "set high-availability vrrp group ${l.name} peer-address '${cidrhost(l.cidr, l.first + local.index[local.peer[n][0]] - 1)}'",
      ] : [],
      [for r in l.routes : "set protocols static route ${r.to} next-hop '${r.via}'"],
    )]),

    # The groups fail over together: the master holds every shared address
    [for g in concat(["LAN"], [for l in local.s.legs : l.name]) : "set high-availability vrrp sync-group SITE member '${g}'"],
  ) }

  commands = { for n in local.names : n => concat(local.member[n], local.common, local.s.commands) }

  # The image each member's disk is made from
  image_nodes = local.s.image.url == null ? toset([]) : toset([for m in values(local.s.members) : m.node])
  image = { for n, m in local.s.members : n => (
    local.s.image.url == null ? local.s.image.file_id : proxmox_download_file.image[m.node].id
  ) }
}

# What the definition cannot say for itself: refused at plan, before anything is made
resource "terraform_data" "guards" {
  input = local.addr

  lifecycle {
    precondition {
      condition     = alltrue([for n in local.names : local.index[n] >= 1 && local.block[0] + local.index[n] <= local.block[1]])
      error_message = "members: an index outside the routing block (.${local.block[0]}-.${local.block[1]})."
    }
    precondition {
      condition     = !local.pair || length(distinct([for m in values(local.s.members) : m.node])) == 2
      error_message = "members: a pair runs on two nodes, or one node's loss takes both."
    }
    precondition {
      condition = alltrue([for a in local.exposed : contains(
        range(var.site.ip_blocks["exposed"][0], var.site.ip_blocks["exposed"][1] + 1),
        tonumber(split(".", a)[3])
      ) && cidrhost(local.lan.cidr, tonumber(split(".", a)[3])) == a])
      error_message = "nat.destination: an address outside the LAN's exposed block (.${var.site.ip_blocks["exposed"][0]}-.${var.site.ip_blocks["exposed"][1]})."
    }
    precondition {
      condition     = length(local.keys) > 0
      error_message = "the site has no authorized keys (ssh/authorized_keys): the router would take no login."
    }
  }
}

resource "proxmox_download_file" "image" {
  for_each = local.image_nodes

  content_type       = "import"
  datastore_id       = local.s.image.datastore
  node_name          = each.key
  url                = local.s.image.url
  file_name          = coalesce(local.s.image.file_name, basename(local.s.image.url))
  checksum           = local.s.image.checksum
  checksum_algorithm = local.s.image.checksum == null ? null : local.s.image.checksum_algorithm
  overwrite          = false
}

module "member" {
  source   = "../../modules/cloud-vm"
  for_each = local.s.members

  name        = each.key
  node        = each.value.node
  vm_id       = local.vm_id[each.key]
  description = "${local.s.description}. Managed by csm (${var.site.name}/${local.s.name}): rebuilt, never edited"
  tags        = ["router", local.s.name]
  cores       = local.s.cores
  memory      = local.s.memory
  image       = local.image[each.key]
  disk = {
    datastore = local.s.datastore
    size      = local.s.disk_size
  }
  cloud_init = {
    datastore          = local.s.datastore
    snippets_datastore = local.s.snippets_datastore
    user_data          = templatefile("${path.module}/templates/user-data.tftpl", { commands = local.commands[each.key] })
  }
  networks = concat(
    [{
      bridge      = local.s.bridge
      mac_address = local.macs[each.key][0]
      mtu         = local.lan.mtu
      ipv4        = "${local.addr[each.key]}/${local.bits}"
      gateway     = local.lan.gateway
    }],
    [for j, l in local.s.legs : {
      bridge      = l.bridge
      vlan_id     = l.vlan_id
      mac_address = local.macs[each.key][j + 1]
      mtu         = coalesce(l.mtu, var.site.tenant_mtu)
      ipv4        = "${cidrhost(l.cidr, l.first + local.index[each.key] - 1)}/${split("/", l.cidr)[1]}"
    }],
  )
  startup_order = 1 # before anything that routes through it

  depends_on = [terraform_data.guards]
}
