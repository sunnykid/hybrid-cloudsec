locals {
  name_prefix = "${var.project_name}-ch11"

  common_tags = {
    Project   = var.project_name
    ManagedBy = "Terraform"
    Owner     = split("-", var.project_name)[0]
    Chapter   = "11"
  }

  # 키 a·c별 서브넷 CIDR. cidrsubnet(VPC, 8, n) = 10.x.n.0/24
  consumer_endpoint_subnets = { a = cidrsubnet(var.consumer_vpc_cidr, 8, 10), c = cidrsubnet(var.consumer_vpc_cidr, 8, 20) }
  provider_private_subnets  = { a = cidrsubnet(var.provider_vpc_cidr, 8, 10), c = cidrsubnet(var.provider_vpc_cidr, 8, 20) }

  # 웹 서버 고정 IP: 10.60.10.10, 10.60.20.10
  web_private_ips = { for k, cidr in local.provider_private_subnets : k => cidrhost(cidr, 10) }
}
