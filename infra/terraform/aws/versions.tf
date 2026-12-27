terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  # Partial config: bucket and region are passed with -backend-config (see infra/README.md).
  backend "s3" {
    key          = "aws/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "invoice-platform"
      ManagedBy = "terraform"
      Layer     = "aws"
    }
  }
}
