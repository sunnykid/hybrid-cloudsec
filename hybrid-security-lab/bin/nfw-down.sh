#!/bin/bash
# 경로를 5장 상태로 먼저 되돌린 뒤 Network Firewall을 삭제한다(삭제 대기 약 10분).
# 규칙 그룹·정책·서브넷·라우팅 테이블·로그 그룹은 남긴다(시간당 요금 없음). 과정 종료 정리는 6장 20절 또는 lab-destroy.sh.
source "$(dirname "$0")/lab-common.sh"
NAME="$P-network-firewall"
nfw_exists || { log "삭제할 방화벽 없음"; exit 0; }

# 1) 경로 복구(방화벽을 먼저 지우면 모든 출구가 끊긴다)
NAT=$(nat_id central-nat-a); TGW=$(tgw_id); ATT=$(tgw_att_id security)
RT=$(rt_id security-tgw-subnet-rt)
if nz "$RT" && nz "$NAT"; then set_route "$RT" 0.0.0.0/0 --nat-gateway-id "$NAT"; fi
RT=$(rt_id security-public-rt)
if nz "$RT" && nz "$TGW"; then set_route "$RT" 10.0.0.0/8 --transit-gateway-id "$TGW"; fi
# 6장 17절 확장 실습의 정적 우회 경로가 남아 있으면 삭제
del_static() {   # TGW-RT CIDR
  local rt=$1 n; nz "$rt" || return 0
  n=$(q aws ec2 search-transit-gateway-routes --transit-gateway-route-table-id "$rt" \
    --filters "Name=type,Values=static" "Name=route-search.exact-match,Values=$2" \
    "Name=attachment.transit-gateway-attachment-id,Values=${ATT:-none}" --query 'length(Routes)')
  if [ "${n:-0}" != 0 ]; then
    aws ec2 delete-transit-gateway-route --transit-gateway-route-table-id "$rt" --destination-cidr-block "$2" >/dev/null
    log "6장 17절 정적 경로 삭제: $2"
  fi
}
RT=$(tgw_rt_id spoke)
del_static "$RT" 10.10.0.0/16
RT=$(tgw_rt_id onprem)
del_static "$RT" 10.20.0.0/16

# 2) 로그 설정 해제(한 번에 하나씩) → 방화벽 삭제
for keep in ALERT NONE; do
  N=$(q aws network-firewall describe-logging-configuration --firewall-name "$NAME" \
    --query 'length(LoggingConfiguration.LogDestinationConfigs || `[]`)')
  [ "${N:-0}" = 0 ] && break
  if [ "$keep" = ALERT ] && [ "$N" = 2 ]; then
    CFG=$(aws network-firewall describe-logging-configuration --firewall-name "$NAME" \
      --query 'LoggingConfiguration' --output json | jq -c '{LogDestinationConfigs:[.LogDestinationConfigs[]|select(.LogType=="ALERT")]}')
  else
    CFG='{"LogDestinationConfigs":[]}'
  fi
  aws network-firewall update-logging-configuration --firewall-name "$NAME" --logging-configuration "$CFG" >/dev/null
done
aws network-firewall delete-firewall --firewall-name "$NAME" >/dev/null
log "방화벽 삭제 요청(약 10분)"
for _ in $(seq 1 60); do nfw_exists || break; sleep 15; done
nfw_exists && die "방화벽 삭제 대기 한도 초과. 상태를 확인한 뒤 다시 실행한다"

# 3) Appliance Mode 원복
nz "$ATT" && aws ec2 modify-transit-gateway-vpc-attachment --transit-gateway-attachment-id "$ATT" \
  --options ApplianceModeSupport=disable >/dev/null
"$(dirname "$0")/lab-env-refresh.sh"
log "nfw-down 완료"
