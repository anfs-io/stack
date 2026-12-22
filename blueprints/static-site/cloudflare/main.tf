# static-site on Cloudflare: a Worker with static assets (no Worker code: assets only), served at
# the hostname by a Workers custom domain, which makes the hostname's DNS record in its zone
# itself. account_id comes from the target's inputs.
terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.0"
    }
  }
}

variable "hostname" {
  type        = string
  description = "The site's hostname"
}

variable "assets" {
  type        = string
  description = "The directory of the site's built files (an absolute path: pim resolves it)"
}

variable "account_id" {
  type        = string
  description = "The Cloudflare account (the target's inputs give it)"
}

variable "script_name" {
  type        = string
  description = "The Worker's name; default: the hostname with dots as dashes"
  default     = null
}

variable "not_found_handling" {
  type        = string
  description = "none, 404-page or single-page-application"
  default     = "404-page"
}

locals {
  script = coalesce(var.script_name, replace(var.hostname, ".", "-"))
}

resource "cloudflare_workers_script" "site" {
  account_id  = var.account_id
  script_name = local.script
  assets = {
    directory = var.assets
    config = {
      not_found_handling = var.not_found_handling
    }
  }
}

resource "cloudflare_workers_custom_domain" "site" {
  account_id = var.account_id
  hostname   = var.hostname
  service    = cloudflare_workers_script.site.script_name
}

output "url" {
  value = "https://${var.hostname}"
}

# A custom domain is its own DNS record: the hostname is the origin
output "origin" {
  value = var.hostname
}

output "worker" {
  value = cloudflare_workers_script.site.script_name
}
