# tofu test, offline: the provider is mocked, so this checks what the router is made of (its
# addresses, MACs, VM IDs, network-config, nftables, keepalived and cloud-init) from SG's IP plan
# and the lab's, without a cluster.
#
#   cd lib/cim/kinds/router && tofu init -backend=false && tofu test

mock_provider "proxmox" {
  mock_resource "proxmox_virtual_environment_file" {
    defaults = { id = "local:snippets/mock.yaml" }
  }
  mock_resource "proxmox_download_file" {
    defaults = { id = "local:import/mock.qcow2" }
  }
}

variables {
  site = {
    name   = "sg"
    domain = "sg.rws.internal"
    lan = {
      cidr    = "172.31.1.0/24"
      gateway = "172.31.1.1"
      dns     = ["172.31.1.1"]
    }
    ip_blocks = {
      routing = [40, 49]
      exposed = [150, 199]
      node    = [100, 119]
    }
    tenant_supernet = "10.0.0.0/16"
    automation_user = "ansible"
    authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLEKEYexamplekeyEXAMPLEKEYexample cim-sg"]
    hosts           = { bp1 = "172.31.1.11" }
    telemetry       = { address = "172.31.1.11", vl_http_port = 9428 }
  }
  entry = {
    name  = "edge"
    kind  = "router"
    image = { file_id = "local:import/router-amd64-171ab4a72356b26d.qcow2" }
    members = {
      router1 = { node = "node1" }
      router2 = { node = "node2" }
    }
    nat = {
      destination = [{ address = "172.31.1.150", to = "10.0.1.10", port = 443 }]
    }
    legs = [{ name = "lgat", bridge = "lgat", cidr = "10.0.1.0/24", vip = 1, first = 2, routes = [{ to = "10.0.9.0/24", via = "10.0.1.254" }] }]
  }
}

