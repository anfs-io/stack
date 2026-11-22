# What every csm service gets: the site and the service's definition (see services/vyos).

variable "site" {
  description = "The site's facts, rendered by csm"
  type = object({
    name  = string
    hosts = map(string) # name => target_ip
  })
}

variable "service" {
  description = "The service's definition: sites/<site>/services/<name>.yml"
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
    condition     = contains(["http", "https"], var.service.proxmox.proto)
    error_message = "proxmox.proto: http or https."
  }
}
