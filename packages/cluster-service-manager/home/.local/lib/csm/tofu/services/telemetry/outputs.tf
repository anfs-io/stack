# What csm publishes for the layers above: where to send telemetry (chm's agents, ctm's tenants)

locals {
  r = lookup(var.site.hosts, var.service.receiver, var.service.receiver)
}

output "otlp_http" {
  description = "The collector's OTLP/HTTP endpoint"
  value       = "http://${local.r}:${var.service.otlp_http_port}"
}

output "otlp_grpc" {
  description = "The collector's OTLP/gRPC endpoint"
  value       = "${local.r}:${var.service.otlp_grpc_port}"
}

output "syslog" {
  description = "The collector's syslog listener (UDP)"
  value       = "${local.r}:${var.service.syslog_port}"
}

output "proxmox" {
  description = "Proxmox's metric server, when on"
  value       = var.service.proxmox.enabled ? proxmox_metrics_server.otlp[0].name : null
}
