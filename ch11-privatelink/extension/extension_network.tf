# extension_network.tf — ALB용 퍼블릭 서브넷 2c, 보안 그룹, S3 Interface Endpoint

# ALB는 서로 다른 AZ의 서브넷 2개가 필요하다. 기본 실습의 퍼블릭 서브넷은 2a 하나뿐이다.
resource "aws_subnet" "consumer_public_c" {
  vpc_id                  = aws_vpc.consumer.id
  cidr_block              = cidrsubnet(var.consumer_vpc_cidr, 8, 1) # 10.50.1.0/24
  availability_zone       = var.azs["c"]
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name_prefix}-consumer-public-c" }
}

resource "aws_route_table_association" "consumer_public_c" {
  subnet_id      = aws_subnet.consumer_public_c.id
  route_table_id = aws_route_table.consumer_public.id
}

# ---------- ALB 보안 그룹 ----------
resource "aws_security_group" "alb" {
  name        = "${local.name_prefix}-alb-sg"
  description = "Internet-facing ALB"
  vpc_id      = aws_vpc.consumer.id
  tags        = { Name = "${local.name_prefix}-alb-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  description       = "HTTPS from internet"
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  description       = "HTTP from internet (redirect only)"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_privatelink" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = aws_security_group.endpoint.id
  ip_protocol                  = "tcp"
  from_port                    = var.service_port
  to_port                      = var.service_port
  description                  = "API traffic and health checks to PrivateLink endpoint"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_s3_endpoint" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = aws_security_group.s3_endpoint.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
  description                  = "Static traffic and health checks to S3 endpoint"
}

# 토큰 검증(19절) 때 ALB가 Cognito의 공개 키(JWKS)를 HTTPS로 가져온다.
resource "aws_vpc_security_group_egress_rule" "alb_jwks" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  description       = "JWKS fetch for JWT validation"
}

# 기본 실습의 PrivateLink 엔드포인트 SG에 ALB를 출발지로 추가한다(Client 규칙은 그대로 둔다).
resource "aws_vpc_security_group_ingress_rule" "endpoint_from_alb" {
  security_group_id            = aws_security_group.endpoint.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = var.service_port
  to_port                      = var.service_port
  description                  = "Service port from ALB"
}

# ---------- S3 Interface Endpoint ----------
resource "aws_security_group" "s3_endpoint" {
  name        = "${local.name_prefix}-s3-endpoint-sg"
  description = "S3 interface endpoint ENIs"
  vpc_id      = aws_vpc.consumer.id
  tags        = { Name = "${local.name_prefix}-s3-endpoint-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "s3_endpoint_from_alb" {
  security_group_id            = aws_security_group.s3_endpoint.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
  description                  = "HTTP from ALB only"
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id              = aws_vpc.consumer.id
  service_name        = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [for s in aws_subnet.consumer_endpoint : s.id]
  security_group_ids  = [aws_security_group.s3_endpoint.id]
  private_dns_enabled = false
  tags                = { Name = "${local.name_prefix}-s3-endpoint" }
}

# 엔드포인트 ENI의 사설 IP를 AZ(키 a, c)별로 읽는다. ALB 대상 그룹에 IP 대상으로 등록한다.
data "aws_network_interface" "s3_endpoint" {
  for_each = aws_subnet.consumer_endpoint

  filter {
    name   = "subnet-id"
    values = [each.value.id]
  }
  filter {
    name   = "description"
    values = ["VPC Endpoint Interface ${aws_vpc_endpoint.s3.id}"]
  }
}

data "aws_network_interface" "privatelink_endpoint" {
  for_each = aws_subnet.consumer_endpoint

  filter {
    name   = "subnet-id"
    values = [each.value.id]
  }
  filter {
    name   = "description"
    values = ["VPC Endpoint Interface ${aws_vpc_endpoint.web.id}"]
  }
}
