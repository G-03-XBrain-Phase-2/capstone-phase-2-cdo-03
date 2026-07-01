# ==============================================================================
# VPC ENDPOINTS (ĐIỂM CUỐI KẾT NỐI VỰC BỘ - INTERFACE & GATEWAY)
# ==============================================================================

# 1. Gateway Endpoint cho Amazon S3
#    - Lưu lượng truy cập S3 không đi qua internet hoặc NAT Gateway
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]

  tags = {
    Name = "${var.environment}-finops-vpce-s3"
  }
}

# 2. Gateway Endpoint cho Amazon DynamoDB
#    - Lưu lượng truy cập DynamoDB không đi qua internet hoặc NAT Gateway
resource "aws_vpc_endpoint" "dynamodb" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.dynamodb"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]

  tags = {
    Name = "${var.environment}-finops-vpce-dynamodb"
  }
}

# 3. Interface Endpoints (STS, EC2, CloudWatch Logs, Athena, Bedrock Runtime, SQS, ECR)
#    - Đặt trong private subnets với Security Group chuyên dụng để kết nối nội bộ an toàn
#    - Đã lược bỏ các endpoint không cần thiết để tối ưu chi phí (Secrets Manager, Bedrock Control Plane, ECS Agent)
locals {
  interface_services = {
    sts             = "sts"
    ec2             = "ec2"
    logs            = "logs"
    athena          = "athena"
    bedrock_runtime = "bedrock-runtime"
    sqs             = "sqs"
    ecr_api         = "ecr.api"
    ecr_dkr         = "ecr.dkr"
  }
}

resource "aws_vpc_endpoint" "interfaces" {
  for_each            = local.interface_services
  vpc_id              = aws_vpc.main.id
  service_name        = "com.amazonaws.${var.aws_region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = aws_subnet.private[*].id
  security_group_ids  = [aws_security_group.vpc_endpoints.id]
  private_dns_enabled = true

  tags = {
    Name = "${var.environment}-finops-vpce-${replace(each.key, "_", "-")}"
  }
}
