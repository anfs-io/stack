# telemetry: Proxmox's metrics, pushed as OpenTelemetry to the site's collector
#
# The receiver is the OpenTelemetry collector of the pcm telemetry stack (on bp1 to begin with);
# this points the cluster at it.
#
#   Proxmox (every node's pvestatd) ──OTLP/HTTP /v1/metrics──► collector :4318
#     the nodes', guests' and storages' metrics, pushed every 10 s; Proxmox's own
#     "OpenTelemetry" metric server (Datacenter → Metric Server), PVE 9.x
#
# What is not Proxmox's API is not here: the hosts' own agents (logs, host metrics) are the
# hosts layer's (Ansible configures what runs on a host), VyOS's export is in the vyos service (syslog), and
# the stack on bp1 is the backplane play's (pcm), as dnsmasq is. See backplane/docs/cim-services.md.

terraform {
  required_providers {
    proxmox = { source = "bpg/proxmox" }
  }
}

locals {
  s        = var.entry
  receiver = lookup(var.site.hosts, local.s.receiver, local.s.receiver)
  # What every point the cluster sends carries, beside Proxmox's own (host, object type, ID)
  attributes = merge({
    "cim.site"                = var.site.name
    "deployment.environment" = "lab"
  }, local.s.proxmox.resource_attributes)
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