run "pair" {
  command = plan

  assert {
    condition     = output.gateway == "172.31.1.40" && output.pair
    error_message = "the shared address is the routing block's .40"
  }
  assert {
    condition     = output.members.router1.address == "172.31.1.41" && output.members.router2.address == "172.31.1.42"
    error_message = "members are the block's start + their index"
  }
  assert {
    condition     = output.members.router1.vm_id == 1041 && output.members.router2.vm_id == 1042
    error_message = "VM ID is the base + the last octet"
  }
  assert {
    condition     = can(regex("^02(:[0-9A-F]{2}){5}$", output.members.router1.mac)) && output.members.router1.mac != output.members.router2.mac
    error_message = "a fixed, locally administered MAC per member"
  }
  assert {
    condition     = output.lan_hosts.router1 == { address = "172.31.1.41", mac = output.members.router1.mac, node_exporter = 9100 }
    error_message = "lan_hosts: each member's address, LAN MAC and node_exporter's port (the site has telemetry)"
  }
  assert {
    condition     = output.datastore == "local-zfs"
    error_message = "the disks default to local-zfs (anfs-trf70: no local-lvm on a ZFS node)"
  }
  assert {
    condition     = module.member["router1"].vm_id == 1041 && contains(module.member["router1"].mac_addresses, output.members.router1.mac)
    error_message = "the member's VM is made with its ID and MACs"
  }

  # The network-config: NICs named by MAC; a pair's shared addresses are VRRP's, not static
  assert {
    condition     = yamldecode(output.network_config.router1).ethernets.lan.match.macaddress == lower(output.members.router1.mac)
    error_message = "lan is matched by its fixed MAC"
  }
  assert {
    condition     = yamldecode(output.network_config.router1).ethernets.lan.addresses == ["172.31.1.41/24"]
    error_message = "a pair member's LAN has its own address alone"
  }
  assert {
    condition     = yamldecode(output.network_config.router2).ethernets.leg1.addresses == ["10.0.1.3/24"] && yamldecode(output.network_config.router2).ethernets.leg1.mtu == 1450
    error_message = "leg1: member N is first + N - 1, the site's tenant MTU"
  }
  assert {
    condition     = yamldecode(output.network_config.router1).ethernets.leg1.routes == [{ to = "10.0.9.0/24", via = "10.0.1.254" }]
    error_message = "a leg's static routes are the network-config's (FRR is off)"
  }
  assert {
    condition     = yamldecode(output.network_config.router1).ethernets.lan.routes == [{ to = "default", via = "172.31.1.1" }]
    error_message = "the default route is the LAN's gateway"
  }

  # nftables: the filter and the NAT
  assert {
    condition     = strcontains(output.files.router1["/etc/nftables.conf"], "type filter hook input priority filter; policy drop;") && strcontains(output.files.router1["/etc/nftables.conf"], "type filter hook forward priority filter; policy drop;")
    error_message = "input and forward policy drop"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/nftables.conf"], "iifname \"lan\" tcp dport 22 accept")
    error_message = "ssh from the LAN, the image's baseline kept"
  }
  assert {
    condition     = strcontains(output.files.router2["/etc/nftables.conf"], "oifname \"lan\" ip saddr { 10.0.0.0/16 } snat to 172.31.1.40") && strcontains(output.files.router2["/etc/nftables.conf"], "ip saddr @out oifname \"lan\" accept")
    error_message = "the tenants are SNATed to the shared address and allowed out"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/nftables.conf"], "iifname \"lan\" ip daddr 172.31.1.150 tcp dport 443 dnat to 10.0.1.10") && strcontains(output.files.router1["/etc/nftables.conf"], "ct status dnat accept")
    error_message = "DNAT of an exposed address, and its flows forwarded"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/nftables.conf"], "ip protocol 112 ip saddr { 172.31.1.42, 10.0.1.3 } accept")
    error_message = "VRRP from the peer, on each interface"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/nftables.conf"], "iifname \"lan\" ip saddr 172.31.1.11 tcp dport 9100 accept")
    error_message = "node_exporter from the telemetry host alone"
  }
  assert {
    condition     = !strcontains(output.files.router1["/etc/nftables.conf"], "dport 53") && !strcontains(output.files.router1["/etc/nftables.conf"], "wg0")
    error_message = "dnsmasq and WireGuard are off by default"
  }

  # keepalived: the pair's
  assert {
    condition     = strcontains(output.files.router1["/etc/keepalived/keepalived.conf"], "priority 200") && strcontains(output.files.router2["/etc/keepalived/keepalived.conf"], "priority 100")
    error_message = "router1 is the master"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/keepalived/keepalived.conf"], "unicast_peer {\n    172.31.1.42\n  }") && strcontains(output.files.router1["/etc/keepalived/keepalived.conf"], "virtual_router_id 40")
    error_message = "unicast VRRP to the peer, VRID the block's start"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/keepalived/keepalived.conf"], "172.31.1.40/24 dev lan") && strcontains(output.files.router1["/etc/keepalived/keepalived.conf"], "172.31.1.150/24 dev lan") && strcontains(output.files.router1["/etc/keepalived/keepalived.conf"], "10.0.1.1/24 dev leg1")
    error_message = "the shared, exposed and leg addresses are VRRP's"
  }
  assert {
    condition     = contains([for c in output.runcmd.router1 : join(" ", c)], "systemctl restart keepalived") && contains([for c in output.runcmd.router1 : join(" ", c)], "systemctl disable --now frr") && contains([for c in output.runcmd.router1 : join(" ", c)], "nft -f /etc/nftables.conf")
    error_message = "the pair starts keepalived; FRR stays off; the ruleset is loaded"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/systemd/system/apt-daily-upgrade.timer.d/cim.conf"], "OnCalendar=*-*-* 03:00") && strcontains(output.files.router2["/etc/systemd/system/apt-daily-upgrade.timer.d/cim.conf"], "OnCalendar=*-*-* 05:00")
    error_message = "the members' upgrades are two hours apart"
  }

  # cloud-init: login, the telemetry agents (anfs-ro9hp)
  assert {
    condition     = startswith(output.user_data.router1, "#cloud-config\n")
    error_message = "the user-data is a cloud-config"
  }
  assert {
    condition     = yamldecode(output.user_data.router1).users[0].name == "ansible" && yamldecode(output.user_data.router1).users[0].ssh_authorized_keys == var.site.authorized_keys && yamldecode(output.user_data.router1).ssh_pwauth == false
    error_message = "the site's keys log in as the automation account, no passwords"
  }
  assert {
    condition     = yamldecode(output.user_data.router1).packages == ["prometheus-node-exporter", "systemd-journal-remote"] && strcontains(output.files.router2["/etc/default/prometheus-node-exporter"], "--web.listen-address=172.31.1.42:9100")
    error_message = "with the site's telemetry: node_exporter on the LAN address alone"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/systemd/journal-upload.conf.d/cim.conf"], "URL=http://172.31.1.11:9428/insert/journald")
    error_message = "journal-upload to the site's VictoriaLogs"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/systemd/system/systemd-journal-upload.service.d/cim.conf"], "Restart=always") && contains([for c in output.runcmd.router1 : join(" ", c)], "sh -c systemctl restart systemd-journal-upload || true")
    error_message = "journal-upload retries until the telemetry listens, and never fails the first boot"
  }
  assert {
    condition     = strcontains(output.user_data.router1, sha256(output.network_config.router1)) && strcontains(output.user_data.router1, "router-amd64-171ab4a72356b26d.qcow2")
    error_message = "the network-config's hash and the image are in the user-data: a change to either rebuilds"
  }
}

