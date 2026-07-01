# ==============================================================================
# CỔNG PHẢN HỒI API GATEWAY CHO SLACK CALLBACK ACTIONS (APPROVE/ROLLBACK)
# ==============================================================================

# 1. HTTP API Gateway (đơn giản, chi phí thấp hơn REST API)
resource "aws_apigatewayv2_api" "slack_api" {
  name          = "${var.environment}-finops-slack-api"
  protocol_type = "HTTP"
  description   = "Cong API Gateway nhan phan hoi tuong tac tu Slack (Approve/Rollback)"
}

# 2. Stage mặc định cho API Gateway
resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.slack_api.id
  name        = "$default"
  auto_deploy = true
}

# 3. Tích hợp liên kết (Integration) đến Lambda orchestrator để xử lý logic
resource "aws_apigatewayv2_integration" "lambda_integration" {
  api_id                 = aws_apigatewayv2_api.slack_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.batch_orchestrator.invoke_arn # Dùng orchestrator để xử lý actions hoặc alert-processor tùy handler
  payload_format_version = "2.0"
}

# 4. Route POST /slack/actions nhận request từ các nút Slack
resource "aws_apigatewayv2_route" "slack_actions" {
  api_id    = aws_apigatewayv2_api.slack_api.id
  route_key = "POST /slack/actions"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

# 5. Cấp quyền (Permission) cho API Gateway invoke Lambda
resource "aws_lambda_permission" "apigw_lambda" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.batch_orchestrator.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.slack_api.execution_arn}/*/*/slack/actions"
}
