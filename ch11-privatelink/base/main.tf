# main.tf — 공통 데이터와 키 페어
data "aws_caller_identity" "current" {}

# 0장 lab-base-up.sh와 같은 Ubuntu 24.04 AMI 공개 파라미터
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

resource "aws_key_pair" "lab" {
  key_name   = "${local.name_prefix}-key"
  public_key = file(pathexpand(var.ssh_public_key_path))
}
