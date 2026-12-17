# router: the site's router on Debian 13 (stack/router, anfs-p6yf): one VM or a VRRP pair on the
# LAN's routing block
#
# The routing block of the IP plan: router1 .41, router2 .42, the shared address .40 (a router
# alone holds it as a second address; a pair holds it by VRRP). The guests' gateway: their
# traffic out is SNATed to .40, the exposed block's addresses are DNATed to guests'.
#
# The image is static (packages, sysctl, a default ruleset; pmm builds it). Each member's site
# config is rendered here into cloud-init: the network-config names the NICs by their fixed MACs
# (lan, leg1...) and gives their addresses and routes; the user-data writes nftables.conf, the
# pair's keepalived.conf, the members' staggered upgrade timer and what the entry turns on
# (dnsmasq, wg0, the telemetry agents), and loads them. A change is a new user-data (the
# network-config's hash and the image are in it), so a new VM: cim rebuilds the members one at a
# time, the pair keeping .40 up meanwhile. Nothing is edited in place.
#
# Left for later, with their seams: FRR is off (the legs' routes are static, in the
# network-config; EVPN's BGP peer turns it on), the legs are the entry's list (`cim network leg`,
# anfs-vkl9, adds to it), WireGuard's keys and peers (anfs-llj7).

terraform {
  required_providers {
    proxmox = { source = "bpg/proxmox" }
  }
}