# The lab: one router, its image uploaded from the site host, no telemetry, no legs
run "one_router" {
  command = plan
  variables {
    site = {
      name   = "lab"
      domain = "lab.internal"
      lan = {
        cidr    = "10.40.0.0/24"
        gateway = "10.40.0.1"
        dns     = ["10.40.0.1"]
      }
      ip_blocks       = { routing = [40, 49], exposed = [150, 199], node = [10, 19] }
      tenant_supernet = "10.42.0.0/16"
      automation_user = "ansible"
      authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLEKEYexamplekeyEXAMPLEKEYexample cim-lab"]
      hosts           = {}
      datastore       = "tank-vm"
    }
    entry = {
      name    = "router"
      kind    = "router"
      image   = { path = "~/.local/share/pmm/exports/router-amd64-171ab4a72356b26d.qcow2" }
      members = { router1 = { node = "pve1" } }
    }
  }
  assert {
    condition     = !output.pair && output.gateway == "10.40.0.40" && output.members.router1.address == "10.40.0.41"
    error_message = "a router alone at .41"
  }
  assert {
    condition     = yamldecode(output.network_config.router1).ethernets.lan.addresses == ["10.40.0.41/24", "10.40.0.40/24"]
    error_message = "a router alone holds the shared address itself"
  }
  assert {
    condition     = !contains(keys(output.files.router1), "/etc/keepalived/keepalived.conf") && contains([for c in output.runcmd.router1 : join(" ", c)], "systemctl disable --now keepalived")
    error_message = "no keepalived for a router alone"
  }
  assert {
    condition     = !strcontains(output.files.router1["/etc/nftables.conf"], "ip protocol 112") && !strcontains(output.files.router1["/etc/nftables.conf"], "9100")
    error_message = "no peer, no telemetry: nothing let in for them"
  }
  assert {
    condition     = output.lan_hosts.router1.node_exporter == 0 && yamldecode(output.user_data.router1).packages == []
    error_message = "no telemetry: no agents, nothing installed at boot"
  }
  assert {
    condition     = output.datastore == "tank-vm"
    error_message = "the site's guest datastore when the entry names none"
  }
  assert {
    condition     = proxmox_virtual_environment_file.image["pve1"].content_type == "import" && proxmox_virtual_environment_file.image["pve1"].datastore_id == "local" && length(proxmox_download_file.image) == 0
    error_message = "a path is uploaded to each member's node, content type import"
  }
  assert {
    condition     = endswith(proxmox_virtual_environment_file.image["pve1"].source_file[0].path, "/.local/share/pmm/exports/router-amd64-171ab4a72356b26d.qcow2") && !startswith(proxmox_virtual_environment_file.image["pve1"].source_file[0].path, "~")
    error_message = "the path is the site host's, ~ expanded"
  }
  assert {
    condition     = yamldecode(output.user_data.router1).fqdn == "router1.lab.internal"
    error_message = "its name in the site's domain"
  }
}

