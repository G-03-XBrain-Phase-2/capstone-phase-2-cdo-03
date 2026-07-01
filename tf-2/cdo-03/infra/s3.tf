# ==============================================================================
# S3 BUCKET & CHÍNH SÁCH CHO DỮ LIỆU TELEMETRY VA BILLING
# ==============================================================================

# 1. S3 Bucket chính để lưu dữ liệu telemetry và hóa đơn (Athena, Lambda đọc/ghi)
resource "aws_s3_bucket" "telemetry" {
  bucket        = "company-cdo-${var.account_id}-telemetry"
  force_destroy = false

  tags = {
    Name        = "company-cdo-${var.account_id}-telemetry"
    Description = "Bucket S3 tap trung luu tru cac metrics telemetry va CUR raw logs"
  }
}

# 2. Bật KMS SSE Encryption cho Bucket
resource "aws_s3_bucket_server_side_encryption_configuration" "telemetry" {
  bucket = aws_s3_bucket.telemetry.id

  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.finops_key.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

# 3. Chặn hoàn toàn truy cập public
resource "aws_s3_bucket_public_access_block" "telemetry" {
  bucket = aws_s3_bucket.telemetry.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# 4. Quy tắc Vòng đời Lifecycle (Lưu vết kiểm toán SOC2 tuân thủ >= 90 ngày)
#    - Dữ liệu ở prefix 'cur-raw/' sẽ được chuyển sang Glacier / lưu trữ lạnh sau 90 ngày
resource "aws_s3_bucket_lifecycle_configuration" "telemetry" {
  bucket = aws_s3_bucket.telemetry.id

  rule {
    id     = "soc2-retention-cur-raw"
    status = "Enabled"

    filter {
      prefix = "cur-raw/"
    }

    transition {
      days          = 90
      storage_class = "GLACIER"
    }
  }
}

# 5. Bucket Policy cho phép Billing Reports và BCM Data Exports ghi dữ liệu CUR vào S3
resource "aws_s3_bucket_policy" "telemetry_policy" {
  bucket = aws_s3_bucket.telemetry.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "EnableAWSDataExportsToWriteToS3AndCheckPolicy"
        Effect    = "Allow"
        Principal = {
          Service = [
            "billingreports.amazonaws.com",
            "bcm-data-exports.amazonaws.com"
          ]
        }
        Action    = [
          "s3:PutObject",
          "s3:GetBucketPolicy"
        ]
        Resource = [
          aws_s3_bucket.telemetry.arn,
          "${aws_s3_bucket.telemetry.arn}/*"
        ]
        Condition = {
          StringLike = {
            "aws:SourceArn" = [
              "arn:aws:cur:us-east-1:${var.account_id}:definition/*",
              "arn:aws:bcm-data-exports:us-east-1:${var.account_id}:export/*"
            ]
            "aws:SourceAccount" = var.account_id
          }
        }
      }
    ]
  })
}
