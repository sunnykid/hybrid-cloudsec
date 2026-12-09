# privatelink_consumer.tf — 소비자: Interface Endpoint, Private Hosted Zone (9.4·9.6절 콘솔 단계)

resource "aws_vpc_endpoint" "web" {
  vpc_id              = aws_vpc.consumer.id
  service_name        = aws_vpc_endpoint_service.web.service_name
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [for s in aws_subnet.consumer_endpoint : s.id]
  security_group_ids  = [aws_security_group.endpoint.id]
  private_dns_enabled = false
  auto_accept         = false # 연결 수락은 12절에서 제공자 입장으로 직접 한다

  tags = { Name = "${local.name_prefix}-endpoint" }

  depends_on = [aws_vpc_endpoint_service_allowed_principal.same_account]
}

resource "aws_route53_zone" "svc" {
  name = var.phz_name

  vpc {
    vpc_id = aws_vpc.consumer.id
  }

  tags = { Name = "${local.name_prefix}-phz" }
}

resource "aws_route53_record" "web" {
  zone_id = aws_route53_zone.svc.zone_id
  name    = "web.${var.phz_name}"
  type    = "CNAME"
  ttl     = 60
  records = [aws_vpc_endpoint.web.dns_entry[0].dns_name]
}
