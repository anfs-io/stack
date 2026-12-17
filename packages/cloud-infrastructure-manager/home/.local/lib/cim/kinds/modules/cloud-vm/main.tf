# cloud-vm: one VM on a Proxmox node from a cloud image (qcow2), configured at first boot by
# cloud-init from a user-data snippet (and a network-config one, when the kind gives it). The
# building block of cim's kinds: VyOS, the Debian router, later the
# Tailscale routers and service VMs.
#
# Its configuration is its user-data: a change to it replaces the VM (cloud-init runs once, at
# first boot), so a service is changed by rebuilding it, one member at a time (cim's rolling
# apply). Nothing inside the VM is edited in place.

terraform {
  required_providers {
    proxmox = { source = "bpg/proxmox" }
  }
}

variable "name" {
  description = "The VM's name, and its hostname"
  type        = string
}

variable "node" {
  description = "The Proxmox node it runs on"
  type        = string
}

variable "vm_id" {
  description = "Its VM ID"
  type        = number
}

variable "description" {
  type    = string
  default = ""
}

variable "tags" {
  type    = list(string)
  default = []
}

variable "cores" {
  type    = number
  default = 2
}

variable "memory" {
  description = "MiB"
  type        = number
  default     = 2048
}

variable "image" {
  description = "The cloud image the disk is made from: a file ID with content type import, e.g. local:import/vyos.qcow2"
  type        = string
}

variable "disk" {
  type = object({
    datastore = string
    size      = number # GiB
  })
}

variable "cloud_init" {
  type = object({
    datastore          = string # the cloud-init drive
    snippets_datastore = string # the user-data (a datastore with content type snippets)
    user_data          = string
    # cloud-init's network-config (v2), instead of Proxmox's own from the NICs' ipv4: given when
    # the image names its NICs (match by MAC, set-name) or needs more than one address on one.
    # A kind that gives one puts its hash in the user-data, so a change to it rebuilds the VM too.
    network_data = optional(string)
  })
}

variable "networks" {
  description = "Its NICs, in order (eth0 first): each with its bridge and a fixed MAC, so discovery always sees the same one"
  type = list(object({
    bridge      = string
    mac_address = string
    mtu         = optional(number)
    vlan_id     = optional(number)
    # A static address for cloud-init's network config (CIDR), and its gateway: given so
    # cloud-init's fallback (DHCP on the first NIC) never applies
    ipv4    = optional(string)
    gateway = optional(string)
  }))
}

variable "agent" {
  description = "The QEMU guest agent: on only for images that run it (the provider waits for it)"
  type        = bool
  default     = false
}

variable "startup_order" {
  description = "Boot order on its node; lower starts first (the router before what depends on it)"
  type        = number
  default     = 10
}

resource "proxmox_virtual_environment_file" "user_data" {
  content_type = "snippets"
  datastore_id = var.cloud_init.snippets_datastore
  node_name    = var.node

  source_raw {
    data      = var.cloud_init.user_data
    file_name = "${var.name}-user-data.yaml"
  }
}

resource "proxmox_virtual_environment_file" "network_data" {
  count        = var.cloud_init.network_data == null ? 0 : 1
  content_type = "snippets"
  datastore_id = var.cloud_init.snippets_datastore
  node_name    = var.node

  source_raw {
    data      = var.cloud_init.network_data
    file_name = "${var.name}-network-config.yaml"
  }
}

resource "proxmox_virtual_environment_vm" "this" {
  name        = var.name
  node_name   = var.node
  vm_id       = var.vm_id
  description = var.description
  tags        = sort(distinct(concat(["cim"], var.tags)))

  on_boot = true
  started = true
  startup {
    order = var.startup_order
  }

  operating_system {
    type = "l26"
  }

  cpu {
    cores = var.cores
    type  = "x86-64-v2-AES"
  }

  memory {
    dedicated = var.memory
  }

  agent {
    enabled = var.agent
  }

  # The cloud images log to the serial console: Proxmox's xterm.js reaches it
  serial_device {
    device = "socket"
  }

  disk {
    interface    = "virtio0"
    datastore_id = var.disk.datastore
    import_from  = var.image
    size         = var.disk.size
    discard      = "on"
  }

  dynamic "network_device" {
    for_each = var.networks
    content {
      bridge      = network_device.value.bridge
      mac_address = network_device.value.mac_address
      mtu         = network_device.value.mtu
      vlan_id     = network_device.value.vlan_id
      model       = "virtio"
    }
  }

  initialization {
    datastore_id      = var.cloud_init.datastore
    user_data_file_id    = proxmox_virtual_environment_file.user_data.id
    network_data_file_id = var.cloud_init.network_data == null ? null : proxmox_virtual_environment_file.network_data[0].id

    dynamic "ip_config" {
      for_each = var.cloud_init.network_data == null ? var.networks : []
      content {
        ipv4 {
          address = coalesce(ip_config.value.ipv4, "dhcp")
          gateway = ip_config.value.gateway
        }
      }
    }
  }

  lifecycle {
    # Its configuration is its user-data: a new one is a new VM
    replace_triggered_by = [proxmox_virtual_environment_file.user_data]
  }
}

output "vm_id" {
  value = proxmox_virtual_environment_vm.this.vm_id
}

output "node" {
  value = var.node
}

output "mac_addresses" {
  value = [for n in var.networks : n.mac_address]
}
