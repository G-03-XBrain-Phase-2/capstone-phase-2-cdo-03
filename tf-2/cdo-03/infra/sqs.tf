# ==============================================================================
# HÀNG ĐỢI SQS (AUDIT & ROLLBACK)
# ==============================================================================

# 1. DLQ cho Audit Queue
resource "aws_sqs_queue" "audit_dlq" {
  name                      = "finops-watch-detect-dlq"
  kms_master_key_id         = aws_kms_key.finops_key.id
  message_retention_seconds = 1209600 # 14 ngày

  tags = {
    Name = "finops-watch-detect-dlq"
  }
}

# 2. Audit Queue (Bản tin cảnh báo/SOC2 gửi đi)
resource "aws_sqs_queue" "audit" {
  name                      = "finops-watch-audit"
  kms_master_key_id         = aws_kms_key.finops_key.id
  message_retention_seconds = 86400 # 1 ngày
  visibility_timeout_seconds = 30

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.audit_dlq.arn
    maxReceiveCount     = 3
  })

  tags = {
    Name        = "finops-watch-audit"
    Description = "Hang doi de chuyen tiep cac canh bao bat thuong den Lambda alert-processor (Slack)"
  }
}

# 3. DLQ cho Rollback Queue
resource "aws_sqs_queue" "rollback_dlq" {
  name                      = "finops-watch-rollback-dlq"
  kms_master_key_id         = aws_kms_key.finops_key.id
  message_retention_seconds = 1209600 # 14 ngày

  tags = {
    Name = "finops-watch-rollback-dlq"
  }
}

# 4. Rollback Queue (Nhận phản hồi từ Slack/SRE)
resource "aws_sqs_queue" "rollback" {
  name                      = "finops-watch-rollback"
  kms_master_key_id         = aws_kms_key.finops_key.id
  message_retention_seconds = 86400 # 1 ngày
  visibility_timeout_seconds = 30

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.rollback_dlq.arn
    maxReceiveCount     = 3
  })

  tags = {
    Name        = "finops-watch-rollback"
    Description = "Hang doi de nhan cac su kien phan hoi hoan tac tu cac hanh dong tren Slack"
  }
}

# 5. SQS Policy cho phép các Lambda và dịch vụ gửi/nhận tin nhắn
resource "aws_sqs_queue_policy" "audit_policy" {
  queue_url = aws_sqs_queue.audit.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowLambdaAccess"
        Effect = "Allow"
        Principal = {
          AWS = "*" # Han che qua IAM Role cu the trong thuc te
        }
        Action = [
          "sqs:SendMessage",
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage"
        ]
        Resource = aws_sqs_queue.audit.arn
      }
    ]
  })
}

resource "aws_sqs_queue_policy" "rollback_policy" {
  queue_url = aws_sqs_queue.rollback.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowLambdaAccess"
        Effect = "Allow"
        Principal = {
          AWS = "*" # Han che qua IAM Role cu the trong thuc te
        }
        Action = [
          "sqs:SendMessage",
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage"
        ]
        Resource = aws_sqs_queue.rollback.arn
      }
    ]
  })
}
