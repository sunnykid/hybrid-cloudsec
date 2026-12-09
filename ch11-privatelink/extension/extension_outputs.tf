# extension_outputs.tf — 확장 실습 출력값
output "site_url" {
  value = "https://${local.site_host}"
}

output "site_bucket" {
  value = aws_s3_bucket.site.id
}

output "s3_endpoint_id" {
  description = "17절 버킷 정책의 aws:SourceVpce 값"
  value       = aws_vpc_endpoint.s3.id
}

output "alb_arn" {
  value = aws_lb.site.arn
}

output "alb_dns_name" {
  value = aws_lb.site.dns_name
}

output "https_listener_arn" {
  value = aws_lb_listener.https.arn
}

output "tg_api_arn" {
  value = aws_lb_target_group.api.arn
}

output "tg_static_arn" {
  value = aws_lb_target_group.static.arn
}

output "endpoint_ips" {
  description = "ALB 대상 그룹에 등록된 엔드포인트 ENI IP"
  value = {
    privatelink = { for k, n in data.aws_network_interface.privatelink_endpoint : k => n.private_ip }
    s3          = { for k, n in data.aws_network_interface.s3_endpoint : k => n.private_ip }
  }
}
