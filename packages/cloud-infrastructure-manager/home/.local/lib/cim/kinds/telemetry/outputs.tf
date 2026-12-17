# What it publishes for the layers above: where to send telemetry (the hosts' agents, ctm's tenants)

locals {
  r = lookup(var.site.hosts, var.entry.receiver, var.entry.receiver)
}

output "otlp_http" {
  description = "The collector's OTLP/HTTP endpoint"
  value       = "http://${local.r}:${var.entry.otlp_http_port}"
}

output "otlp_grpc" {
  description = "The collector's OTLP/gRPC endpoint"
  value       = "${local.r}:${var.entry.otlp_grpc_port}"
}

output "syslog" {
  description = "The receiver's syslog listener (VictoriaLogs: TCP and UDP, 1514)"
  value       = "${local.r}:${var.entry.syslog_port}"
}

output "proxmox" {
  description = "Proxmox's metric server, when on"
  value       = var.entry.proxmox.enabled ? proxmox_metrics_server.otlp[0].name : null
}