locals {
  s     = var.entry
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
  peer  = { for n in local.names : n => [for p in local.names : p if p != n] }

  # A fixed MAC per NIC, from the site and the name: locally administered (02:), the same on
  # every rebuild, so discovery always sees the same one and the network-config can match it
  macs = { for n in local.names : n => [
    for j in range(1 + length(local.s.legs)) :
    upper(format("02:%s", join(":", regexall("..", substr(sha256("${var.site.name}/${n}/${j}"), 0, 10)))))
  ] }

  # Each leg's address on each member, and its prefix length
  leg_bits = [for l in local.s.legs : split("/", l.cidr)[1]]
  leg_addr = { for n in local.names : n => [for l in local.s.legs : cidrhost(l.cidr, l.first + local.index[n] - 1)] }
  leg_ifs  = [for j, l in local.s.legs : "leg${j + 1}"]

  exposed   = distinct([for d in local.s.nat.destination : d.address])
  snat      = local.s.nat.source != null ? local.s.nat.source : compact([var.site.tenant_supernet])
  datastore = coalesce(local.s.datastore, var.site.datastore, "local-zfs")
  telemetry = var.site.telemetry.address

  keys = [for k in var.site.authorized_keys : trimspace(k) if trimspace(k) != ""]
  user = var.site.automation_user

  # What the image is, for the user-data: a new image is a new VM
  image_ref = coalesce(local.s.image.file_name, local.s.image.path != null ? basename(local.s.image.path) : null,
  local.s.image.url, local.s.image.file_id)

  # --- The network: cloud-init's network-config (v2), the NICs named by MAC ------------------

  network = { for n in local.names : n => yamlencode({
    version = 2
    ethernets = merge(
      {
        lan = merge(
          {
            match      = { macaddress = lower(local.macs[n][0]) }
            "set-name" = "lan"
            mtu        = local.lan.mtu
            # a router alone holds the shared and exposed addresses itself; a pair's are VRRP's
            addresses = concat(["${local.addr[n]}/${local.bits}"],
            local.pair ? [] : [for a in concat([local.vip], local.exposed) : "${a}/${local.bits}"])
            routes      = [{ to = "default", via = local.lan.gateway }]
            nameservers = { addresses = local.lan.dns, search = compact([var.site.domain]) }
          },
        )
      },
      { for j, l in local.s.legs : local.leg_ifs[j] => {
        match      = { macaddress = lower(local.macs[n][j + 1]) }
        "set-name" = local.leg_ifs[j]
        mtu        = coalesce(l.mtu, var.site.tenant_mtu)
        addresses = concat(["${local.leg_addr[n][j]}/${local.leg_bits[j]}"],
        local.pair ? [] : ["${cidrhost(l.cidr, l.vip)}/${local.leg_bits[j]}"])
        routes = [for r in l.routes : { to = r.to, via = r.via }]
      } },
    )
  }) }

  # --- The files: what the user-data writes ------------------------------------------------

  nftables = { for n in local.names : n => templatefile("${path.module}/templates/nftables.conf.tftpl", {
    site      = var.site.name
    entry     = local.s.name
    member    = n
    snat      = local.snat
    vip       = local.vip
    dnat      = local.s.nat.destination
    peers     = local.pair ? concat([local.addr[local.peer[n][0]]], [for j, l in local.s.legs : local.leg_addr[local.peer[n][0]][j]]) : []
    telemetry = local.telemetry
    dnsmasq   = local.s.dnsmasq
    legs      = local.leg_ifs
    wg_port   = local.s.wireguard == null ? null : local.s.wireguard.listen_port
    input     = local.s.firewall.input
    forward   = local.s.firewall.forward
    extra     = local.s.nft
  }) }

  keepalived = { for n in local.names : n => templatefile("${path.module}/templates/keepalived.conf.tftpl", {
    site     = var.site.name
    entry    = local.s.name
    member   = n
    priority = 200 - 100 * local.rank[n]
    instances = concat(
      [{
        name      = "LAN"
        interface = "lan"
        vrid      = local.block[0]
        src       = local.addr[n]
        peer      = local.addr[local.peer[n][0]]
        addresses = [for a in concat([local.vip], local.exposed) : "${a}/${local.bits}"]
      }],
      [for j, l in local.s.legs : {
        name      = l.name
        interface = local.leg_ifs[j]
        vrid      = local.block[0] + j + 1
        src       = local.leg_addr[n][j]
        peer      = local.leg_addr[local.peer[n][0]][j]
        addresses = ["${cidrhost(l.cidr, l.vip)}/${local.leg_bits[j]}"]
      }],
    )
  }) if local.pair }

  files = { for n in local.names : n => merge(
    {
      "/etc/nftables.conf" = local.nftables[n]
      # NAT'd traffic must not be redirected past the router (a LAN host routed through it)
      "/etc/sysctl.d/91-cim.conf" = "# cim: a NAT router sends no redirects\nnet.ipv4.conf.all.send_redirects = 0\nnet.ipv4.conf.default.send_redirects = 0\n"
      # The members' security upgrades never at the same time (unattended-upgrades restarts
      # what it upgrades: keepalived on both at once would drop the shared address)
      "/etc/systemd/system/apt-daily-upgrade.timer.d/cim.conf" = format("# cim: %s upgrades at %02d:00, its peer two hours apart\n[Timer]\nOnCalendar=\nOnCalendar=*-*-* %02d:00\nRandomizedDelaySec=30m\n", n, 3 + 2 * local.rank[n], 3 + 2 * local.rank[n])
    },
    local.pair ? { "/etc/keepalived/keepalived.conf" = local.keepalived[n] } : {},
    local.s.dnsmasq ? {
      "/etc/dnsmasq.d/cim.conf" = join("\n", concat(
        ["# cim: DNS for the legs, forwarded to the site's resolvers; no DHCP", "bind-dynamic", "no-resolv", "except-interface=lan"],
        [for i in local.leg_ifs : "interface=${i}"],
        [for d in local.lan.dns : "server=${d}"],
        [""],
      ))
    } : {},
    local.s.wireguard == null ? {} : {
      "/etc/wireguard/wg0.conf" = join("\n", concat(
        ["# cim: wg0, its private key made on this member at first boot (wg0.key)", "[Interface]",
          "Address = ${local.s.wireguard.address}", "ListenPort = ${local.s.wireguard.listen_port}",
        "PostUp = wg set %i private-key /etc/wireguard/wg0.key"],
        flatten([for p in local.s.wireguard.peers : concat(["", "[Peer]", "PublicKey = ${p.public_key}",
          "AllowedIPs = ${join(", ", p.allowed_ips)}"],
        p.endpoint == null ? [] : ["Endpoint = ${p.endpoint}"])]),
        [""],
      ))
    },
    { for f in local.s.files : f.path => f.content },
  ) }

  # The telemetry agents' files: written after the packages are installed (defer)
  agent_files = { for n in local.names : n => local.telemetry == "" ? {} : {
    "/etc/default/prometheus-node-exporter"       = "# cim: node_exporter on the LAN address alone (never a leg)\nARGS=\"--web.listen-address=${local.addr[n]}:9100\"\n"
    "/etc/systemd/journal-upload.conf.d/cim.conf" = "# cim: this router's journal to the site's VictoriaLogs\n[Upload]\nURL=http://${local.telemetry}:${var.site.telemetry.vl_http_port}/insert/journald\n"
    # as the hosts layer's: retrying until the site's VictoriaLogs answers, never stopped
    "/etc/systemd/system/systemd-journal-upload.service.d/cim.conf" = "# cim: keep retrying until the site's VictoriaLogs answers\n[Unit]\nStartLimitIntervalSec=0\n[Service]\nRestart=always\nRestartSec=30\n"
  } }

  mode = merge(
    { "/etc/nftables.conf" = "0755", "/etc/keepalived/keepalived.conf" = "0640", "/etc/wireguard/wg0.conf" = "0600" },
    { for f in local.s.files : f.path => f.permissions },
  )

  runcmd = { for n in local.names : n => concat(
    [
      ["systemctl", "daemon-reload"],
      ["sysctl", "--system"],
      # nftables started before write_files: the site's ruleset now
      ["nft", "-f", "/etc/nftables.conf"],
      # FRR is off: static routes are the network-config's (EVPN's BGP turns it on later)
      ["systemctl", "disable", "--now", "frr"],
    ],
    local.pair ? [["systemctl", "restart", "keepalived"]] : [["systemctl", "disable", "--now", "keepalived"]],
    local.s.dnsmasq ? [["systemctl", "enable", "dnsmasq"], ["systemctl", "restart", "dnsmasq"]] : [],
    local.s.wireguard == null ? [] : [
      ["sh", "-c", "umask 077; [ -s /etc/wireguard/wg0.key ] || wg genkey > /etc/wireguard/wg0.key"],
      ["systemctl", "enable", "--now", "wg-quick@wg0"],
    ],
    local.telemetry == "" ? [] : [
      ["systemctl", "daemon-reload"],
      ["systemctl", "enable", "prometheus-node-exporter", "systemd-journal-upload"],
      ["systemctl", "restart", "prometheus-node-exporter"],
      # journal-upload fails while the telemetry service does not listen: it retries, and the
      # first boot is not failed for it
      ["sh", "-c", "systemctl restart systemd-journal-upload || true"],
    ],
  ) }

  user_data = { for n in local.names : n => join("\n", [
    "#cloud-config",
    "# Made by cim (${var.site.name}/${local.s.name}): ${n}'s whole configuration, at first boot.",
    "# A change is a new VM. image: ${local.image_ref}${local.s.image.checksum == null ? "" : " (${local.s.image.checksum})"}",
    "# network-config: sha256 ${sha256(local.network[n])}",
    yamlencode(merge(
      {
        hostname         = n
        manage_etc_hosts = true
        ssh_pwauth       = false
        disable_root     = true
        # the site's keys alone, for the automation account (no image user: the image keeps no key)
        users = [{
          name                = local.user
          shell               = "/bin/bash"
          sudo                = "ALL=(ALL) NOPASSWD:ALL"
          lock_passwd         = true
          ssh_authorized_keys = local.keys
        }]
        write_files = concat(
          [for p, c in local.files[n] : { path = p, content = c, owner = "root:root", permissions = lookup(local.mode, p, "0644") }],
          [for p, c in local.agent_files[n] : { path = p, content = c, owner = "root:root", permissions = "0644", defer = true }],
        )
        runcmd = local.runcmd[n]
        fqdn   = var.site.domain == "" ? n : "${n}.${var.site.domain}"
        # the telemetry agents, from Debian (the hosts layer's): installed at first boot
        package_update = local.telemetry != ""
        packages       = local.telemetry == "" ? [] : ["prometheus-node-exporter", "systemd-journal-remote"]
      },
    )),
  ]) }

  # The image each member's disk is made from: uploaded from the site host (path), downloaded by
  # the node (url), or there already (file_id)
  image_nodes = toset([for m in values(local.s.members) : m.node])
  image = { for n, m in local.s.members : n => (
    local.s.image.path != null ? proxmox_virtual_environment_file.image[m.node].id :
    local.s.image.url != null ? proxmox_download_file.image[m.node].id : local.s.image.file_id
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
      error_message = "nat.destination: an address outside the LAN's exposed block."
    }
    precondition {
      condition     = length(local.keys) > 0
      error_message = "the site has no authorized keys (ssh/authorized_keys): the router would take no login."
    }
    precondition {
      condition     = !local.s.dnsmasq || length(local.s.legs) > 0
      error_message = "dnsmasq: it answers on the legs alone, and the entry has none."
    }
  }
}

