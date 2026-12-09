# privatelink_provider.tf — 제공자: 대상 그룹, 내부 NLB, 리스너, Endpoint Service (9.1~9.3절 콘솔 단계)

resource "aws_lb_target_group" "web" {
  name                 = "${split("-", var.project_name)[0]}-ch11-tg"
  port                 = var.service_port
  protocol             = "TCP"
  target_type          = "instance"
  vpc_id               = aws_vpc.provider.id
  deregistration_delay = 10

  health_check {
    protocol            = "TCP"
    port                = "traffic-port"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }

  tags = { Name = "${local.name_prefix}-tg" }
}

resource "aws_lb_target_group_attachment" "web" {
  for_each = aws_instance.web

  target_group_arn = aws_lb_target_group.web.arn
  target_id        = each.value.id
  port             = var.service_port
}

resource "aws_lb" "web" {
  name               = "${split("-", var.project_name)[0]}-ch11-nlb"
  load_balancer_type = "network"
  internal           = true
  subnets            = [for s in aws_subnet.provider_private : s.id]
  security_groups    = [aws_security_group.nlb.id]

  enforce_security_group_inbound_rules_on_private_link_traffic = "on"
  enable_cross_zone_load_balancing                             = true

  tags = { Name = "${local.name_prefix}-nlb" }
}

resource "aws_lb_listener" "web" {
  load_balancer_arn = aws_lb.web.arn
  port              = var.service_port
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}

resource "aws_vpc_endpoint_service" "web" {
  acceptance_required        = true
  network_load_balancer_arns = [aws_lb.web.arn]
  supported_ip_address_types = ["ipv4"]
  tags                       = { Name = "${local.name_prefix}-endpoint-service" }
}

# 이 서비스를 찾고 연결 요청할 수 있는 주체. 실습은 같은 계정이다.
resource "aws_vpc_endpoint_service_allowed_principal" "same_account" {
  vpc_endpoint_service_id = aws_vpc_endpoint_service.web.id
  principal_arn           = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
}
