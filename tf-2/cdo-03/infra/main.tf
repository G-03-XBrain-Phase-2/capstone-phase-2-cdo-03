# ==============================================================================
# BASE INFRASTRUCTURE: VPC, SUBNETS, AND ROUTING
# ==============================================================================

# 1. VPC Definition
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "${var.environment}-finops"
  }
}

# 2. Private Subnets (For Lambdas, ECS Tasks, Datastores, Athena integration)
resource "aws_subnet" "private" {
  count             = length(var.private_subnet_cidrs)
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.private_subnet_cidrs[count.index]
  availability_zone = var.availability_zones[count.index]

  tags = {
    Name = "${var.environment}-finops-private-${var.availability_zones[count.index]}"
    Tier = "Private"
  }
}

# Route Table for Private Subnets (VPC hoan toan private, khong co NAT Gateway)
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.environment}-finops-private-rt"
  }
}

resource "aws_route_table_association" "private" {
  count          = length(var.private_subnet_cidrs)
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}
