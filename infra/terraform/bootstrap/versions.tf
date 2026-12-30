# One-time setup, applied locally. Its state stays on your machine (see infra/README.md).
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "invoice-platform"
      ManagedBy = "terraform"
      Layer     = "bootstrap"
    }
  }
}
