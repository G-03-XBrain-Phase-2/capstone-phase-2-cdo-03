variable "aws_region" {
  description = "Vùng AWS (Region) để triển khai tất cả các tài nguyên"
  type        = string
  default     = "ap-southeast-1"
}

variable "environment" {
  description = "Môi trường triển khai (ví dụ: sandbox, dev, staging, prod)"
  type        = string
  default     = "sandbox"
}

variable "account_id" {
  description = "AWS Account ID của tài khoản Hub (CDO)"
  type        = string
}

variable "spoke_account_id" {
  description = "AWS Account ID của tài khoản Spoke (chứa tài nguyên EC2 thực tế)"
  type        = string
  default     = "945125812908"
}

variable "vpc_cidr" {
  description = "Dải IP CIDR block cho VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "private_subnet_cidrs" {
  description = "Danh sách các dải CIDR cho private subnets"
  type        = list(string)
  default     = ["10.0.10.0/24", "10.0.11.0/24"]
}

variable "availability_zones" {
  description = "Danh sách các Availability Zone trong vùng"
  type        = list(string)
  default     = ["ap-southeast-1a", "ap-southeast-1b"]
}

variable "remediation_role_name" {
  description = "Tên IAM Role ở tài khoản Spoke để assume nhằm thực hiện can thiệp chéo tài khoản"
  type        = string
  default     = "containment-executor-role"
}

variable "ai_engine_image_uri" {
  description = "Đường dẫn URI đầy đủ của ECR Docker Image cho ECS Task AI Engine (được push bởi CI/CD)"
  type        = string
  default     = ""
}
