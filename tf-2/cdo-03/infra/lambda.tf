# ==============================================================================
# CÁC HÀM AWS LAMBDA VÀ TRÌNH KÍCH HOẠT (FUNCTIONS & TRIGGERS)
# ==============================================================================

# ── 1. Lambda batch-orchestrator (VPC-only) ───────────────────────────────────
#    - Đặt trong Private Subnets, giao tiếp Fargate/DynamoDB/S3 qua VPC Endpoints
resource "aws_cloudwatch_log_group" "lambda_orchestrator" {
  name              = "/aws/lambda/finops-batch-trigger"
  retention_in_days = 7
}

resource "aws_lambda_function" "batch_orchestrator" {
  function_name = "finops-batch-trigger"
  role          = aws_iam_role.lambda_orchestrator.arn
  handler       = "lambda_function.lambda_handler"
  runtime       = "python3.11"
  timeout       = 300
  memory_size   = 512

  # Gói zip giả định cho lần triển khai đầu tiên (sẽ được cập nhật bởi CI/CD)
  filename         = "${path.module}/dummy_lambda.zip"
  source_code_hash = fileexists("${path.module}/dummy_lambda.zip") ? filebase64sha256("${path.module}/dummy_lambda.zip") : null

  vpc_config {
    subnet_ids         = aws_subnet.private[*].id
    security_group_ids = [aws_security_group.lambda_orchestrator.id]
  }

  environment {
    variables = {
      PLATFORM_TABLE_NAME      = aws_dynamodb_table.cdo_platform.name
      FEATURE_STORE_TABLE_NAME = aws_dynamodb_table.feature_store.name
      IDEMPOTENCY_TABLE        = aws_dynamodb_table.idempotency.name
      AI_ENGINE_URL            = "http://ai-engine.cdo-03.tf-2.internal:8080"
      SQS_AUDIT_URL            = aws_sqs_queue.audit.url
      SQS_ROLLBACK_URL         = aws_sqs_queue.rollback.url
      ATHENA_QUERY_RESULTS_S3  = "s3://${aws_s3_bucket.telemetry.bucket}/athena-query-result/"
      REMEDIATION_ROLE_NAME    = var.remediation_role_name
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.lambda_orchestrator
  ]
}

# ── 2. Lambda alert-processor (Non-VPC) ──────────────────────────────────────
#    - Đọc tin nhắn từ SQS_AUDIT và đẩy thông báo sang Slack Webhooks
resource "aws_cloudwatch_log_group" "lambda_alert" {
  name              = "/aws/lambda/finops-alert-processor"
  retention_in_days = 7
}

resource "aws_lambda_function" "alert_processor" {
  function_name = "finops-alert-processor"
  role          = aws_iam_role.alert_processor.arn
  handler       = "lambda_function.lambda_handler"
  runtime       = "python3.11"
  timeout       = 30
  memory_size   = 128

  # Gói zip giả định cho lần triển khai đầu tiên
  filename         = "${path.module}/dummy_lambda.zip"
  source_code_hash = fileexists("${path.module}/dummy_lambda.zip") ? filebase64sha256("${path.module}/dummy_lambda.zip") : null

  environment {
    variables = {
      SLACK_WEBHOOK_SECRET_ARN = aws_secretsmanager_secret.slack_webhooks.arn
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.lambda_alert
  ]
}

# ── 3. SQS Trigger cho Lambda alert-processor ─────────────────────────────────
resource "aws_lambda_event_source_mapping" "sqs_alert_trigger" {
  event_source_arn = aws_sqs_queue.audit.arn
  function_name    = aws_lambda_function.alert_processor.arn
  batch_size       = 10
  enabled          = true
}
