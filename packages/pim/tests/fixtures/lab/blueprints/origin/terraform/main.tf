terraform {
  required_providers {
    terraform = { source = "terraform.io/builtin/terraform" }
  }
}

variable "name" {
  type = string
}

variable "secret" {
  type      = string
  sensitive = true
  default   = null
}

resource "terraform_data" "this" {
  input = var.name
}

output "host" {
  value = "${terraform_data.this.output}.example.test"
}
