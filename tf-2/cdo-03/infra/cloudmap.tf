# ==============================================================================
# PHÁT HIỆN DỊCH VỤ NỘI BỘ CLOUD MAP (CLOUD MAP PRIVATE SERVICE DISCOVERY)
# ==============================================================================

# 1. CloudMap Private DNS Namespace
resource "aws_service_discovery_private_dns_namespace" "main" {
  name        = "tf-2.internal"
  description = "Private DNS Namespace de phat hien dich vu cho cac ECS task cua FinOps Watch"
  vpc         = aws_vpc.main.id
}

# 2. Service Registry cho AI Engine (các ecs tasks tự đăng ký địa chỉ IP nội bộ)
resource "aws_service_discovery_service" "ai_engine" {
  name = "ai-engine.cdo-03"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.main.id
    
    dns_records {
      ttl  = 10
      type = "A"
    }

    routing_policy = "MULTIVALUE"
  }

  health_check_custom_config {
    failure_threshold = 1
  }

  tags = {
    Name = "ai-engine-discovery-service"
  }
}
