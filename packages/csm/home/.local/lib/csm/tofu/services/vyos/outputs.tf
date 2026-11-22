# What csm publishes for the layers above (cm.md §3: csm service show --json)

output "gateway" {
  description = "The shared LAN address: the tenants' way out, SNATed to it"
  value       = local.vip
}

output "members" {
  description = "Each member: its address, node, VM ID and LAN MAC (for hosts.yml, so discovery knows it)"
  value = { for n in local.names : n => {
    address = local.addr[n]
    node    = local.s.members[n].node
    vm_id   = local.vm_id[n]
    mac     = local.macs[n][0]
  } }
}

output "legs" {
  description = "Each leg's shared address: the gateway of the networks behind it"
  value       = { for l in local.s.legs : l.name => cidrhost(l.cidr, l.vip) }
}

output "exposed" {
  description = "The exposed addresses it answers for, and where each goes"
  value       = { for d in local.s.nat.destination : d.address => d.to... }
}

output "commands" {
  description = "Each member's configuration, as the set commands in its user-data"
  value       = local.commands
}
