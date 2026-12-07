#!/bin/bash
# 내 리소스 중 요금이 계속 붙는 항목을 한 화면에 보여 준다. 수업 끝에 모두 "없음"(Bastion EIP 제외)인지 확인한다.
source "$(dirname "$0")/lab-common.sh"
show() {   # 제목 조회명령...
  local title=$1 value; shift
  value=$(q "$@") || die "$title 조회 실패. 전체 정리 완료로 판단하지 않는다"
  if nz "$value"; then printf '%-28s %s\n' "$title" "$(tr '\t\n' '  ' <<< "$value")"; else printf '%-28s 없음\n' "$title"; fi
}
F="Name=tag:Name,Values=$P-*"
show "실행 중 EC2" aws ec2 describe-instances --filters "$F" Name=instance-state-name,Values=pending,running \
  --query 'Reservations[].Instances[].Tags[?Key==`Name`]|[].Value'
show "NAT Gateway" aws ec2 describe-nat-gateways --filter "$F" Name=state,Values=pending,available \
  --query 'NatGateways[].NatGatewayId'
show "Elastic IP" aws ec2 describe-addresses --filters "$F" --query 'Addresses[].[Tags[?Key==`Name`]|[0].Value]'
show "Transit Gateway" aws ec2 describe-transit-gateways --filters "$F" Name=state,Values=pending,available,modifying,deleting \
  --query 'TransitGateways[].[TransitGatewayId,State]'
show "TGW Attachment" aws ec2 describe-transit-gateway-attachments --filters "$F" \
  Name=state,Values=pending,available,modifying,deleting --query 'TransitGatewayAttachments[].[Tags[?Key==`Name`]|[0].Value]'
show "Site-to-Site VPN" aws ec2 describe-vpn-connections --filters "$F" Name=state,Values=pending,available \
  --query 'VpnConnections[].VpnConnectionId'
show "Resolver 엔드포인트" aws route53resolver list-resolver-endpoints \
  --query "ResolverEndpoints[?starts_with(Name,'$P-')].Name"
show "Network Firewall" aws network-firewall list-firewalls --query "Firewalls[?starts_with(FirewallName,'$P-')].FirewallName"
show "WAF Web ACL" aws wafv2 list-web-acls --scope REGIONAL --query "WebACLs[?starts_with(Name,'$P-')].Name"
show "Verified Access 엔드포인트" aws ec2 describe-verified-access-endpoints \
  --query "VerifiedAccessEndpoints[?Status.Code!='deleted' && Tags[?Key=='Name' && starts_with(Value,'$P-')]].VerifiedAccessEndpointId"
show "ALB(7·8장)" aws elbv2 describe-load-balancers \
  --query "LoadBalancers[?LoadBalancerName=='${LAB_OWNER}-web-alb' || LoadBalancerName=='${LAB_OWNER}-internal-alb'].LoadBalancerName"
show "Cognito 사용자 풀(요금 없음)" aws cognito-idp list-user-pools --max-results 60 \
  --query "UserPools[?starts_with(Name,'$P-')].Name"
EIP_LEFT=$(aws ec2 describe-addresses --filters "Name=tag:Name,Values=$P-bastion-eip" --query 'Addresses[].AllocationId' --output text 2>/dev/null || true)
[ -n "$EIP_LEFT" ] && echo "※ Bastion EIP는 Bastion 주소 유지를 위해 남긴다(중지된 인스턴스에 붙은 공인 IPv4에도 소액 요금이 붙는다)."
true
