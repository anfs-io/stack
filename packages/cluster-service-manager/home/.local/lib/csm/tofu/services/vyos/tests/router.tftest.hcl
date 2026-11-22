# tofu test, offline: the provider is mocked, so this checks what the router is made of (its
# addresses, MACs, VM IDs and set commands) from SG's IP plan, without a cluster.
#
#   cd lib/csm/tofu/services/vyos && tofu init -backend=false && tofu test

mock_provider "proxmox" {
  mock_resource "proxmox_virtual_environment_file" {
    defaults = { id = "local:snippets/mock-user-data.yaml" }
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
    authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLEKEYexamplekeyEXAMPLEKEYexample cm-sg"]
    hosts           = { bp1 = "172.31.1.11" }
  }
  service = {
    name  = "router"
    kind  = "vyos"
    image = { file_id = "local:import/vyos-1.5-cloud-init.qcow2" }
    members = {
      vyos1 = { node = "node1" }
      vyos2 = { node = "node2" }
    }
    nat = {
      destination = [{ address = "172.31.1.150", to = "10.0.1.10", port = 443 }]
    }
    syslog = ["bp1"]
  }
}

run "pair" {
  command = plan

  assert {
    condition     = output.gateway == "172.31.1.40"
    error_message = "the shared address is the routing block's .40"
  }
  assert {
    condition     = output.members.vyos1.address == "172.31.1.41" && output.members.vyos2.address == "172.31.1.42"
    error_message = "members are the block's start + their index"
  }
  assert {
    condition     = output.members.vyos1.vm_id == 1041 && output.members.vyos2.vm_id == 1042
    error_message = "VM ID is the base + the last octet"
  }
  assert {
    condition     = can(regex("^02(:[0-9A-F]{2}){5}$", output.members.vyos1.mac)) && output.members.vyos1.mac != output.members.vyos2.mac
    error_message = "a fixed, locally administered MAC per member"
  }
  assert {
    condition     = output.lan_hosts.vyos1.address == "172.31.1.41" && output.lan_hosts.vyos2.address == "172.31.1.42" && output.lan_hosts.vyos1.mac == output.members.vyos1.mac && output.lan_hosts.vyos2.mac == output.members.vyos2.mac
    error_message = "lan_hosts: each member's address and LAN MAC, what csm publishes"
  }
  assert {
    condition     = keys(output.lan_hosts) == ["vyos1", "vyos2"] && keys(output.lan_hosts.vyos1) == ["address", "mac"]
    error_message = "lan_hosts: the members, each {address, mac}"
  }
  assert {
    condition     = contains(output.commands.vyos1, "set high-availability vrrp group LAN priority '200'") && contains(output.commands.vyos2, "set high-availability vrrp group LAN priority '100'")
    error_message = "vyos1 is the master"
  }
  assert {
    condition     = contains(output.commands.vyos1, "set high-availability vrrp group LAN peer-address '172.31.1.42'")
    error_message = "a pair uses unicast VRRP to its peer"
  }
  assert {
    condition     = contains(output.commands.vyos1, "set high-availability vrrp group LAN address '172.31.1.150/24'")
    error_message = "an exposed address is a VRRP address on the LAN"
  }
  assert {
    condition     = contains(output.commands.vyos2, "set nat source rule 100 translation address '172.31.1.40'") && contains(output.commands.vyos2, "set nat source rule 100 source address '10.0.0.0/16'")
    error_message = "tenants are SNATed to the shared address"
  }
  assert {
    condition     = contains(output.commands.vyos1, "set nat destination rule 100 translation address '10.0.1.10'") && contains(output.commands.vyos1, "set nat destination rule 100 destination port '443'")
    error_message = "DNAT of an exposed address"
  }
  assert {
    condition     = contains(output.commands.vyos1, "set system syslog remote '172.31.1.11' facility all level 'info'")
    error_message = "syslog to a host named in hosts.yml"
  }
  assert {
    condition     = contains(output.commands.vyos1, "set system login user 'ansible' authentication public-keys 'site-1' type 'ssh-ed25519'")
    error_message = "the site key logs in as the automation account"
  }
}

run "one_router" {
  command = plan
  variables {
    service = {
      name    = "router"
      kind    = "vyos"
      image   = { url = "https://example.invalid/vyos.qcow2" }
      members = { vyos1 = { node = "node1" } }
    }
  }
  assert {
    condition     = length([for c in output.commands.vyos1 : c if strcontains(c, "peer-address")]) == 0
    error_message = "one router has no peer"
  }
  assert {
    condition     = keys(output.lan_hosts) == ["vyos1"]
    error_message = "one router puts one host on the LAN"
  }
}

run "pair_on_one_node" {
  command = plan
  variables {
    service = {
      name    = "router"
      kind    = "vyos"
      image   = { file_id = "local:import/v.qcow2" }
      members = { vyos1 = { node = "node1" }, vyos2 = { node = "node1" } }
    }
  }
  expect_failures = [terraform_data.guards]
}

run "exposed_outside_block" {
  command = plan
  variables {
    service = {
      name    = "router"
      kind    = "vyos"
      image   = { file_id = "local:import/v.qcow2" }
      members = { vyos1 = { node = "node1" } }
      nat     = { destination = [{ address = "172.31.1.101", to = "10.0.1.10" }] }
    }
  }
  expect_failures = [terraform_data.guards]
}

run "no_image" {
  command = plan
  variables {
    service = {
      name    = "router"
      kind    = "vyos"
      image   = {}
      members = { vyos1 = { node = "node1" } }
    }
  }
  expect_failures = [var.service]
}