run "dnsmasq_and_wireguard" {
  command = plan
  variables {
    entry = {
      name      = "edge"
      kind      = "router"
      image     = { url = "https://example.invalid/router.qcow2" }
      members   = { router1 = { node = "node1" } }
      legs      = [{ name = "lgat", bridge = "lgat", cidr = "10.0.1.0/24", vip = 1, first = 2 }]
      dnsmasq   = true
      wireguard = { address = "10.255.0.1/24" }
      firewall  = { input = ["iifname \"leg1\" tcp dport 80 accept"] }
    }
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/dnsmasq.d/cim.conf"], "interface=leg1") && strcontains(output.files.router1["/etc/dnsmasq.d/cim.conf"], "server=172.31.1.1") && !strcontains(output.files.router1["/etc/dnsmasq.d/cim.conf"], "dhcp-range")
    error_message = "dnsmasq: DNS on the legs, forwarded, no DHCP"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/nftables.conf"], "iifname { \"leg1\" } meta l4proto { tcp, udp } th dport 53 accept") && contains([for c in output.runcmd.router1 : join(" ", c)], "systemctl enable dnsmasq")
    error_message = "dnsmasq: let in from the legs, enabled"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/wireguard/wg0.conf"], "ListenPort = 51820") && !strcontains(output.files.router1["/etc/wireguard/wg0.conf"], "[Peer]") && strcontains(output.files.router1["/etc/nftables.conf"], "iifname \"lan\" udp dport 51820 accept")
    error_message = "WireGuard: wg0 with no peers yet (anfs-llj7), its port let in"
  }
  assert {
    condition     = strcontains(output.files.router1["/etc/nftables.conf"], "    iifname \"leg1\" tcp dport 80 accept\n")
    error_message = "the entry's own input rules"
  }
  assert {
    condition     = length(proxmox_download_file.image) == 1 && length(proxmox_virtual_environment_file.image) == 0
    error_message = "a url is downloaded by the node"
  }
}

run "pair_on_one_node" {
  command = plan
  variables {
    entry = {
      name    = "edge"
      kind    = "router"
      image   = { file_id = "local:import/r.qcow2" }
      members = { router1 = { node = "node1" }, router2 = { node = "node1" } }
    }
  }
  expect_failures = [terraform_data.guards]
}

run "exposed_outside_block" {
  command = plan
  variables {
    entry = {
      name    = "edge"
      kind    = "router"
      image   = { file_id = "local:import/r.qcow2" }
      members = { router1 = { node = "node1" } }
      nat     = { destination = [{ address = "172.31.1.101", to = "10.0.1.10" }] }
    }
  }
  expect_failures = [terraform_data.guards]
}

run "dnsmasq_without_legs" {
  command = plan
  variables {
    entry = {
      name    = "edge"
      kind    = "router"
      image   = { file_id = "local:import/r.qcow2" }
      members = { router1 = { node = "node1" } }
      dnsmasq = true
    }
  }
  expect_failures = [terraform_data.guards]
}

run "two_images" {
  command = plan
  variables {
    entry = {
      name    = "edge"
      kind    = "router"
      image   = { file_id = "local:import/r.qcow2", path = "/tmp/r.qcow2" }
      members = { router1 = { node = "node1" } }
    }
  }
  expect_failures = [var.entry]
}
