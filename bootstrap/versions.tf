terraform {
  required_version = ">= 1.11.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # No backend block: bootstrap keeps local state on the owner's machine
  # (gitignored). It creates the bucket that infra/ uses for remote state.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project    = var.project_tag
      Component  = "bootstrap"
      ManagedBy  = "terraform"
      Repository = "${var.github_owner}/${var.github_repo}"
    }
  }
}
