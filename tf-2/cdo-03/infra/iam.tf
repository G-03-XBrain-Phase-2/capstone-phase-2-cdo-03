# ==============================================================================
# CÁC IAM ROLE VÀ POLICY (HUB ACCOUNT)
# ==============================================================================

# ── 1. Execution Role cho Lambda batch-orchestrator ───────────────────────────
resource "aws_iam_role" "lambda_orchestrator" {
  name = "batch-orchestrator-role-tf"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name = "batch-orchestrator-role"
  }
}

resource "aws_iam_role_policy" "lambda_orchestrator" {
  name = "finops-batch-orchestrator-policy"
  role = aws_iam_role.lambda_orchestrator.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "DynamoDBAccess"
        Effect   = "Allow"
        Action   = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:Scan",
          "dynamodb:Query",
          "dynamodb:BatchGetItem",
          "dynamodb:BatchWriteItem"
        ]
        Resource = [
          aws_dynamodb_table.cdo_platform.arn,
          aws_dynamodb_table.feature_store.arn,
          aws_dynamodb_table.idempotency.arn
        ]
      },
      {
        Sid      = "S3Access"
        Effect   = "Allow"
        Action   = [
          "s3:GetBucketLocation",
          "s3:GetObject",
          "s3:PutObject",
          "s3:ListBucket"
        ]
        Resource = [
          aws_s3_bucket.telemetry.arn,
          "${aws_s3_bucket.telemetry.arn}/*"
        ]
      },
      {
        Sid      = "AthenaAccess"
        Effect   = "Allow"
        Action   = [
          "athena:StartQueryExecution",
          "athena:GetQueryExecution",
          "athena:GetQueryResults"
        ]
        Resource = "*"
      },
      {
        Sid      = "GlueAccessForAthena"
        Effect   = "Allow"
        Action   = [
          "glue:GetDatabase",
          "glue:GetTable",
          "glue:GetPartitions"
        ]
        Resource = "*"
      },
      {
        Sid      = "SQSAccess"
        Effect   = "Allow"
        Action   = [
          "sqs:SendMessage",
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage"
        ]
        Resource = [
          aws_sqs_queue.audit.arn,
          aws_sqs_queue.rollback.arn
        ]
      },
      {
        Sid      = "VPCAccess"
        Effect   = "Allow"
        Action   = [
          "ec2:CreateNetworkInterface",
          "ec2:DescribeNetworkInterfaces",
          "ec2:DeleteNetworkInterface"
        ]
        Resource = "*"
      },
      {
        Sid      = "KMSAccess"
        Effect   = "Allow"
        Action   = [
          "kms:Decrypt",
          "kms:GenerateDataKey*"
        ]
        Resource = aws_kms_key.finops_key.arn
      },
      {
        Sid      = "CrossAccountAssumeRoleWithTag"
        Effect   = "Allow"
        Action   = [
          "sts:AssumeRole",
          "sts:TagSession"
        ]
        Resource = "arn:aws:iam::${var.spoke_account_id}:role/${var.remediation_role_name}"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_orchestrator_basic" {
  role       = aws_iam_role.lambda_orchestrator.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# ── 2. Execution Role cho Lambda alert-processor (Slack integration) ───────────
resource "aws_iam_role" "alert_processor" {
  name = "alert-processor-role-tf"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "alert_processor" {
  name = "finops-alert-processor-policy"
  role = aws_iam_role.alert_processor.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "SQSAccess"
        Effect   = "Allow"
        Action   = [
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:GetQueueAttributes"
        ]
        Resource = aws_sqs_queue.audit.arn
      },
      {
        Sid      = "SecretsManagerAccess"
        Effect   = "Allow"
        Action   = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = aws_secretsmanager_secret.slack_webhooks.arn
      },
      {
        Sid      = "KMSAccess"
        Effect   = "Allow"
        Action   = [
          "kms:Decrypt"
        ]
        Resource = aws_kms_key.finops_key.arn
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "alert_processor_basic" {
  role       = aws_iam_role.alert_processor.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# ── 3. Execution Role cho ECS Task Execution (Pull ECR, CloudWatch Logs) ────────
resource "aws_iam_role" "ecs_execution" {
  name = "ecs-execution-role-tf"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_execution" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# ── 4. Task Role cho ECS Task (AI Engine runtime permissions) ──────────────────
resource "aws_iam_role" "ecs_task" {
  name = "ecs-task-role-tf"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "ecs_task" {
  name = "finops-ecs-task-policy"
  role = aws_iam_role.ecs_task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "DynamoDBAccess"
        Effect   = "Allow"
        Action   = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:UpdateItem"
        ]
        Resource = [
          aws_dynamodb_table.cdo_platform.arn,
          aws_dynamodb_table.idempotency.arn
        ]
      },
      {
        Sid      = "BedrockAccess"
        Effect   = "Allow"
        Action   = [
          "bedrock:InvokeModel"
        ]
        Resource = "*"
      },
      {
        Sid      = "KMSAccess"
        Effect   = "Allow"
        Action   = [
          "kms:Decrypt"
        ]
        Resource = aws_kms_key.finops_key.arn
      }
    ]
  })
}
