#!/bin/bash
# 5장 Security VPC의 중앙 NAT Gateway와 Elastic IP를 다시 만들고 경로를 연결한다.
source "$(dirname "$0")/lab-common.sh"
VPC=$(vpc_id security-vpc)
nz "$VPC" || die "Security VPC가 없다(5장 9절)"
PUB_A=$(subnet_id security-public-a)
EIP=$(eip_alloc central-nat-eip)
nz "$EIP" || EIP=$(aws ec2 allocate-address --domain vpc --tag-specifications "$(TAGS elastic-ip central-nat-eip)" \
  --query AllocationId --output text)
NAT=$(nat_id central-nat-a)
if ! nz "$NAT"; then
  NAT=$(aws ec2 create-nat-gateway --subnet-id "$PUB_A" --allocation-id "$EIP" --connectivity-type public \
    --tag-specifications "$(TAGS natgateway central-nat-a)" --query NatGateway.NatGatewayId --output text)
  log "NAT 생성 중: $NAT (1~3분)"
fi
aws ec2 wait nat-gateway-available --nat-gateway-ids "$NAT"

RT=$(rt_id security-tgw-subnet-rt)
if nz "$RT"; then
  TARGET=$(route_target "$RT" 0.0.0.0/0)
  case "$TARGET" in
    vpce-*) log "TGW 서브넷 표는 방화벽 엔드포인트를 가리키므로 그대로 둔다" ;;
    *) set_route "$RT" 0.0.0.0/0 --nat-gateway-id "$NAT" ;;
  esac
fi
RT=$(rt_id nfw-rt)   # 6장 방화벽 서브넷 표
nz "$RT" && set_route "$RT" 0.0.0.0/0 --nat-gateway-id "$NAT"
"$(dirname "$0")/lab-env-refresh.sh"
log "egress-up 완료: $NAT / $(aws ec2 describe-addresses --allocation-ids "$EIP" --query 'Addresses[0].PublicIp' --output text)"
