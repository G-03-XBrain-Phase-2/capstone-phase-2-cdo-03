# ==============================================================================
# ECS CLUSTER, TASK DEFINITION VÀ SERVICE CHO MOCK AI ENGINE
# ==============================================================================

# 1. ECS Cluster
resource "aws_ecs_cluster" "main" {
  name = "tf-2-aiops-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

# 2. CloudWatch Log Group cho ECS tasks
resource "aws_cloudwatch_log_group" "ecs_ai" {
  name              = "/ecs/finops-mock-ai-task"
  retention_in_days = 7
}

# 3. Task Definition
resource "aws_ecs_task_definition" "ai_task" {
  family                   = "finops-mock-ai-task"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = "1024" # 1vCPU
  memory                   = "2048" # 2 GB
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task.arn

  container_definitions = jsonencode([
    {
      name      = "ai-engine"
      image     = var.ai_engine_image_uri != "" ? var.ai_engine_image_uri : "${aws_ecr_repository.ai_engine.repository_url}:v1.5.0"
      essential = true

      portMappings = [
        {
          containerPort = 8080
          hostPort      = 8080
          protocol      = "tcp"
        }
      ]

      environment = [
        {
          name  = "PORT"
          value = "8080"
        },
        {
          name  = "BEDROCK_REGION"
          value = var.aws_region
        },
        {
          name  = "DYNAMODB_FEATURE_STORE_TABLE"
          value = aws_dynamodb_table.feature_store.name
        },
        {
          name  = "DYNAMODB_TABLE"
          value = aws_dynamodb_table.idempotency.name
        },
        {
          name  = "RCA_MODE"
          value = "bedrock"
        },
        {
          name  = "PLATFORM_TABLE"
          value = aws_dynamodb_table.cdo_platform.name
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.ecs_ai.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "ai-engine"
        }
      }
    }
  ])
}

# 4. ECS Service
resource "aws_ecs_service" "ai_service" {
  name            = "ai-engine"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.ai_task.arn
  desired_count   = 1 # Mac dinh  0 la tat, chi scale len khi chay batch theo lich
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = aws_subnet.private[*].id
    security_groups  = [aws_security_group.ecs_fargate.id]
    assign_public_ip = false
  }

  service_registries {
    registry_arn = aws_service_discovery_service.ai_engine.arn
  }

  # Cho phep deploy ma khong phu thuoc thu tu scale khi CI/CD cap nhat task
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  lifecycle {
    ignore_changes = [desired_count] # Cho phep auto-scaling hoac EventBridge thay doi so task
  }
}

# ── 5. Auto Scaling và Scheduled Scaling (Tối ưu hóa chi phí) ────────────────
resource "aws_appautoscaling_target" "ecs_target" {
  max_capacity       = 1
  min_capacity       = 0
  resource_id        = "service/${aws_ecs_cluster.main.name}/${aws_ecs_service.ai_service.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

# Schedule scale UP lúc 01:55 UTC (trước khi Lambda Batch chạy lúc 02:00)
resource "aws_appautoscaling_scheduled_action" "scale_up" {
  name               = "scale_up_before_batch"
  service_namespace  = aws_appautoscaling_target.ecs_target.service_namespace
  resource_id        = aws_appautoscaling_target.ecs_target.resource_id
  scalable_dimension = aws_appautoscaling_target.ecs_target.scalable_dimension
  schedule           = "cron(55 1 * * ? *)"

  scalable_target_action {
    min_capacity = 1
    max_capacity = 1
  }
}

# Schedule scale DOWN về 0 lúc 03:20 UTC (sau khi Lambda Batch đã kết thúc)
resource "aws_appautoscaling_scheduled_action" "scale_down" {
  name               = "scale_down_after_batch"
  service_namespace  = aws_appautoscaling_target.ecs_target.service_namespace
  resource_id        = aws_appautoscaling_target.ecs_target.resource_id
  scalable_dimension = aws_appautoscaling_target.ecs_target.scalable_dimension
  schedule           = "cron(20 3 * * ? *)"

  scalable_target_action {
    min_capacity = 0
    max_capacity = 0
  }
}
