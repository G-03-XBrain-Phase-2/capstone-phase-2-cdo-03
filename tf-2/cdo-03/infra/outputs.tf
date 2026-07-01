# ==============================================================================
# TERRAFORM OUTPUTS (DỮ LIỆU ĐẦU RA HẠ TẦNG)
# ==============================================================================

output "vpc_id" {
  description = "ID của VPC đã được tạo"
  value       = aws_vpc.main.id
}

output "private_subnet_ids" {
  description = "Danh sách các ID của private subnets"
  value       = aws_subnet.private[*].id
}


output "dynamodb_table_feature_store_name" {
  description = "Tên của bảng DynamoDB chứa Đặc trưng hiệu năng (Feature Store)"
  value       = aws_dynamodb_table.feature_store.name
}

output "dynamodb_table_cdo_platform_name" {
  description = "Tên của bảng DynamoDB chứa CDO Platform (locks, rollbacks, metadata)"
  value       = aws_dynamodb_table.cdo_platform.name
}

output "dynamodb_table_idempotency_name" {
  description = "Tên của bảng DynamoDB chứa dữ liệu Idempotency chống trùng lặp"
  value       = aws_dynamodb_table.idempotency.name
}

output "s3_bucket_telemetry_name" {
  description = "Tên của S3 Bucket chứa dữ liệu telemetry và CUR"
  value       = aws_s3_bucket.telemetry.bucket
}

output "sqs_queue_audit_url" {
  description = "Đường dẫn URL của SQS Audit Queue gửi cảnh báo"
  value       = aws_sqs_queue.audit.url
}

output "sqs_queue_rollback_url" {
  description = "Đường dẫn URL của SQS Rollback Queue nhận phản hồi hoàn tác"
  value       = aws_sqs_queue.rollback.url
}

output "ecr_repository_ai_engine_url" {
  description = "Đường dẫn URL ECR Repository của AI Engine"
  value       = aws_ecr_repository.ai_engine.repository_url
}

output "ecs_cluster_name" {
  description = "Tên của ECS Cluster"
  value       = aws_ecs_cluster.main.name
}

output "ecs_service_name" {
  description = "Tên của ECS Service chạy AI Engine"
  value       = aws_ecs_service.ai_service.name
}

output "lambda_batch_orchestrator_arn" {
  description = "ARN của Lambda function batch-orchestrator"
  value       = aws_lambda_function.batch_orchestrator.arn
}

output "lambda_alert_processor_arn" {
  description = "ARN của Lambda function alert-processor"
  value       = aws_lambda_function.alert_processor.arn
}

output "api_gateway_endpoint" {
  description = "Đường dẫn Endpoint gọi của HTTP API Gateway cho Slack Actions"
  value       = aws_apigatewayv2_stage.default.invoke_url
}

output "cloudmap_namespace_name" {
  description = "Tên của CloudMap Private DNS Namespace"
  value       = aws_service_discovery_private_dns_namespace.main.name
}
