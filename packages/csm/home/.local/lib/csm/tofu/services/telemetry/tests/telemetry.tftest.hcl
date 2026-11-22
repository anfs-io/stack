# tofu test, offline (the provider mocked): Proxmox pointed at the receiver by its name

mock_provider "proxmox" {}

variables {
  site    = { name = "sg", hosts = { bp1 = "172.31.1.11" } }
  service = { name = "telemetry", kind = "telemetry", receiver = "bp1" }
}

run "receiver_by_name" {
  command = plan
  assert {
    condition     = proxmox_metrics_server.otlp[0].server == "172.31.1.11" && proxmox_metrics_server.otlp[0].port == 4318
    error_message = "Proxmox sends to bp1's address, OTLP/HTTP"
  }
  assert {
    condition     = proxmox_metrics_server.otlp[0].type == "opentelemetry" && proxmox_metrics_server.otlp[0].opentelemetry_path == "/v1/metrics"
    error_message = "the OpenTelemetry metric server, at the OTLP metrics path"
  }
  assert {
    condition     = jsondecode(base64decode(proxmox_metrics_server.otlp[0].opentelemetry_resource_attributes))["cm.site"] == "sg"
    error_message = "every point carries the site"
  }
  assert {
    condition     = output.otlp_http == "http://172.31.1.11:4318"
    error_message = "the endpoint published for the other layers"
  }
}

run "off" {
  command = plan
  variables {
    service = { name = "telemetry", kind = "telemetry", receiver = "172.31.1.12", proxmox = { enabled = false } }
  }
  assert {
    condition     = length(proxmox_metrics_server.otlp) == 0 && output.otlp_grpc == "172.31.1.12:4317"
    error_message = "an address is taken as it is; Proxmox's push can be off"
  }
}
