# telemetry: Proxmox's metrics, pushed as OpenTelemetry to a collector at an address (receiver:)
#
# The receiver is an OpenTelemetry collector elsewhere (a VM's, another site's): this points the
# cluster at it, through the API. pcm's telemetry on a host of the site is the pcm-telemetry kind,
# whose metric server and webhook the cluster layer sets (pvesh): a site declares one of the two.
#
#   Proxmox (every node's pvestatd) ──OTLP/HTTP /v1/metrics──► collector :4318
#     the nodes', guests' and storages' metrics, pushed every 10 s; Proxmox's own
#     "OpenTelemetry" metric server (Datacenter → Metric Server), PVE 9.x
#
# What is not Proxmox's API is not here: the hosts' own agents (node_exporter, journal-upload) are
# the hosts layer's (Ansible configures what runs on a host, to this receiver's address too), and
# VyOS's export is in the vyos service (syslog).

terraform {
  required_providers {
    proxmox = { source = "bpg/proxmox" }
  }
}

locals {
  s        = var.entry
  receiver = lookup(var.site.hosts, local.s.receiver, local.s.receiver)
  # What every point the cluster sends carries, beside Proxmox's own (host, object type, ID): the
  # site, and its environment (site.yml's environment:; none when it says none)
  attributes = merge(
    { "cim.site" = var.site.name },
    var.site.environment != "" ? { "deployment.environment" = var.site.environment } : {},
    local.s.proxmox.resource_attributes
  )
}

resource "proxmox_metrics_server" "otlp" {
  count = local.s.proxmox.enabled ? 1 : 0

  name                              = "cim-${local.s.name}"
  type                              = "opentelemetry"
  server                            = local.receiver
  port                              = local.s.otlp_http_port
  opentelemetry_proto               = local.s.proxmox.proto
  opentelemetry_path                = "/v1/metrics"
  opentelemetry_resource_attributes = base64encode(jsonencode(local.attributes))
  opentelemetry_compression         = "gzip"
  opentelemetry_timeout             = local.s.proxmox.timeout
}
