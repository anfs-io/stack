# static-site on DigitalOcean: an App Platform app with one static site component. App Platform
# builds from git, not from a directory here: repository and branch are this implementation's
# extras (a deployment that sets them is tied to DigitalOcean), and source_dir is where in that
# repository the built files are. assets is accepted (the contract's) and not read: see
# anfs-w6lbp, open. The hostname is the app's custom domain; its DNS is elsewhere (a dns-record
# deployment's CNAME to origin, the app's default ingress).
terraform {
  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.0"
    }
  }
}

variable "hostname" {
  type        = string
  description = "The site's hostname: the app's custom domain"
}

variable "assets" {
  type        = string
  description = "The contract's directory of built files; App Platform reads source_dir in repository instead"
}

variable "repository" {
  type        = string
  description = "The git repository App Platform builds the site from (an https clone URL)"
}

variable "branch" {
  type        = string
  description = "Its branch"
  default     = "main"
}

variable "source_dir" {
  type        = string
  description = "The directory of the built files in that repository"
  default     = "/"
}

variable "region" {
  type        = string
  description = "App Platform's region"
  default     = "sgp"
}

variable "app_name" {
  type        = string
  description = "The app's name; default: the hostname with dots as dashes"
  default     = null
}

locals {
  app = coalesce(var.app_name, replace(var.hostname, ".", "-"))
}

resource "digitalocean_app" "site" {
  spec {
    name   = local.app
    region = var.region

    domain {
      name = var.hostname
      type = "PRIMARY"
    }

    static_site {
      name       = "site"
      source_dir = var.source_dir

      git {
        repo_clone_url = var.repository
        branch         = var.branch
      }
    }
  }
}

output "url" {
  value = "https://${var.hostname}"
}

# The app's own hostname (<app>-<id>.ondigitalocean.app): what the hostname's CNAME names
output "origin" {
  value = trimsuffix(trimprefix(digitalocean_app.site.default_ingress, "https://"), "/")
}

output "live_url" {
  value = digitalocean_app.site.live_url
}
