# dns-zone on Cloudflare: a full zone in the target's account. The provider is configured by
# pim's root module, from the target; account_id comes from the target's inputs.
terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.0"
    }
  }
}

variable "zone" {
  type        = string
  description = "The domain (example.com)"
}

variable "account_id" {
  type        = string
  description = "The Cloudflare account the zone is in (the target's inputs give it)"
}

resource "cloudflare_zone" "this" {
  account = { id = var.account_id }
  name    = var.zone
  type    = "full"
}

output "zone_id" {
  value = cloudflare_zone.this.id
}

output "name_servers" {
  value = cloudflare_zone.this.name_servers
}
