# ==============================================================================
# BỘ KÍCH HOẠT HÀNG NGÀY EVENTBRIDGE SCHEDULER (EVENTBRIDGE SCHEDULER DAILY TRIGGER)
# ==============================================================================

# 1. IAM Role cho EventBridge Scheduler
resource "aws_iam_role" "scheduler" {
  name = "eventbridge-scheduler-role-tf"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "scheduler.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_policy" "scheduler_invoke_lambda" {
  name        = "scheduler-invoke-lambda-policy"
  description = "Cho phep EventBridge Scheduler kich hoat Lambda batch-orchestrator"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "lambda:InvokeFunction"
        ]
        Resource = aws_lambda_function.batch_orchestrator.arn
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "scheduler_attach" {
  role       = aws_iam_role.scheduler.name
  policy_arn = aws_iam_policy.scheduler_invoke_lambda.arn
}

# 2. EventBridge Schedule (Kích hoạt batch hàng ngày)
#    - Kích hoạt lúc 02:00 UTC (09:00 Việt Nam/Bangkok) hàng ngày
#    - Gửi payload rỗng (mặc định target_date = ngày hôm qua)
resource "aws_scheduler_schedule" "daily_batch" {
  name       = "finops-daily-batch-schedule"
  group_name = "default"

  flexible_time_window {
    mode = "OFF"
  }

  schedule_expression          = "cron(0 2 * * ? *)" # 02:00 AM UTC hàng ngày
  schedule_expression_timezone = "UTC"

  target {
    arn      = aws_lambda_function.batch_orchestrator.arn
    role_arn = aws_iam_role.scheduler.arn
    input    = jsonencode({})
  }
}