# The image from the site host: a qcow2 uploaded to each member's node through the API
# (content type import: the datastore must allow it, `pvesm set local --content ...,import`)
resource "proxmox_virtual_environment_file" "image" {
  for_each = local.s.image.path != null ? local.image_nodes : toset([])

  content_type   = "import"
  datastore_id   = local.s.image.datastore
  node_name      = each.key
  overwrite      = false
  timeout_upload = 3600

  source_file {
    path      = pathexpand(local.s.image.path)
    file_name = local.s.image.file_name
    checksum  = local.s.image.checksum
  }
}

resource "proxmox_download_file" "image" {
  for_each = local.s.image.url != null ? local.image_nodes : toset([])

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
  source   = "../modules/cloud-vm"
  for_each = local.s.members

  name        = each.key
  node        = each.value.node
  vm_id       = local.vm_id[each.key]
  description = "${local.s.description}. Managed by cim (${var.site.name}/${local.s.name}): rebuilt, never edited"
  # cim (the module's) is what the cluster layer replicates and puts under HA
  tags   = ["router", local.s.name]
  cores  = local.s.cores
  memory = local.s.memory
  image  = local.image[each.key]
  agent  = true # debian-13 runs qemu-guest-agent: verify reaches the member through it
  disk = {
    datastore = local.datastore
    size      = local.s.disk_size
  }
  cloud_init = {
    datastore          = local.datastore
    snippets_datastore = local.s.snippets_datastore
    user_data          = local.user_data[each.key]
    network_data       = local.network[each.key]
  }
  networks = concat(
    [{
      bridge      = local.s.bridge
      mac_address = local.macs[each.key][0]
      mtu         = local.lan.mtu
    }],
    [for j, l in local.s.legs : {
      bridge      = l.bridge
      vlan_id     = l.vlan_id
      mac_address = local.macs[each.key][j + 1]
      mtu         = coalesce(l.mtu, var.site.tenant_mtu)
    }],
  )
  startup_order = 1 # before anything that routes through it

  depends_on = [terraform_data.guards]
}
