# ==============================================================================
# BASE INFRASTRUCTURE: VPC, SUBNETS, AND ROUTING
# ==============================================================================

# 1. VPC Definition
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "${var.environment}-finops-vpc"
  }
}

# 2. Internet Gateway (for Public Subnet communication)
resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.environment}-finops-igw"
  }
}

# 3. Public Subnets (For Load Balancers, Bastion, API Gateways)
resource "aws_subnet" "public" {
  count                   = length(var.public_subnet_cidrs)
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[count.index]
  availability_zone       = var.availability_zones[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.environment}-finops-public-${var.availability_zones[count.index]}"
    Tier = "Public"
  }
}

# 4. Private Subnets (For Lambdas, ECS Tasks, Datastores, Athena integration)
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

# 5. NAT Gateway Configuration (FinOps Cost-saving Mode)
# Note: To minimize sandbox cost, we deploy a SINGLE NAT Gateway shared by all private subnets.
# In a high-availability production environment, we would deploy one NAT Gateway per availability zone.
resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "${var.environment}-finops-nat-eip"
  }
}

resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id # Placed in the first public subnet

  tags = {
    Name = "${var.environment}-finops-nat"
  }

  depends_on = [aws_internet_gateway.igw]
}

# 6. Route Tables
# Route Table for Public Subnets (direct route to Internet Gateway)
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "${var.environment}-finops-public-rt"
  }
}

# Route Table for Private Subnets (route through the NAT Gateway)
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = {
    Name = "${var.environment}-finops-private-rt"
  }
}

# 7. Route Table Associations
resource "aws_route_table_association" "public" {
  count          = length(var.public_subnet_cidrs)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "private" {
  count          = length(var.private_subnet_cidrs)
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}
