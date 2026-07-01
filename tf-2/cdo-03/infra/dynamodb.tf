# ==============================================================================
# CÁC BẢNG DYNAMODB (FEATURE STORE, CDO PLATFORM, IDEMPOTENCY)
# ==============================================================================

# 1. finops-feature-store (Đặc trưng hiệu năng & chi phí tài nguyên)
resource "aws_dynamodb_table" "feature_store" {
  name         = "finops-feature-store-${var.environment}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "resource_id"
  range_key    = "date"

  attribute {
    name = "resource_id"
    type = "S"
  }

  attribute {
    name = "date"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.finops_key.arn
  }

  tags = {
    Name        = "finops-feature-store-${var.environment}"
    Description = "FinOps Feature Store luu tru cac dac trung ve chi phi va hieu nang muc tai nguyen"
  }
}

# 2. finops-cdo-platform (Lưu rollback cache, audit trail, configurations)
resource "aws_dynamodb_table" "cdo_platform" {
  name         = "finops-rollback-cache-${var.environment}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "PK"
  range_key    = "SK"

  attribute {
    name = "PK"
    type = "S"
  }

  attribute {
    name = "SK"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.finops_key.arn
  }

  tags = {
    Name        = "finops-rollback-cache-${var.environment}"
    Description = "Co so du lieu loi cho FinOps Platform de quan ly locks, rollbacks va metadata"
  }
}

# 3. finops-idempotency (Chống trùng lặp yêu cầu gọi từ Lambda sang AI Engine)
resource "aws_dynamodb_table" "idempotency" {
  name         = "finops-idempotency-${var.environment}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "idempotency_key"

  attribute {
    name = "idempotency_key"
    type = "S"
  }

  ttl {
    attribute_name = "ttl"
    enabled        = true
  }

  point_in_time_recovery {
    enabled = false
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.finops_key.arn
  }

  tags = {
    Name        = "finops-idempotency-${var.environment}"
    Description = "Co so du lieu Idempotency voi TTL cho cac yeu cau goi den AI Engine"
  }
}
