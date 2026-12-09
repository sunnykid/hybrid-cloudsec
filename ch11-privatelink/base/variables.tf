variable "aws_profile" {
  description = "Terraform이 쓰는 AWS CLI 프로필(9장 6.2의 lab)"
  type        = string
  default     = "lab"
}

variable "aws_region" {
  description = "AWS 리전"
  type        = string
  default     = "ap-northeast-2"
}

variable "project_name" {
  description = "리소스 이름과 태그에 쓸 접두어(예: kys-hybrid)"
  type        = string
}

variable "admin_cidr" {
  description = "SSH를 허용할 관리 터미널 공인 IP(/32)"
  type        = string

  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && endswith(var.admin_cidr, "/32")
    error_message = "admin_cidr는 x.x.x.x/32 형식이어야 한다."
  }
}

variable "ssh_public_key_path" {
  description = "EC2 키 페어로 등록할 SSH 공개키 경로"
  type        = string
  default     = "~/.ssh/ch11-privatelink.pub"
}

variable "consumer_vpc_cidr" {
  description = "소비자 VPC CIDR"
  type        = string
  default     = "10.50.0.0/16"
}

variable "provider_vpc_cidr" {
  description = "제공자 VPC CIDR"
  type        = string
  default     = "10.60.0.0/16"
}

variable "azs" {
  description = "엔드포인트·NLB·웹 서버를 둘 AZ(키 a, c)"
  type        = map(string)
  default = {
    a = "ap-northeast-2a"
    c = "ap-northeast-2c"
  }
}

variable "service_port" {
  description = "웹 서버·NLB 리스너·엔드포인트 포트"
  type        = number
  default     = 80
}

variable "phz_name" {
  description = "소비자 VPC에 연결할 Private Hosted Zone 이름"
  type        = string
  default     = "svc.internal"
}
