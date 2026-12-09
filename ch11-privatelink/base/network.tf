# network.tf — 소비자 VPC와 제공자 VPC (서로 연결하지 않는다)

# ---------- 소비자 VPC 10.50.0.0/16 ----------
resource "aws_vpc" "consumer" {
  cidr_block           = var.consumer_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name_prefix}-consumer-vpc" }
}

resource "aws_internet_gateway" "consumer" {
  vpc_id = aws_vpc.consumer.id
  tags   = { Name = "${local.name_prefix}-consumer-igw" }
}

resource "aws_subnet" "consumer_public" {
  vpc_id                  = aws_vpc.consumer.id
  cidr_block              = cidrsubnet(var.consumer_vpc_cidr, 8, 0) # 10.50.0.0/24
  availability_zone       = var.azs["a"]
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name_prefix}-consumer-public-a" }
}

resource "aws_subnet" "consumer_endpoint" {
  for_each = local.consumer_endpoint_subnets

  vpc_id            = aws_vpc.consumer.id
  cidr_block        = each.value
  availability_zone = var.azs[each.key]
  tags              = { Name = "${local.name_prefix}-consumer-endpoint-${each.key}" }
}

resource "aws_route_table" "consumer_public" {
  vpc_id = aws_vpc.consumer.id
  tags   = { Name = "${local.name_prefix}-consumer-public-rt" }
}

resource "aws_route" "consumer_internet" {
  route_table_id         = aws_route_table.consumer_public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.consumer.id
}

resource "aws_route_table_association" "consumer_public" {
  subnet_id      = aws_subnet.consumer_public.id
  route_table_id = aws_route_table.consumer_public.id
}

# ---------- 제공자 VPC 10.60.0.0/16 ----------
resource "aws_vpc" "provider" {
  cidr_block           = var.provider_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name_prefix}-provider-vpc" }
}

resource "aws_internet_gateway" "provider" {
  vpc_id = aws_vpc.provider.id
  tags   = { Name = "${local.name_prefix}-provider-igw" }
}

resource "aws_subnet" "provider_public" {
  vpc_id                  = aws_vpc.provider.id
  cidr_block              = cidrsubnet(var.provider_vpc_cidr, 8, 0) # 10.60.0.0/24
  availability_zone       = var.azs["a"]
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name_prefix}-provider-public-a" }
}

resource "aws_subnet" "provider_private" {
  for_each = local.provider_private_subnets

  vpc_id            = aws_vpc.provider.id
  cidr_block        = each.value
  availability_zone = var.azs[each.key]
  tags              = { Name = "${local.name_prefix}-provider-private-${each.key}" }
}

resource "aws_route_table" "provider_public" {
  vpc_id = aws_vpc.provider.id
  tags   = { Name = "${local.name_prefix}-provider-public-rt" }
}

resource "aws_route" "provider_internet" {
  route_table_id         = aws_route_table.provider_public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.provider.id
}

resource "aws_route_table_association" "provider_public" {
  subnet_id      = aws_subnet.provider_public.id
  route_table_id = aws_route_table.provider_public.id
}

# 사설 서브넷(엔드포인트·웹 서버·NLB)은 기본(main) 라우팅 테이블의 local 경로만 쓴다. 인터넷 출구가 없다.
