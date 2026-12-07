#!/bin/bash
# 5장 중앙 NAT Gateway를 삭제하고 Elastic IP를 반환한다. Security VPC·서브넷·라우팅 테이블은 남긴다.
source "$(dirname "$0")/lab-common.sh"
nfw_exists && log "주의: Network Firewall이 남아 있다. 보통은 nfw-down.sh 를 먼저 실행한다"
NAT=$(nat_id central-nat-a)
if nz "$NAT"; then
  aws ec2 delete-nat-gateway --nat-gateway-id "$NAT" >/dev/null
  log "NAT 삭제 요청: $NAT"
  aws ec2 wait nat-gateway-deleted --nat-gateway-ids "$NAT"
fi
EIP=$(eip_alloc central-nat-eip)
if nz "$EIP"; then aws ec2 release-address --allocation-id "$EIP"; log "EIP 반환: $EIP"; fi
"$(dirname "$0")/lab-env-refresh.sh"
