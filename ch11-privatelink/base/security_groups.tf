# security_groups.tf — 보안 그룹 5개와 규칙 10개 (콘솔 실습에서는 이 보안 그룹을 골라 쓴다)

# ---------- 제공자: 관리용 EC2 ----------
resource "aws_security_group" "provider_admin" {
  name        = "${local.name_prefix}-provider-admin-sg"
  description = "Provider admin host"
  vpc_id      = aws_vpc.provider.id
  tags        = { Name = "${local.name_prefix}-provider-admin-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "provider_admin_ssh" {
  security_group_id = aws_security_group.provider_admin.id
  cidr_ipv4         = var.admin_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  description       = "SSH from admin terminal"
}

resource "aws_vpc_security_group_egress_rule" "provider_admin_all" {
  security_group_id = aws_security_group.provider_admin.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------- 제공자: NLB ----------
resource "aws_security_group" "nlb" {
  name        = "${local.name_prefix}-nlb-sg"
  description = "Provider internal NLB"
  vpc_id      = aws_vpc.provider.id
  tags        = { Name = "${local.name_prefix}-nlb-sg" }
}

# PrivateLink 트래픽에 인바운드 규칙을 적용하면 출발지는 엔드포인트 ENI가 아니라 소비자 클라이언트의 사설 IP다.
resource "aws_vpc_security_group_ingress_rule" "nlb_from_consumer" {
  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = var.consumer_vpc_cidr
  ip_protocol       = "tcp"
  from_port         = var.service_port
  to_port           = var.service_port
  description       = "Service port from consumer clients via PrivateLink"
}

# NLB 상태 검사는 NLB 보안 그룹의 아웃바운드 규칙을 따른다.
resource "aws_vpc_security_group_egress_rule" "nlb_to_targets" {
  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = var.provider_vpc_cidr
  ip_protocol       = "tcp"
  from_port         = var.service_port
  to_port           = var.service_port
  description       = "Traffic and health checks to targets"
}

# ---------- 제공자: 웹 서버(대상) ----------
resource "aws_security_group" "web" {
  name        = "${local.name_prefix}-web-sg"
  description = "Provider web targets"
  vpc_id      = aws_vpc.provider.id
  tags        = { Name = "${local.name_prefix}-web-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "web_from_nlb" {
  security_group_id            = aws_security_group.web.id
  referenced_security_group_id = aws_security_group.nlb.id
  ip_protocol                  = "tcp"
  from_port                    = var.service_port
  to_port                      = var.service_port
  description                  = "Traffic and health checks from NLB"
}

resource "aws_vpc_security_group_ingress_rule" "web_ssh_from_admin" {
  security_group_id            = aws_security_group.web.id
  referenced_security_group_id = aws_security_group.provider_admin.id
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  description                  = "SSH from provider admin host"
}

resource "aws_vpc_security_group_egress_rule" "web_all" {
  security_group_id = aws_security_group.web.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------- 소비자: Client ----------
resource "aws_security_group" "client" {
  name        = "${local.name_prefix}-client-sg"
  description = "Consumer client"
  vpc_id      = aws_vpc.consumer.id
  tags        = { Name = "${local.name_prefix}-client-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "client_ssh" {
  security_group_id = aws_security_group.client.id
  cidr_ipv4         = var.admin_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  description       = "SSH from admin terminal"
}

resource "aws_vpc_security_group_egress_rule" "client_all" {
  security_group_id = aws_security_group.client.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------- 소비자: Interface Endpoint ----------
resource "aws_security_group" "endpoint" {
  name        = "${local.name_prefix}-endpoint-sg"
  description = "Interface endpoint ENIs"
  vpc_id      = aws_vpc.consumer.id
  tags        = { Name = "${local.name_prefix}-endpoint-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "endpoint_from_client" {
  security_group_id            = aws_security_group.endpoint.id
  referenced_security_group_id = aws_security_group.client.id
  ip_protocol                  = "tcp"
  from_port                    = var.service_port
  to_port                      = var.service_port
  description                  = "Service port from consumer client"
}
