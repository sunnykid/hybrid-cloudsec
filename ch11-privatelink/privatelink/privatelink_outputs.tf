# privatelink_outputs.tf — PrivateLink 구성 출력값
output "nlb_arn" {
  value = aws_lb.web.arn
}

output "target_group_arn" {
  value = aws_lb_target_group.web.arn
}

output "endpoint_service_id" {
  value = aws_vpc_endpoint_service.web.id
}

output "endpoint_service_name" {
  value = aws_vpc_endpoint_service.web.service_name
}

output "endpoint_id" {
  value = aws_vpc_endpoint.web.id
}

output "endpoint_dns_name" {
  description = "엔드포인트 리전 DNS 이름"
  value       = aws_vpc_endpoint.web.dns_entry[0].dns_name
}

output "service_fqdn" {
  description = "Private Hosted Zone의 서비스 이름"
  value       = aws_route53_record.web.fqdn
}

output "endpoint_state" {
  description = "엔드포인트 연결 상태(계산된 속성, 읽기 전용)"
  value       = aws_vpc_endpoint.web.state
}
