# ==============================================================================
# NHÓM BẢO MẬT (SECURITY GROUPS)
# ==============================================================================

# 1. Security Group cho Lambda batch-orchestrator (VPC-only Lambda)
#    - Cho phép tất cả outbound để reach VPC Endpoints và CloudMap DNS
#    - Không cần inbound vì Lambda không nhận kết nối từ ngoài vào
resource "aws_security_group" "lambda_orchestrator" {
  name        = "${var.environment}-finops-lambda-orchestrator"
  description = "Nhom bao mat cho Lambda batch-orchestrator (chay trong VPC)"
  vpc_id      = aws_vpc.main.id

  egress {
    description = "Cho phep tat ca traffic outbound den cac VPC Endpoints va dich vu noi bo"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.environment}-finops-lambda-orchestrator-sg"
  }
}

# 2. Security Group cho ECS Fargate tasks (AI Engine + Fargate AI)
#    - Inbound port 8080 từ Lambda orchestrator (HTTP API)
#    - Outbound tất cả để reach DynamoDB, S3, Bedrock qua VPC Endpoints
resource "aws_security_group" "ecs_fargate" {
  name        = "tf-2-ai-engine-sg"
  description = "Nhom bao mat cho cac task ECS Fargate (AI Engine)"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "Cho phep nhan HTTP tu Lambda orchestrator"
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.lambda_orchestrator.id]
  }

  egress {
    description = "Cho phep tat ca traffic outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "tf-2-ai-engine-sg"
  }
}

# 3. Security Group cho VPC Interface Endpoints
#    - Inbound port 443 từ mọi tài nguyên trong VPC (Lambda, ECS)
resource "aws_security_group" "vpc_endpoints" {
  name        = "${var.environment}-finops-vpc-endpoints"
  description = "Nhom bao mat cho VPC Interface Endpoints (truy cap HTTPS)"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Cho phep HTTPS tu pham vi VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.environment}-finops-vpce-sg"
  }
}
