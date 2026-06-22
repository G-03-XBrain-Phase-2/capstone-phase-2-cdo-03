# Configuration for Terraform Providers and AWS Client Settings

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  # Default tags applied to all resources to enforce FinOps best practices
  default_tags {
    tags = {
      Project     = "FinOps-Watch"
      Environment = var.environment
      ManagedBy   = "Terraform"
      TaskForce   = "TF-2"
      CDOGroup    = "cdo-03"
    }
  }
}
