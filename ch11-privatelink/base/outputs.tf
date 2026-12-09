# outputs.tf — 기본 환경 출력값
output "client_public_ip" {
  description = "소비자 클라이언트 공인 IP"
  value       = aws_instance.client.public_ip
}

output "provider_admin_public_ip" {
  description = "제공자 관리용 EC2 공인 IP"
  value       = aws_instance.provider_admin.public_ip
}

output "web_private_ips" {
  description = "웹 서버 사설 IP"
  value       = { for k, i in aws_instance.web : k => i.private_ip }
}

output "consumer_vpc_id" {
  value = aws_vpc.consumer.id
}

output "provider_vpc_id" {
  value = aws_vpc.provider.id
}

output "console_names" {
  description = "9절 콘솔 실습에서 고르거나 입력할 이름"
  value = {
    provider_vpc      = aws_vpc.provider.tags["Name"]
    provider_subnets  = [for s in aws_subnet.provider_private : s.tags["Name"]]
    web_instances     = [for i in aws_instance.web : i.tags["Name"]]
    nlb_sg            = aws_security_group.nlb.name
    consumer_vpc      = aws_vpc.consumer.tags["Name"]
    endpoint_subnets  = [for s in aws_subnet.consumer_endpoint : s.tags["Name"]]
    endpoint_sg       = aws_security_group.endpoint.name
    target_group_name = "${split("-", var.project_name)[0]}-ch11-tg"
    nlb_name          = "${split("-", var.project_name)[0]}-ch11-nlb"
    account_root_arn  = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
  }
}

output "ssh_config" {
  description = "terraform output -raw ssh_config > ssh_config 로 저장해 쓴다"
  value       = <<-EOT
    Host ch11-client
      HostName ${aws_instance.client.public_ip}
    Host ch11-admin
      HostName ${aws_instance.provider_admin.public_ip}
    Host ch11-web-a
      HostName ${local.web_private_ips["a"]}
      ProxyJump ch11-admin
    Host ch11-web-c
      HostName ${local.web_private_ips["c"]}
      ProxyJump ch11-admin
    Host ch11-*
      User ubuntu
      IdentityFile ${trimsuffix(pathexpand(var.ssh_public_key_path), ".pub")}
      IdentitiesOnly yes
      StrictHostKeyChecking accept-new
      ConnectTimeout 8
  EOT
}
