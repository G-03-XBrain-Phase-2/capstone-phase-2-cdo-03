# ==============================================================================
# KHÓA QUẢN LÝ BỞI KHÁCH HÀNG KMS (KMS CUSTOMER MANAGED KEY - CMK)
# ==============================================================================

resource "aws_kms_key" "finops_key" {
  description             = "Khoa KMS de ma hoa cac tai nguyen FinOps Watch (S3, SQS, DynamoDB, Secrets Manager)"
  deletion_window_in_days = 7
  enable_key_rotation     = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "Enable IAM User Permissions"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${var.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      },
      {
        Sid    = "Allow S3, DynamoDB, SQS services to use the key"
        Effect = "Allow"
        Principal = {
          Service = [
            "s3.amazonaws.com",
            "dynamodb.amazonaws.com",
            "sqs.amazonaws.com",
            "sns.amazonaws.com",
            "secretsmanager.amazonaws.com"
          ]
        }
        Action = [
          "kms:Decrypt",
          "kms:GenerateDataKey*"
        ]
        Resource = "*"
      }
    ]
  })

  tags = {
    Name = "${var.environment}-finops-kms-key"
  }
}

resource "aws_kms_alias" "finops_key_alias" {
  name          = "alias/finops-watch-key"
  target_key_id = aws_kms_key.finops_key.key_id
}
