# telemetry: Proxmox's metrics, pushed as OpenTelemetry to the site's collector
#
# What every entry of a kind gets: the site and the entry's definition (see kinds/vyos).

variable "site" {
  description = "The site's facts, rendered by cim"
  type = object({
    name  = string
    hosts = map(string) # name => target_ip
  })
}

variable "entry" {
  description = "The entry: its key in sites/<site>/services.yml, with its name"
  type = object({
    name = string
    kind = string
    # Where the collector listens: a host's name (hosts.yml) or an address
    receiver       = string
    otlp_http_port = optional(number, 4318)
    otlp_grpc_port = optional(number, 4317)
    syslog_port    = optional(number, 514)
    proxmox = optional(object({
      enabled             = optional(bool, true)
      proto               = optional(string, "http") # https once the collector has a certificate
      timeout             = optional(number, 5)
      resource_attributes = optional(map(string), {})
    }), {})
  })

  validation {
    condition     = contains(["http", "https"], var.entry.proxmox.proto)
    error_message = "proxmox.proto: http or https."
  }
}
