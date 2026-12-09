# extension_variables.tf — 확장 실습 변수와 이름 계산
variable "public_zone_name" {
  description = "수강생 퍼블릭 호스팅 영역 이름(예: kys.mzsec.cloud). 이미 Route 53에 있어야 한다"
  type        = string
}

locals {
  owner       = split("-", var.project_name)[0]
  site_host   = "www.${var.public_zone_name}"
  site_bucket = "${var.project_name}-ch11-site-${data.aws_caller_identity.current.account_id}"
}
