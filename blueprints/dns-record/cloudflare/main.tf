# dns-record on Cloudflare. proxied is Cloudflare's own (an implementation's extra): a deployment
# that sets it is tied to Cloudflare.
terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.0"
    }
  }
}

variable "zone_id" {
  type        = string
  description = "The zone's id"
}

variable "name" {
  type        = string
  description = "The record's name in the zone (www, or @ for the apex)"
}

variable "type" {
  type        = string
  description = "A, AAAA, CNAME, TXT, MX, ..."
}

variable "content" {
  type        = string
  description = "What it points at"
}

variable "ttl" {
  type        = number
  description = "Seconds; 1 is Cloudflare's automatic (and what a proxied record has)"
  default     = 1
}

variable "proxied" {
  type        = bool
  description = "Served through Cloudflare's proxy (A, AAAA and CNAME only)"
  default     = false
}

resource "cloudflare_dns_record" "this" {
  zone_id = var.zone_id
  name    = var.name
  type    = var.type
  content = var.content
  ttl     = var.ttl
  proxied = var.proxied
}

output "hostname" {
  value = cloudflare_dns_record.this.name
}

output "id" {
  value = cloudflare_dns_record.this.id
}
