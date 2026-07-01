# ==============================================================================
# SECRETS MANAGER (LƯU TRỮ SLACK WEBHOOKS BẢO MẬT)
# ==============================================================================

# 1. AWS Secrets Manager Secret
resource "aws_secretsmanager_secret" "slack_webhooks" {
  name                    = "tf-2/slack-webhook/${var.environment}"
  description             = "Cac duong dan Slack Webhook cho kenh Engineers va Finance"
  kms_key_id              = aws_kms_key.finops_key.key_id
  recovery_window_in_days = 7

  tags = {
    Name        = "tf-2/slack-webhook/${var.environment}"
    Description = "Secret duoc ma hoa luu tru Slack Webhooks"
  }
}

# 2. Secret Version (Các giá trị giữ chỗ, sẽ được điền an toàn qua Console / CLI)
resource "aws_secretsmanager_secret_version" "slack_webhooks_placeholder" {
  secret_id = aws_secretsmanager_secret.slack_webhooks.id
  secret_string = jsonencode({
    SLACK_WEBHOOK_ENGINEER = "https://hooks.slack.com/services/PLACEHOLDER/ENG_HOOK"
    SLACK_WEBHOOK_FINANCE  = "https://hooks.slack.com/services/PLACEHOLDER/FIN_HOOK"
  })

  # Ngăn chặn việc ghi đè giá trị thật được cập nhật thủ công sau đó khi re-run terraform apply
  lifecycle {
    ignore_changes = [secret_string]
  }
}
