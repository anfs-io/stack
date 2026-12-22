terraform {
  required_providers {
    terraform = { source = "terraform.io/builtin/terraform" }
  }
}

variable "to" {
  type = string
}

resource "terraform_data" "this" {
  input = var.to
}

output "points_to" {
  value = terraform_data.this.output
}
