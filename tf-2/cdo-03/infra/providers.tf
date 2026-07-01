# Cấu hình cho các Nhà cung cấp dịch vụ (Providers) và Cài đặt Client AWS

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

  # Các tag mặc định gán cho mọi tài nguyên được khởi tạo nhằm tuân thủ FinOps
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
