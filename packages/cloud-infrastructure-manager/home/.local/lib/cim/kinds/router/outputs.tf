# What it publishes for the layers above (cim network show <entry> --json), and for its verify.sh

output "gateway" {
  description = "The shared LAN address: the guests' way out, SNATed to it"
  value       = local.vip
}

output "pair" {
  description = "Whether it is a VRRP pair (keepalived) or a router alone"
  value       = local.pair
}

output "members" {
  description = "Each member: its address, node, VM ID and LAN MAC"
  value = { for n in local.names : n => {
    address = local.addr[n]
    node    = local.s.members[n].node
    vm_id   = local.vm_id[n]
    mac     = local.macs[n][0]
  } }
}

output "lan_hosts" {
  description = "The VMs it puts on the LAN, which cim keeps (lan_hosts.yml) so discovery knows them, and the site's telemetry scrapes (node_exporter's port, 0 when none)"
  value = { for n in local.names : n => {
    address       = local.addr[n]
    mac           = local.macs[n][0]
    node_exporter = local.telemetry == "" ? 0 : 9100
  } }
}

output "legs" {
  description = "Each leg's shared address: the gateway of the network behind it"
  value       = { for l in local.s.legs : l.name => cidrhost(l.cidr, l.vip) }
}

output "exposed" {
  description = "The exposed addresses it answers for, and where each goes"
  value       = { for d in local.s.nat.destination : d.address => d.to... }
}

output "datastore" {
  description = "Where the members' disks are (replication and HA need ZFS)"
  value       = local.datastore
}

output "files" {
  description = "Each member's files, as its user-data writes them: path => content"
  value       = { for n in local.names : n => merge(local.files[n], local.agent_files[n]) }
}

output "network_config" {
  description = "Each member's cloud-init network-config"
  value       = local.network
}

output "runcmd" {
  description = "What each member runs at first boot, after its files are written"
  value       = local.runcmd
}

output "user_data" {
  description = "Each member's cloud-init user-data, whole"
  value       = local.user_data
}
