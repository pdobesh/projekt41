terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

# No default_tags: the modules set tags on each resource, so plan-mode tests with a mocked
# provider can check them (tags_all stays unknown in such a plan).
provider "aws" {
  region = var.region
}
