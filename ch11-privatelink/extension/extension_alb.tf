# extension_alb.tf — 인터넷용 ALB, 대상 그룹 2개, 리스너 2개, 정적 경로 규칙(규칙 2)

resource "aws_lb" "site" {
  name               = "${local.owner}-ch11-alb"
  load_balancer_type = "application"
  internal           = false
  subnets            = [aws_subnet.consumer_public.id, aws_subnet.consumer_public_c.id]
  security_groups    = [aws_security_group.alb.id]
  tags               = { Name = "${local.name_prefix}-alb" }
}

# ---------- TG-api: 대상 = PrivateLink 엔드포인트 ENI IP ----------
resource "aws_lb_target_group" "api" {
  name        = "${local.owner}-ch11-tg-api"
  target_type = "ip"
  protocol    = "HTTP"
  port        = var.service_port
  vpc_id      = aws_vpc.consumer.id

  health_check {
    protocol = "HTTP"
    path     = "/"
    matcher  = "200"
    interval = 15
  }

  tags = { Name = "${local.name_prefix}-tg-api" }
}

resource "aws_lb_target_group_attachment" "api" {
  for_each = data.aws_network_interface.privatelink_endpoint

  target_group_arn = aws_lb_target_group.api.arn
  target_id        = each.value.private_ip
  port             = var.service_port
}

# ---------- TG-static: 대상 = S3 Interface Endpoint ENI IP ----------
resource "aws_lb_target_group" "static" {
  name        = "${local.owner}-ch11-tg-static"
  target_type = "ip"
  protocol    = "HTTP"
  port        = 80
  vpc_id      = aws_vpc.consumer.id

  # 상태 검사 요청에는 Host 변환이 적용되지 않아 S3가 정상 응답(200)을 주지 않는다.
  # 응답이 오기만 하면 연결된 것으로 보도록 200-499를 성공으로 둔다(연결 확인용).
  health_check {
    protocol = "HTTP"
    path     = "/"
    matcher  = "200-499"
    interval = 15
  }

  tags = { Name = "${local.name_prefix}-tg-static" }
}

resource "aws_lb_target_group_attachment" "static" {
  for_each = data.aws_network_interface.s3_endpoint

  target_group_arn = aws_lb_target_group.static.arn
  target_id        = each.value.private_ip
  port             = 80
}

# ---------- 리스너 ----------
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.site.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      protocol    = "HTTPS"
      port        = "443"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.site.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.www.certificate_arn

  # 기본 규칙: 어떤 규칙에도 맞지 않으면 404. 기본 규칙에는 조건·변환을 둘 수 없다.
  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }
}

# ---------- 규칙 2: 정적 경로 → S3 (규칙 1 JWT 검증은 19절에서 콘솔로 만든다) ----------
resource "aws_lb_listener_rule" "static" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 20

  condition {
    host_header {
      values = [local.site_host]
    }
  }

  condition {
    path_pattern {
      values = ["/*"]
    }
  }

  # S3는 Host 헤더로 버킷을 찾는다. 사용자 도메인을 버킷 이름으로 바꾼다.
  transform {
    type = "host-header-rewrite"
    host_header_rewrite_config {
      rewrite {
        regex   = "^.*$"
        replace = local.site_bucket
      }
    }
  }

  # S3 REST 엔드포인트는 "/"에 index.html을 주지 않는다. 루트만 /index.html로 바꾼다.
  transform {
    type = "url-rewrite"
    url_rewrite_config {
      rewrite {
        regex   = "^/$"
        replace = "/index.html"
      }
    }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.static.arn
  }

  tags = { Name = "${local.name_prefix}-rule-static" }
}
